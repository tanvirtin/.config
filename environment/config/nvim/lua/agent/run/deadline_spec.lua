local env = require('agent.testing.env')
local Tool = require('agent.tools.Tool')
local Agent = require('agent.Agent')
local async = require('core.async')
local Timer = require('core.Timer')
local ChatModel = require('agent.models.ChatModel')
local process = require('core.system.process')
local suspend = require('agent.suspend')
local FakeModel = require('agent.models.FakeModel')
local Transport = require('agent.providers.Transport')
local FallbackModel = require('agent.models.FallbackModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local eq = assert.are.same
local TIMEOUT = { kind = 'RunTimedOut', message = 'The agent run timed out.' }

local function build_agent(model, scheduler, tools)
  return Agent({ model = model, scheduler = scheduler, tools = tools, env = env.freeze() })
end

local function run(agent, prompt, options)
  local task = async.task(function()
    return agent:run(prompt, options)
  end)
  agent.scheduler:drive(task)
  local ok, result = task:pwait(0)
  assert.is_true(ok, tostring(result))
  return result
end

local function build_delegating_agent(scheduler, delegate, tool_timeout)
  local model = FakeModel({
    name = 'delegate-model',
    leader = true,
    env = env.freeze(),
    script = { requests = 0 },
    turns = {
      { blocks = { { tool_call = { name = 'delegate', id = 'delegation' } } } },
      { blocks = { { text = 'parent finished' } } },
    },
  })
  return build_agent(model, scheduler, { Tool({ name = 'delegate', run = delegate, timeout = tool_timeout }) })
end

describe('Run deadline:', function()
  describe('nested runs', function()
    for _, requested in ipairs({ { name = 'no override' }, { name = 'longer override', timeout = 30 } }) do
      it('uses the parent deadline with ' .. requested.name, function()
        local scheduler, child_scheduler = VirtualScheduler(), VirtualScheduler()
        local entered, returned = false, false
        local child_model = { begin = function() end }
        function child_model:request()
          entered = true
          child_scheduler:sleep(20)
          error('child ran past the parent deadline', 0)
        end

        local child = build_agent(child_model, child_scheduler)
        local parent = build_delegating_agent(scheduler, function()
          scheduler:sleep(1)
          local result = child:run('child prompt', { timeout = requested.timeout })
          returned = true
          return result.output.value
        end, 10)

        local result = run(parent, 'parent prompt', { timeout = 3 })

        eq(TIMEOUT, result.error)
        eq(3, scheduler.now)
        eq(true, entered)
        eq(false, returned)
        eq(1, result.usage.requests)
        eq(0, result.usage.tool_calls)
        eq(3, #result.history)
        eq('parent prompt', result.history[1].blocks[1].content)
        eq('delegation', result.history[2].blocks[1].tool_call_id)
        eq('interrupted', result.history[3].state)
        eq({}, result.history[3].blocks)
        eq(false, scheduler:advance())
        eq(false, child_scheduler:advance())
      end)
    end

    it('turns a shorter nested deadline into a failed tool return and lets the parent continue', function()
      local scheduler = VirtualScheduler()
      local child_model = { begin = function() end }
      function child_model:request()
        scheduler:sleep(10)
        error('child ran past its own deadline', 0)
      end

      local child = build_agent(child_model, scheduler)
      local parent = build_delegating_agent(scheduler, function()
        scheduler:sleep(1)
        return child:run('child prompt', { timeout = 2 }).output.value
      end)

      local result = run(parent, 'parent prompt', { timeout = 8 })

      eq(nil, result.error)
      eq('parent finished', result.output.value)
      eq(3, scheduler.now)
      eq(2, result.usage.requests)
      local reply = result.history[3].blocks[1]
      eq('delegation', reply.tool_call_id)
      eq('failed', reply.outcome)
      eq('The sub-agent run was cancelled: The agent run timed out.', reply.content)
      eq(false, scheduler:advance())
    end)

    it('reports the same deadline with less time remaining after delegation', function()
      local scheduler = VirtualScheduler()
      local seen = {}
      local function inspect_context(label, context)
        seen[#seen + 1] = { label = label, deadline = context.deadline, remaining = context.remaining_time() }
      end
      local child = build_delegating_agent(scheduler, function(_, _, context)
        inspect_context('child', context)
        return 'observed'
      end, 20)
      vim.list_extend(child.model.turns, vim.list_slice(child.model.turns))
      local parent = build_delegating_agent(scheduler, function(_, _, context)
        inspect_context('parent', context)
        scheduler:sleep(2)
        local output = child:run('child prompt', { timeout = 30 }).output.value
        inspect_context('parent after child', context)
        return output
      end)

      eq('parent finished', run(parent, 'parent prompt', { timeout = 8 }).output.value)
      eq('parent finished', run(child, 'independent prompt').output.value)

      eq({
        { label = 'parent', deadline = 8, remaining = 8 },
        { label = 'child', deadline = 8, remaining = 6 },
        { label = 'parent after child', deadline = 8, remaining = 6 },
        { label = 'child' },
      }, seen)
      eq(false, scheduler:advance())
    end)

    it('keeps a child timeout local even when the parent has no deadline', function()
      local scheduler = VirtualScheduler()
      local child_model = { begin = function() end }
      function child_model:request()
        scheduler:sleep(10)
        error('child ran past its own deadline', 0)
      end
      local child = build_agent(child_model, scheduler)
      local parent = build_delegating_agent(scheduler, function()
        return child:run('child prompt', { timeout = 2 }).output.value
      end)

      local result = run(parent, 'parent prompt')

      eq(nil, result.error)
      eq('parent finished', result.output.value)
      eq('failed', result.history[3].blocks[1].outcome)
      eq(2, scheduler.now)
      eq(false, scheduler:advance())
    end)
  end)

  it('rejects an expired deadline before the model sees a request', function()
    local scheduler = VirtualScheduler()
    local model = {
      begin = function()
        error('model started', 0)
      end,
    }
    local result = run(build_agent(model, scheduler), 'hello', { timeout = 0 })

    eq(TIMEOUT, result.error)
    eq({}, result.history)
    eq(0, result.usage.requests)
    eq(false, scheduler:advance())
  end)

  it('preserves the sent request and closes the model without starting fallback', function()
    local scheduler = VirtualScheduler()
    local closed, fallback_requests = 0, 0
    local primary = { name = 'primary', begin = function() end }
    local fallback = { name = 'fallback', begin = function() end }
    function primary:request()
      return suspend.wait(function(done)
        local cancel = scheduler:schedule_after(10, done)
        return {
          close = function(_, finished)
            cancel()
            scheduler:schedule_after(1, function()
              closed = closed + 1
              finished()
            end)
          end,
        }
      end)
    end
    function fallback:request()
      fallback_requests = fallback_requests + 1
      error('fallback started', 0)
    end

    local agent = build_agent(FallbackModel({ primary, fallback }, env.freeze()), scheduler)
    local result = run(agent, 'hello', { timeout = 2 })

    eq(TIMEOUT, result.error)
    eq(3, scheduler.now)
    eq(1, closed)
    eq(0, fallback_requests)
    eq(0, result.usage.requests)
    eq(1, #result.history)
    eq('hello', result.history[1].blocks[1].content)
    eq(false, scheduler:advance())
  end)

  it('keeps delivered stream text in interrupted history when the deadline expires', function()
    local scheduler = VirtualScheduler()
    local events = {}
    local transport = {
      stream = function(_, _, on_line)
        on_line('{"choices":[{"delta":{"content":"first "}}]}')
        scheduler:sleep(1)
        on_line('{"choices":[{"delta":{"content":"second"}}]}')
        scheduler:sleep(5)
        on_line('{"choices":[{"delta":{"content":"unreachable"}}]}')
        return { status = 200, code = 0 }
      end,
    }
    local model = ChatModel({
      model_route = 'test',
      model_name = 'test',
      provider_name = 'test',
      base_url = 'https://example.com',
      transport = transport,
      env = env.freeze(),
    })
    local result = run(build_agent(model, scheduler), 'hello', {
      timeout = 2,
      on_event = function(event)
        events[#events + 1] = event
      end,
    })

    eq(TIMEOUT, result.error)
    eq(2, #result.history)
    local response = result.history[2]
    eq('interrupted', response.state)
    eq('first second', response.blocks[1].content)
    eq(
      { 'block_started', 'output_candidate_started', 'block_updated' },
      vim.tbl_map(function(event)
        return event.event_kind
      end, events)
    )
    eq('first ', events[1].block.content)
    eq('second', events[3].delta.content_delta)
    eq(false, scheduler:advance())
  end)

  it('waits for a streaming subprocess to exit before returning the timeout', function()
    local scheduler = VirtualScheduler()
    local config_path, received, exited
    local transport = Transport({
      process = {
        system = function(argv, options, on_exit)
          config_path = argv[3]
          local script = [[printf '%s\n' 'data: {"choices":[{"delta":{"content":"partial"}}]}'; exec sleep 30]]
          return process.system({ 'sh', '-c', script }, options, function(result)
            exited = true
            on_exit(result)
          end)
        end,
      },
    })
    local model = ChatModel({
      model_route = 'test',
      model_name = 'test',
      provider_name = 'test',
      base_url = 'https://example.com',
      transport = transport,
      env = env.freeze(),
    })
    local agent = build_agent(model, scheduler)
    local task = async.task(function()
      return agent:run('hello', {
        timeout = 2,
        on_event = function(event)
          if event.event_kind == 'block_started' then received = event.block.content end
        end,
      })
    end)

    local streamed = Timer.wait(2000, function()
      return received ~= nil or task:completed()
    end)
    local still_running = not task:completed()
    local fired = scheduler:advance()
    local ok, result = task:pwait(2000)
    if not task:completed() then task:close() end

    assert.is_true(streamed)
    assert.is_true(still_running)
    assert.is_true(fired)
    assert.is_true(ok, tostring(result))
    eq('partial', received)
    eq(true, exited)
    eq(TIMEOUT, result.error)
    eq('interrupted', result.history[2].state)
    eq('partial', result.history[2].blocks[1].content)
    eq(nil, io.open(config_path, 'rb'))
    eq(false, scheduler:advance())
  end)

  it('keeps completed sibling results and the response usage when a parallel tool is interrupted', function()
    local scheduler = VirtualScheduler()
    local slow_finished, slow_closed = false, false
    local tool_results = {}
    local model = FakeModel({
      name = 'test',
      leader = true,
      env = env.freeze(),
      script = { requests = 0 },
      turns = {
        {
          blocks = {
            { tool_call = { name = 'fast', id = 'fast-id' } },
            { tool_call = { name = 'slow', id = 'slow-id' } },
          },
        },
        { blocks = { { text = 'unreachable' } } },
      },
    })
    local agent = build_agent(model, scheduler, {
      Tool({
        name = 'fast',
        run = function()
          scheduler:sleep(1)
          return 'finished'
        end,
      }),
      Tool({
        name = 'slow',
        run = function()
          suspend.wait(function(done)
            local cancel = scheduler:schedule_after(5, done)
            return {
              close = function(_, closed)
                cancel()
                scheduler:schedule_after(1, function()
                  slow_closed = true
                  closed()
                end)
              end,
            }
          end)
          slow_finished = true
        end,
      }),
    })
    local result = run(agent, 'hello', {
      timeout = 2,
      on_event = function(event)
        if event.event_kind == 'function_tool_returned' then
          tool_results[#tool_results + 1] = event.block.tool_call_id
        end
      end,
    })

    eq(TIMEOUT, result.error)
    eq(1, result.usage.requests)
    eq(1, result.usage.tool_calls)
    eq(3, #result.history)
    eq('interrupted', result.history[3].state)
    local blocks = result.history[3].blocks
    eq(1, #blocks)
    eq('fast-id', blocks[1].tool_call_id)
    eq('finished', blocks[1].content)
    eq({ 'fast-id' }, tool_results)
    eq(3, scheduler.now)
    eq(true, slow_closed)
    eq(false, scheduler:advance())
    eq(false, slow_finished)
  end)

  it('shares one deadline across model turns and the tools between them', function()
    local scheduler = VirtualScheduler()
    local backing = FakeModel({
      name = 'test',
      leader = true,
      env = env.freeze(),
      script = { requests = 0 },
      turns = {
        { blocks = { { tool_call = { name = 'lookup', id = 'lookup-id' } } } },
        { blocks = { { text = 'done' } } },
      },
    })
    local model = {}
    function model:begin()
      backing:begin()
    end
    function model:request(history, settings, options)
      scheduler:sleep(2)
      return backing:request(history, settings, options)
    end
    local agent = build_agent(model, scheduler, {
      Tool({
        name = 'lookup',
        run = function()
          scheduler:sleep(1)
          return 'found'
        end,
      }),
    })

    local result = run(agent, 'hello', { timeout = 4 })

    eq(TIMEOUT, result.error)
    eq(4, scheduler.now)
    eq(2, backing.script.requests)
    eq(1, result.usage.requests)
    eq(1, result.usage.tool_calls)
    eq(3, #result.history)
    eq('found', result.history[3].blocks[1].content)
    eq(false, scheduler:advance())
  end)

  it('keeps caller cancellation distinct from a deadline', function()
    local scheduler = VirtualScheduler()
    local model = { begin = function() end }
    local entered = false
    function model:request()
      entered = true
      scheduler:sleep(20)
      error('request continued after cancellation', 0)
    end

    local agent = build_agent(model, scheduler)
    local task = async.task(function()
      return agent:run('hello', { timeout = 10 })
    end)
    eq(true, entered)

    local cancel = scheduler:schedule_after(1, function()
      task:close()
    end)
    scheduler:drive(task)
    cancel()

    local ok, err = task:pwait(0)
    eq(false, ok)
    eq('closed', err)
    eq(1, scheduler.now)
    eq(false, scheduler:advance())
  end)

  it('disarms its timer when a run finishes before the deadline', function()
    local scheduler = VirtualScheduler()
    local model = FakeModel({
      name = 'test',
      leader = true,
      env = env.freeze(),
      script = { requests = 0 },
      turns = { { blocks = { { text = 'done' } } } },
    })
    local agent = build_agent(model, scheduler)

    local result = run(agent, 'first', { timeout = 10 })
    eq(nil, result.error)
    eq('done', result.output.value)
    eq(1, result.usage.requests)
    eq(false, scheduler:advance())
    eq('done', run(agent, 'second').output.value)
  end)
end)
