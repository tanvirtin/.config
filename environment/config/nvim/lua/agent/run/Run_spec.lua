local object = require('core.utils.object')
local env = require('agent.testing.env')
local Tool = require('agent.tools.Tool')
local Agent = require('agent.Agent')
local async = require('core.async')
local testing = require('agent.testing')
local outputs = require('agent.output')
local deferral = require('agent.tools.deferral')
local FakeModel = require('agent.models.FakeModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local eq = assert.are.same

local function play(scenario)
  return testing.play(scenario, env.freeze())
end

local function build_text_turn(text)
  return { blocks = { { text = text } } }
end

local function call_turn(...)
  local blocks = {}

  for _, spec in ipairs({ ... }) do
    blocks[#blocks + 1] = { tool_call = { name = spec[1], args = spec[2] or {}, id = spec[3] } }
  end

  return { blocks = blocks }
end

local function build_scenario(overrides)
  return vim.tbl_deep_extend('force', {
    agent = { output = { mode = 'text' }, parallel = 'parallel' },
    tools = {},
    model = { turns = { build_text_turn('done') } },
    runs = { { prompt = 'hi' } },
  }, overrides or {})
end

local function collect_kinds(run)
  local out = {}

  for index, message in ipairs(run.history) do
    out[index] = message.kind .. ':' .. (message.state or '')
  end

  return out
end

local function collect_returns(request)
  local out = {}

  for _, block in ipairs(request.blocks) do
    out[#out + 1] = block.block_kind == 'tool-return' and (block.tool_call_id .. '=' .. block.outcome)
      or block.block_kind
  end

  return out
end

describe('Run:', function()
  it('cancels a timed tool still running after its parallel sibling returns', function()
    local scheduler = VirtualScheduler()
    local started, finished = false, false
    local returned = {}
    local agent = Agent({
      scheduler = scheduler,
      model = FakeModel({
        name = 'fake',
        script = { requests = 0 },
        leader = true,
        turns = { call_turn({ 'fast', {}, 'a' }, { 'slow', {}, 'b' }), build_text_turn('done') },
      }),
      tools = {
        Tool({
          name = 'fast',
          run = function()
            return 'finished'
          end,
        }),
        Tool({
          name = 'slow',
          timeout = 10,
          run = function()
            started = true
            scheduler:sleep(5)
            finished = true
          end,
        }),
      },
    })
    local task = async.task(function()
      return agent:run('hi', {
        on_event = function(event)
          if event.event_kind == 'function_tool_returned' then returned[#returned + 1] = event.block.tool_call_id end
        end,
      })
    end)

    while not started or #returned == 0 do
      assert.is_true(scheduler:advance())
    end
    task:close()

    assert.is_true(task:completed())
    assert.is_false(scheduler:advance())
    eq({ 'a' }, returned)
    assert.is_false(finished)
  end)

  describe('streaming', function()
    it('keeps only the first chunk when the request input exceeds its limit', function()
      local turn = build_text_turn('some text')
      turn.stream = { split = { 4 } }
      local run = play(build_scenario({
        model = { turns = { turn } },
        runs = { { prompt = 'hi', entry = 'stream', usage_limits = { per_request_input_tokens_limit = 49 } } },
      }))[1]

      eq('LimitExceeded', run.error.type)
      eq({ 'request:complete', 'response:interrupted' }, collect_kinds(run))
      eq('some', run.history[2].blocks[1].content)
      eq({}, run.events)
    end)

    it('reports the skipped output call without validating it after an early winner', function()
      local turn = call_turn({ 'final_result', { x = 7 }, 'first' }, { 'final_result', { x = 9 }, 'second' })
      local run = play(build_scenario({
        agent = { output = { mode = 'tool' }, end_strategy = 'early' },
        model = { turns = { turn } },
        runs = { { prompt = 'hi', entry = 'stream' } },
      }))[1]

      eq(7, run.output.value.x)
      local events = run.events
      local call, result = events[#events - 1], events[#events]
      eq('output_tool_call', call.event_kind)
      eq('second', call.block.tool_call_id)
      eq(nil, call.args_valid)
      eq('output_tool_result', result.event_kind)
      eq(run.history[3].blocks[2], result.block)
    end)
  end)

  describe('a plain answer', function()
    it('ends with the text and counts one request', function()
      local run = play(build_scenario())[1]

      eq({ kind = 'text', value = 'done' }, run.output)
      eq(1, run.usage.requests)
      eq(nil, run.error)
      eq({ 'request:complete', 'response:complete' }, collect_kinds(run))
    end)

    it('puts the system prompt only on the first request and instructions on every one', function()
      local run = play(build_scenario({
        agent = { system_prompt = 'sys', instructions = 'ins' },
        runs = { { prompt = 'one' }, { prompt = 'two', history = 'previous' } },
      }))

      eq('system-prompt', run[1].history[1].blocks[1].block_kind)
      eq('ins', run[1].history[1].instructions)
      eq('prompt', run[2].history[3].blocks[1].block_kind)
      eq('ins', run[2].history[3].instructions)
    end)

    it('resends a recorded tool result without running the tool again', function()
      local run = play(build_scenario({
        runs = {
          {
            history = {
              { user = 'read the file' },
              { assistant_call = { name = 'read_file', id = 'read-1' } },
              { tool_return = { name = 'read_file', id = 'read-1', content = 'recorded content' } },
            },
          },
        },
      }))[1]

      eq({ kind = 'text', value = 'done' }, run.output)
      eq(1, run.usage.requests)
      eq(0, run.usage.tool_calls)
      eq({ 'request:complete', 'response:complete', 'request:complete', 'response:complete' }, collect_kinds(run))
      local blocks = run.history[3].blocks
      eq(1, #blocks)
      eq('tool-return', blocks[1].block_kind)
      eq('read-1', blocks[1].tool_call_id)
      eq('recorded content', blocks[1].content)
    end)

    it('resumes a trailing request without adding a prompt', function()
      local run = play(build_scenario({ runs = { { history = { { user = 'pending' } } } } }))[1]

      eq('pending', run.history[1].blocks[1].content)
      eq('run-1', run.history[1].run_id)
    end)
  end)

  describe('output retries', function()
    it('asks again when the reply holds only thinking, then gives up past the budget', function()
      local run = play(build_scenario({
        agent = { retries = { output = 1 } },
        model = { turns = { { blocks = { { thinking = 'hm' } } } } },
      }))[1]

      eq('ModelMisbehavior', run.error.type)
      eq('Exceeded maximum output retries (1)', run.error.message)
      eq('no_output', run.history[3].blocks[1].retry.cause)
      eq('Please return text.', run.history[3].blocks[1].content)
    end)

    it('retries when the output validator asks, with the attempt counted', function()
      local run = play(build_scenario({
        agent = { validator = { { retry = 'be nicer' }, 'accept' }, retries = { output = 2 } },
        model = { turns = { build_text_turn('a'), build_text_turn('b') } },
      }))[1]

      eq({ kind = 'text', value = 'b' }, run.output)
      eq('be nicer', run.history[3].blocks[1].content)
      eq(1, run.history[3].blocks[1].retry.attempt)
      eq('model_retry', run.history[3].blocks[1].retry.cause)
    end)

    it('ends a run whose validator raises', function()
      local run = play(build_scenario({ agent = { validator = { { raise = 'bad' } } } }))[1]

      eq({ type = 'ToolRaised', message = 'bad' }, run.error)
    end)
  end)

  describe('finish reasons', function()
    for _, example in ipairs({
      {
        name = 'returns text when the provider hits the length limit',
        blocks = { { text = 'partial answer' } },
        finish_reason = 'length',
        output = { kind = 'text', value = 'partial answer' },
        requests = 1,
      },
      {
        name = 'reports truncation when a length-limited reply contains only unsigned thinking',
        blocks = { { thinking = 'working' } },
        finish_reason = 'length',
        error = 'OutputTruncated',
        requests = 1,
      },
      {
        name = 'accepts a thinking-only reply when output is optional',
        blocks = { { thinking = 'working' } },
        allows_none = true,
        output = { kind = 'none' },
        requests = 1,
      },
      {
        name = 'retains signed thinking before a completed text answer',
        blocks = { { thinking = 'working', signature = 'signed' }, { text = 'answer' } },
        finish_reason = 'stop',
        signature = 'signed',
        output = { kind = 'text', value = 'answer' },
        requests = 1,
      },
      {
        name = 'retains signed thinking and text when generation hits the length limit',
        blocks = { { thinking = 'working', signature = 'signed' }, { text = 'answer' } },
        finish_reason = 'length',
        signature = 'signed',
        output = { kind = 'text', value = 'answer' },
        requests = 1,
      },
      {
        name = 'retains signed thinking and text without a finish reason',
        blocks = { { thinking = 'working', signature = 'signed' }, { text = 'answer' } },
        signature = 'signed',
        output = { kind = 'text', value = 'answer' },
        requests = 1,
      },
      {
        name = 'retries an empty reply and returns text',
        blocks = {},
        output = { kind = 'text', value = 'second try' },
        requests = 2,
      },
    }) do
      it(example.name, function()
        local scheduler = VirtualScheduler()
        local frozen = env.freeze()
        local script = { requests = 0 }
        local agent = Agent({
          env = frozen,
          scheduler = scheduler,
          output = outputs.build_text({ allows_none = example.allows_none }),
          max_retries = { output = 1 },
          model = FakeModel({
            name = 'fixture',
            script = script,
            leader = true,
            env = frozen,
            turns = {
              { blocks = example.blocks, finish_reason = example.finish_reason },
              build_text_turn('second try'),
            },
          }),
        })
        local task = async.run(function()
          return agent:run('question')
        end)

        scheduler:drive(task)
        local ok, result = task:pwait(0)

        assert.is_true(ok, tostring(result))
        eq(example.output, result.output)
        eq(example.error, result.error and result.error.kind)
        eq(example.requests, script.requests)
        eq(example.requests, result.usage.requests)
        eq(0, result.usage.tool_calls)
        eq(example.finish_reason, result.history[2].finish_reason)

        if example.signature then eq(example.signature, result.history[2].blocks[1].signature) end

        if example.requests == 2 then
          eq(
            { 'request:complete', 'response:complete', 'request:complete', 'response:complete' },
            collect_kinds(result)
          )
          eq({ cause = 'no_output', attempt = 1, max_retries = 1 }, result.history[3].blocks[1].retry)
          eq('Please return text.', result.history[3].blocks[1].content)
        else
          eq({ 'request:complete', 'response:complete' }, collect_kinds(result))
        end
      end)
    end

    it('refuses a filtered or truncated empty reply', function()
      local filtered =
        play(build_scenario({ model = { turns = { { blocks = {}, finish_reason = 'content_filter' } } } }))[1]
      local cut = play(build_scenario({ model = { turns = { { blocks = {}, finish_reason = 'length' } } } }))[1]

      eq('ContentFiltered', filtered.error.type)
      eq('OutputTruncated', cut.error.type)
    end)

    it('accepts an empty reply when the output allows none', function()
      local run = play(
        build_scenario({ agent = { output = { allows_none = true } }, model = { turns = { { blocks = {} } } } })
      )[1]

      eq({ kind = 'none' }, run.output)
    end)
  end)

  describe('tools', function()
    local function build_tool(overrides)
      return vim.tbl_extend('force', { name = 't', schema = {}, calls = { { ['return'] = 'ok' } } }, overrides or {})
    end

    it('answers every call in call order and continues', function()
      local run = play(build_scenario({
        tools = { build_tool({ ticks = { 3, 1 } }) },
        model = { turns = { call_turn({ 't', {}, 'a' }, { 't', {}, 'b' }), build_text_turn('fin') } },
      }))[1]

      eq({ 'a=success', 'b=success' }, collect_returns(run.history[3]))
      eq(2, run.usage.tool_calls)
      eq(2, run.usage.requests)
    end)

    it('refuses duplicate call ids and keeps an empty interrupted request', function()
      local run = play(build_scenario({
        tools = { build_tool() },
        model = { turns = { call_turn({ 't', {}, 'a' }, { 't', {}, 'a' }) } },
      }))[1]

      eq('ModelMisbehavior', run.error.type)
      eq('request:interrupted', collect_kinds(run)[3])
      eq(0, #run.history[3].blocks)
    end)

    it('keeps the returns that finished before a sibling raised', function()
      local run = play(build_scenario({
        tools = {
          build_tool({ name = 'quick', ticks = { 1 } }),
          build_tool({ name = 'boom', ticks = { 2 }, calls = { { raise = 'boom' } } }),
          build_tool({ name = 'slow', ticks = { 5 } }),
        },
        model = { turns = { call_turn({ 'quick', {}, 'a' }, { 'boom', {}, 'b' }, { 'slow', {}, 'c' }) } },
      }))[1]

      eq({ type = 'ToolRaised', message = 'boom' }, run.error)
      eq({ 'a=success' }, collect_returns(run.history[3]))
    end)

    it('waits for every call in ordered mode before failing the first', function()
      local run = play(build_scenario({
        agent = { parallel = 'ordered' },
        tools = {
          build_tool({ name = 'boom', ticks = { 1 }, calls = { { raise = 'boom' } } }),
          build_tool({ name = 'slow', ticks = { 5 } }),
        },
        model = { turns = { call_turn({ 'boom', {}, 'a' }, { 'slow', {}, 'b' }) } },
      }))[1]

      eq({ type = 'ToolRaised', message = 'boom' }, run.error)
      eq({ 'b=success' }, collect_returns(run.history[3]))
    end)

    it('runs a sequential tool as a barrier between parallel ones', function()
      local run = play(build_scenario({
        tools = {
          build_tool({ name = 'a', ticks = { 3 } }),
          build_tool({ name = 'gate', sequential = true, calls = { { ['return'] = 'g' } } }),
          build_tool({ name = 'z', ticks = { 1 }, calls = { { raise = 'late' } } }),
        },
        model = { turns = { call_turn({ 'a', {}, '1' }, { 'gate', {}, '2' }, { 'z', {}, '3' }) } },
      }))[1]

      eq('ToolRaised', run.error.type)
      eq({ '1=success', '2=success' }, collect_returns(run.history[3]))
    end)

    it('counts a retry against the tool budget and reports the attempt', function()
      local run = play(build_scenario({
        tools = { build_tool({ calls = { { retry = 'again' } } }) },
        model = { turns = { call_turn({ 't', {}, 'a' }, { 't', {}, 'b' }), call_turn({ 't', {}, 'c' }) } },
      }))[1]

      eq({ 'a=retried', 'b=retried' }, collect_returns(run.history[3]))
      eq(1, run.history[3].blocks[1].retry.attempt)
      eq('Tool \'t\' exceeded max retries count of 1.', run.error.message)
    end)

    it('times a slow call out as a retry', function()
      local run = play(build_scenario({
        agent = { tool_timeout = 0.5 },
        tools = { build_tool({ ticks = { 1 } }) },
        model = { turns = { call_turn({ 't', {}, 'a' }), build_text_turn('fin') } },
      }))[1]

      eq('Timed out after 0.5 seconds.', run.history[3].blocks[1].content)
      eq(0, run.usage.tool_calls)
    end)

    it('refuses a truncated call instead of retrying it', function()
      local run = play(build_scenario({
        tools = { build_tool() },
        model = {
          turns = {
            { blocks = { { tool_call = { name = 't', args = '{"a": 1, "b', id = 'a' } } }, finish_reason = 'length' },
          },
        },
      }))[1]

      eq('ToolCallTruncated', run.error.type)
    end)
  end)

  describe('limits', function()
    it('stops before a request past the request limit', function()
      local run = play(build_scenario({
        tools = { { name = 't', schema = {}, calls = { { ['return'] = 'ok' } } } },
        model = { turns = { call_turn({ 't', {}, 'a' }) } },
        runs = { { prompt = 'hi', usage_limits = { request_limit = 1 } } },
      }))[1]

      eq('LimitExceeded', run.error.type)
      eq('The next request would exceed the request_limit of 1.', run.error.message)
    end)

    it('stops before running more tool calls than allowed', function()
      local run = play(build_scenario({
        tools = { { name = 't', schema = {}, calls = { { ['return'] = 'ok' } } } },
        model = { turns = { call_turn({ 't', {}, 'a' }, { 't', {}, 'b' }) } },
        runs = { { prompt = 'hi', usage_limits = { tool_calls_limit = 1 } } },
      }))[1]

      eq('The next tool call(s) would exceed the tool_calls_limit of 1 (tool_calls=2).', run.error.message)
    end)

    for _, limit in ipairs({
      { option = 'input_tokens_limit', counter = 'input_tokens', tokens = 5 },
      { option = 'output_tokens_limit', counter = 'output_tokens', tokens = 3 },
      { option = 'total_tokens_limit', counter = 'total_tokens', tokens = 8 },
    }) do
      for _, excess in ipairs({ 0, 1 }) do
        local budget = limit.tokens - excess
        local outcome = excess == 0 and 'accepts exactly' or 'interrupts when exceeding'
        it(outcome .. ' ' .. limit.option, function()
          local frozen = env.freeze()
          local scheduler = VirtualScheduler()
          local script = { requests = 0 }
          local agent = Agent({
            env = frozen,
            scheduler = scheduler,
            model = FakeModel({
              name = 'fixture',
              script = script,
              leader = true,
              env = frozen,
              turns = { { blocks = { { text = 'answer' } }, usage = { input = 5, output = 3 } } },
            }),
          })
          local task = async.run(function()
            return agent:run('question', { usage_limits = { [limit.option] = budget } })
          end)

          scheduler:drive(task)
          local ok, result = task:pwait(0)

          assert.is_true(ok, tostring(result))
          eq(1, script.requests)
          eq(1, result.usage.requests)
          eq(5, result.usage.input_tokens)
          eq(3, result.usage.output_tokens)
          eq('answer', result.history[2].blocks[1].content)

          if excess == 0 then
            eq(nil, result.error)
            eq({ kind = 'text', value = 'answer' }, result.output)
            eq('complete', result.history[2].state)
          else
            eq(nil, result.output)
            eq('LimitExceeded', result.error.kind)
            eq(
              string.format('Exceeded the %s of %d (%s=%d).', limit.option, budget, limit.counter, limit.tokens),
              result.error.message
            )
            eq('interrupted', result.history[2].state)
          end
        end)
      end
    end
  end)

  describe('fallback', function()
    it('answers from the next model and records the failure on the response', function()
      local run = play(build_scenario({
        model = {
          turns = { { raise = { kind = 'http', status = 500, body = 'x' } } },
          fallback = { { turns = { build_text_turn('from fallback') } } },
        },
      }))[1]

      eq('from fallback', run.output.value)
      eq('model-1', run.history[2].model_name)
      eq(1, #run.history[2].failed_attempts)
    end)

    it('surfaces a single model failure as its own error', function()
      local run =
        play(build_scenario({ model = { turns = { { raise = { kind = 'http', status = 503, body = 'x' } } } } }))[1]

      eq({ type = 'ProviderHttpError', message = 'status_code: 503, model_name: model-0' }, run.error)
    end)
  end)
end)

describe('Run outputs:', function()
  local function build_output_scenario(mode, turns, extra)
    return build_scenario(vim.tbl_deep_extend('force', {
      agent = { output = { mode = mode }, retries = { tools = 1, output = 1 } },
      tools = { { name = 'f1', schema = { a = 'int' }, calls = { { ['return'] = 'ok' } } } },
      model = { turns = turns },
    }, extra or {}))
  end

  local function build_final_call(args, id)
    return { tool_call = { name = 'final_result', args = args, id = id or 'o1' } }
  end

  it('ends on an output tool call and records the status return', function()
    local run = play(build_output_scenario('tool', { { blocks = { build_final_call({ x = 1 }) } } }))[1]

    eq({ kind = 'object', name = 'Answer', value = { x = 1 } }, run.output)
    eq('output', run.history[2].blocks[1].tool_kind)
    eq('Final result processed.', run.history[3].blocks[1].content)
  end)

  it('retries an invalid output tool call with validation details', function()
    local run = play(
      build_output_scenario(
        'tool',
        { { blocks = { build_final_call({ x = 'one' }) } }, { blocks = { build_final_call({ x = 2 }, 'o2') } } }
      )
    )[1]

    eq('int_parsing', run.history[3].blocks[1].content[1].type)
    eq({ kind = 'object', name = 'Answer', value = { x = 2 } }, run.output)
  end)

  it('shares the retry budget across structured output tools', function()
    local run = play(build_output_scenario('tools2', {
      { blocks = { { tool_call = { name = 'answer', args = { x = 'seven' }, id = 'o1' } } } },
      { blocks = { { tool_call = { name = 'choice', args = { label = 1 }, id = 'o2' } } } },
      { blocks = { { tool_call = { name = 'answer', args = { x = 1 }, id = 'o3' } } } },
    }))[1]

    eq('Exceeded maximum output retries (1)', run.error.message)
    eq(1, run.history[3].blocks[1].retry.attempt)
    eq('interrupted', run.history[5].state)
    eq(5, #run.history)
  end)

  it('runs the function of a function output and retries on its signal', function()
    local run = play(
      build_output_scenario(
        'function',
        { { blocks = { build_final_call({ x = 13 }) } }, { blocks = { build_final_call({ x = 7 }, 'o2') } } }
      )
    )[1]

    eq('unlucky number', run.history[3].blocks[1].content)
    eq({ kind = 'text', value = 'got 7' }, run.output)
  end)

  it('parses structured text output for native mode', function()
    local run = play(build_output_scenario('native', { build_text_turn('{"x":4}') }))[1]

    eq({ kind = 'object', name = 'Answer', value = { x = 4 } }, run.output)
  end)

  it('names the output tools after their types when none is allowed too', function()
    local run = play(
      build_output_scenario(
        'tool',
        { { blocks = { build_final_call({ x = 1 }) } }, build_text_turn('x') },
        { agent = { output = { allows_none = true } } }
      )
    )[1]

    eq('final_result', run.history[3].blocks[1].tool_name)
    eq(
      'Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'',
      run.history[3].blocks[1].content
    )
  end)

  it('skips function calls once an early output succeeds', function()
    local run = play(build_output_scenario('tool', {
      { blocks = { build_final_call({ x = 1 }), { tool_call = { name = 'f1', args = { a = 1 }, id = 'f' } } } },
    }, { agent = { end_strategy = 'early' } }))[1]

    eq('Tool not executed - a final result was already processed.', run.history[3].blocks[2].content)
    eq(0, run.usage.tool_calls)
  end)

  it('lets a function retry cancel an otherwise valid output', function()
    local run = play(build_output_scenario('tool', {
      { blocks = { { tool_call = { name = 'f1', args = { a = 1 }, id = 'f' } }, build_final_call({ x = 1 }) } },
      { blocks = { build_final_call({ x = 1 }, 'o2') } },
    }, { tools = { { name = 'f1', schema = { a = 'int' }, calls = { { retry = 'again' } } } } }))[1]

    eq(
      'Output not used as the final result - addressing tool retries from this round first.',
      run.history[3].blocks[2].content
    )
    eq({ kind = 'object', name = 'Answer', value = { x = 1 } }, run.output)
  end)

  it('accepts an image reply', function()
    local run = play(
      build_output_scenario(
        'image',
        { { blocks = { { image = { data = vim.base64.encode('png'), media_type = 'image/png' } } } } }
      )
    )[1]

    eq('image', run.output.kind)
    eq('image/png', run.output.media_type)
  end)
end)

describe('Run deferred tools:', function()
  it('returns a live pause with named requirements and resolves each call only once', function()
    local scheduler = VirtualScheduler()
    local frozen = env.freeze()
    local executed = {}
    local function build_tool(name, approval)
      return Tool({
        name = name,
        requires_approval = approval,
        run = function()
          executed[#executed + 1] = name
          return name .. ' result'
        end,
      })
    end

    local agent = Agent({
      env = frozen,
      scheduler = scheduler,
      output = outputs.build_text({ allows_pause = true }),
      model = FakeModel({
        name = 'fixture',
        script = { requests = 0 },
        leader = true,
        env = frozen,
        turns = {
          call_turn(
            { 'read_title', {}, 'A' },
            { 'read_report', {}, 'B' },
            { 'read_notes', {}, 'C' },
            { 'ask_branch', {}, 'D' }
          ),
          build_text_turn('done'),
        },
      }),
      tools = {
        build_tool('read_title', false),
        build_tool('read_report', true),
        build_tool('read_notes', true),
        Tool({
          name = 'ask_branch',
          run = function()
            deferral.request_user_answer('Which branch?', { type = 'string', enum = { 'main', 'dev' } })
          end,
        }),
      },
    })

    local task = async.task(function()
      local events = {}
      local pause = agent:run('Summarize the report.', {
        on_event = function(event)
          events[#events + 1] = event
        end,
      })
      eq('paused', pause.status)
      eq('tool_resolutions_requested', events[#events].event_kind)
      eq(pause.pending_tool_calls, events[#events].pending_tool_calls)
      eq({ 'read_title' }, executed)
      eq({
        { tool_call_id = 'B', requirement = { kind = 'approval' }, arguments = {} },
        { tool_call_id = 'C', requirement = { kind = 'approval' }, arguments = {} },
        {
          tool_call_id = 'D',
          requirement = {
            kind = 'user_answer',
            question = 'Which branch?',
            answer_schema = { type = 'string', enum = { 'main', 'dev' } },
          },
          arguments = {},
        },
      }, pause.pending_tool_calls)
      eq(nil, pause.output)
      eq(nil, pause.history[3].metadata)
      eq('A', pause.history[3].blocks[1].tool_call_id)

      local incomplete = agent:resume(pause, { B = { kind = 'approval', approved = true } })
      eq('failed', incomplete.status)
      eq('InputRejected', incomplete.error.kind)
      eq({ 'read_title' }, executed)

      local resolutions = {
        B = { kind = 'approval', approved = true },
        C = { kind = 'approval', approved = false },
        D = { kind = 'user_answer', value = 'gh-pages' },
      }
      local off_schema = agent:resume(pause, resolutions)
      eq('InputRejected', off_schema.error.kind)
      eq(
        'Invalid resolution for tool call D (user_answer): answer must be one of ["main","dev"]',
        off_schema.error.message
      )
      eq({ 'read_title' }, executed)

      resolutions.D = { kind = 'user_answer', value = 'main' }
      local detached = object.deep_copy(pause)
      table.remove(detached.history[2].blocks, 2)
      eq('Pending tool call B is not in the last model response.', agent:resume(detached, resolutions).error.message)
      eq({ 'read_title' }, executed)

      local completed = agent:resume(pause, resolutions)
      eq('completed', completed.status)
      eq({ kind = 'text', value = 'done' }, completed.output)
      eq(1, pause.usage.requests)
      eq(1, pause.usage.tool_calls)
      eq(2, completed.usage.requests)
      eq(2, completed.usage.tool_calls)
      eq('Summarize the report.', completed.history[1].blocks[1].content)
      eq({ 'read_title', 'read_report' }, executed)
      eq('read_report result', completed.history[4].blocks[1].content)
      eq('denied', completed.history[4].blocks[2].outcome)
      eq('main', completed.history[4].blocks[3].content)

      eq('This pause was already resumed.', agent:resume(pause, resolutions).error.message)
      eq('This pause was already resumed.', agent:resume(object.deep_copy(pause), resolutions).error.message)
      eq({ 'read_title', 'read_report' }, executed)
    end)
    scheduler:drive(task)
    local ok, err = task:pwait(0)
    assert.is_true(ok, tostring(err))
  end)

  it('enforces the original request limit after approval without issuing a new provider request', function()
    local scheduler = VirtualScheduler()
    local frozen = env.freeze()
    local script = { requests = 0 }
    local agent = Agent({
      env = frozen,
      scheduler = scheduler,
      output = outputs.build_text({ allows_pause = true }),
      model = FakeModel({
        name = 'fixture',
        script = script,
        leader = true,
        env = frozen,
        turns = { call_turn({ 'probe', {}, 'approval' }), build_text_turn('unexpected model reply') },
      }),
      tools = {
        Tool({
          name = 'probe',
          requires_approval = true,
          run = function()
            return 'approved result'
          end,
        }),
      },
    })

    local task = async.task(function()
      local pause = agent:run('start', { usage_limits = { request_limit = 1 } })
      eq('paused', pause.status)
      eq(1, pause.usage.requests)

      local resumed = agent:resume(pause, { approval = { kind = 'approval', approved = true } }, {
        usage_limits = { request_limit = 10 },
      })
      eq('failed', resumed.status)
      eq('LimitExceeded', resumed.error.kind)
      eq('The next request would exceed the request_limit of 1.', resumed.error.message)
      eq(1, script.requests)
      eq('approved result', resumed.history[3].blocks[1].content)
    end)
    scheduler:drive(task)
    local ok, err = task:pwait(0)
    assert.is_true(ok, tostring(err))
  end)

  it('charges active execution time across resume while excluding time spent waiting for approval', function()
    local scheduler = VirtualScheduler()
    local frozen = env.freeze()
    local script = { requests = 0 }
    local model = FakeModel({
      name = 'fixture',
      script = script,
      leader = true,
      env = frozen,
      turns = { call_turn({ 'probe', {}, 'approval' }), build_text_turn('late response') },
    })

    local request = model.request
    function model:request(history, settings, options)
      scheduler:sleep(script.requests == 1 and 2 or 4)
      return request(self, history, settings, options)
    end

    local agent = Agent({
      env = frozen,
      scheduler = scheduler,
      output = outputs.build_text({ allows_pause = true }),
      model = model,
      tools = {
        Tool({
          name = 'probe',
          requires_approval = true,
          run = function()
            return 'approved'
          end,
        }),
      },
    })

    local task = async.task(function()
      local paused = agent:run('start', { timeout = 3 })
      eq('paused', paused.status)
      eq(2, scheduler:get_time())

      scheduler:sleep(10)
      local resumed = agent:resume(paused, { approval = { kind = 'approval', approved = true } })
      eq('failed', resumed.status)
      eq('RunTimedOut', resumed.error.kind)
      eq(13, scheduler:get_time())
      eq(1, resumed.usage.requests)
      eq('approved', resumed.history[3].blocks[1].content)
    end)
    scheduler:drive(task)
    local ok, err = task:pwait(0)
    assert.is_true(ok, tostring(err))
  end)

  local function build_deferred_scenario(extra)
    return build_scenario(vim.tbl_deep_extend('force', {
      agent = { output = { mode = 'text', deferred = true } },
      tools = {
        { name = 'ap', schema = { a = 'int' }, requires_approval = true, calls = { { ['return'] = 'approved' } } },
        { name = 'dx', schema = { a = 'int' }, calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } } },
      },
      model = {
        turns = { call_turn({ 'ap', { a = 1 }, 'a1' }, { 'dx', { a = 2 }, 'd1' }), build_text_turn('resumed') },
      },
    }, extra or {}))
  end

  it('ends on the pending calls and records a pause request for answered ones', function()
    local run = play(build_deferred_scenario())[1]

    eq('deferred', run.output.kind)
    eq(1, #run.output.approvals)
    eq(1, #run.output.calls)
    eq(2, #run.history)
  end)

  it('resumes with approvals and external results', function()
    local runs = play(build_deferred_scenario({
      runs = {
        { prompt = 'go' },
        { history = 'previous', deferred_results = { approvals = { a1 = true }, calls = { d1 = 'external' } } },
      },
    }))

    eq({ kind = 'text', value = 'resumed' }, runs[2].output)
    eq('approved', runs[2].history[3].blocks[1].content)
    eq('external', runs[2].history[3].blocks[2].content)
  end)

  it('turns a denial into a denied return', function()
    local runs = play(build_deferred_scenario({
      runs = {
        { prompt = 'go' },
        { history = 'previous', deferred_results = { approvals = { a1 = { deny = 'no' } }, calls = { d1 = 'x' } } },
      },
    }))

    eq('denied', runs[2].history[3].blocks[1].outcome)
    eq('no', runs[2].history[3].blocks[1].content)
  end)

  it('asks for a result of every waiting call', function()
    local runs = play(build_deferred_scenario({
      runs = {
        { prompt = 'go' },
        { history = 'previous', deferred_results = { approvals = { a1 = true }, calls = {} } },
      },
    }))

    eq('UserError', runs[2].error.type)
  end)
end)
