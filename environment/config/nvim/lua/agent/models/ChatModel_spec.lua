local object = require('core.utils.object')
local env = require('agent.testing.env')
local async = require('core.async')
local Agent = require('agent.Agent')
local ChatModel = require('agent.models.ChatModel')
local providers = require('agent.providers')

local eq = assert.are.same

local HISTORY = {
  { kind = 'request', blocks = { { block_kind = 'prompt', content = 'hello' } } },
}

local function answer(payloads, result)
  local seen

  local transport = {
    stream = function(_, request, on_line)
      seen = request
      for _, payload in ipairs(payloads) do
        on_line(payload)
      end
      return result or { status = 200, code = 0, body = '' }
    end,
  }

  return {
    model = ChatModel({
      model_route = 'google/gemini-2.5-flash',
      model_name = 'gemini-2.5-flash',
      provider_name = 'google',
      base_url = 'https://generativelanguage.googleapis.com/v1beta/openai',
      api_key = 'secret',
      env = env.freeze(),
      transport = transport,
    }),
    request = function()
      return seen
    end,
  }
end

describe('models.ChatModel:', function()
  it('names the requested model and records the model the provider reports', function()
    local reported = answer({
      vim.json.encode({ model = 'gemini-2.5-flash-preview-05', choices = { { delta = { content = 'hi' } } } }),
    }).model
    local unreported = answer({ vim.json.encode({ choices = { { delta = { content = 'hi' } } } }) }).model

    local response = reported:request(HISTORY, {})

    eq(
      { 'gemini-2.5-flash', 'gemini-2.5-flash-preview-05', 'google' },
      { response.model_name, response.model_id, response.provider_name }
    )
    local plain = unreported:request(HISTORY, {})
    eq('gemini-2.5-flash', plain.model_name)
    eq(nil, plain.model_id)
  end)

  it('posts a streaming request to the provider', function()
    local model_result = answer({})
    local model, sent = model_result.model, model_result.request

    model:request(HISTORY, {})

    local request = sent()

    eq('https://generativelanguage.googleapis.com/v1beta/openai/chat/completions', request.url)
    eq('Bearer secret', request.headers.Authorization)
    eq('gemini-2.5-flash', vim.json.decode(request.body).model)
  end)

  it('identifies Tin and keeps the OpenCode Go session header stable across turns', function()
    local model_result = answer({})
    local model, sent = model_result.model, model_result.request
    model = (providers.build_model({
      model = 'opencode-go/deepseek-v4.1-flash',
      api_key = 'fixture',
      transport = model.transport,
    }) or {}).model
    local history = object.deep_copy(HISTORY)
    history[1].conversation_id = 'session-a'
    model:request(history, {})

    local headers = sent().headers

    eq('tin/1.0', headers['User-Agent'])
    assert.is_string(headers['x-opencode-session'])

    history[2] = { kind = 'request', conversation_id = 'session-a', blocks = {} }
    model:request(history, {})
    eq(headers['x-opencode-session'], sent().headers['x-opencode-session'])

    history[2].conversation_id = 'session-b'
    model:request(history, {})
    assert.are_not.same(headers['x-opencode-session'], sent().headers['x-opencode-session'])
  end)

  it('uses the DeepSeek wire profile on the OpenCode Go route', function()
    local model_result = answer({
      '{"choices":[{"delta":{"reasoning_content":"considering the tool"}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","function":{"name":"lookup","arguments":"{}"}}]}}]}',
    })
    local fixture, sent = model_result.model, model_result.request
    local model = (providers.build_model({
      model = 'opencode-go/deepseek-v4.1-flash',
      api_key = 'fixture',
      transport = fixture.transport,
    }) or {}).model
    local response = model:request(HISTORY)
    model:request({
      HISTORY[1],
      response,
      { kind = 'request', blocks = { { block_kind = 'tool-return', tool_call_id = 'call-1', content = 'result' } } },
    })

    local body = vim.json.decode(sent().body)
    eq('deepseek-v4.1-flash', body.model)
    eq('considering the tool', body.messages[2].reasoning_content)
    eq('call-1', body.messages[2].tool_calls[1].id)
    eq('call-1', body.messages[3].tool_call_id)
  end)

  it('collects text, thinking and tool calls from the stream', function()
    local model = answer({
      '{"choices":[{"delta":{"reasoning_content":"hmm"}}]}',
      '{"choices":[{"delta":{"content":"Hel"}}]}',
      '{"choices":[{"delta":{"content":"lo"}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"buffer_read","arguments":"{\\"bufnr\\""}}]}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":":1}"}}]}}]}',
      '{"choices":[{"finish_reason":"tool_calls"}]}',
      '{"usage":{"prompt_tokens":12,"completion_tokens":5}}',
    }).model

    local response = model:request(HISTORY, {})
    local blocks = response.blocks

    eq('thinking', blocks[1].block_kind)
    eq('hmm', blocks[1].content)
    eq('text', blocks[2].block_kind)
    eq('Hello', blocks[2].content)
    eq('tool-call', blocks[3].block_kind)
    eq('buffer_read', blocks[3].tool_name)
    eq('{"bufnr":1}', blocks[3].raw_arguments)
    eq('c1', blocks[3].tool_call_id)
    eq('tool_call', response.finish_reason)
    eq(12, response.usage.input_tokens)
    eq(5, response.usage.output_tokens)
  end)

  it('streams text to the caller as it arrives', function()
    local chunks = {}

    answer({ '{"choices":[{"delta":{"content":"a"}}]}', '{"choices":[{"delta":{"content":"b"}}]}' }).model:request(
      HISTORY,
      {
        on_delta = function(text)
          chunks[#chunks + 1] = text
        end,
      }
    )

    eq({ 'a', 'b' }, chunks)
  end)

  it('emits interleaved blocks before the provider finishes', function()
    local model = answer({}).model
    local events = {}
    local function send(on_line, delta)
      on_line(vim.json.encode({ choices = { { delta = delta } } }))
    end

    model.transport.stream = function(_, _, on_line)
      send(on_line, { reasoning_content = 'think' })
      send(on_line, { content = 'answer' })
      send(on_line, {
        tool_calls = {
          { index = 0, id = 'a', ['function'] = { name = 'first', arguments = '{' } },
          { index = 1, id = 'b', ['function'] = { name = 'second', arguments = '{}' } },
        },
      })
      send(on_line, {
        reasoning_content = 'ing',
        tool_calls = { { index = 0, ['function'] = { arguments = '}' } } },
      })
      if #events == 0 then return { status = 200, code = 0 } end
      eq({
        'block_started:0',
        'block_ended:0',
        'block_started:1',
        'block_ended:1',
        'block_started:2',
        'block_started:3',
        'block_started:4',
        'block_updated:2',
      }, events)
      return { status = 200, code = 0 }
    end

    local task = async.task(function()
      return Agent({ model = model }):run('hi', {
        usage_limits = { request_limit = 1 },
        on_event = function(event)
          if event.index ~= nil then events[#events + 1] = event.event_kind .. ':' .. event.index end
        end,
      })
    end)
    local ok, result = task:pwait(1000)
    assert.is_true(ok, tostring(result))
    local blocks = result.history[2].blocks
    eq('think', blocks[1].content)
    eq('answer', blocks[2].content)
    eq('{}', blocks[3].raw_arguments)
    eq('{}', blocks[4].raw_arguments)
    eq('ing', blocks[5].content)
    eq({ 'block_ended:2', 'block_ended:3', 'block_ended:4' }, vim.list_slice(events, 9))

    events = {}
    local direct = model:request(HISTORY)
    eq(blocks, direct.blocks)
  end)

  it('returns an interrupted partial response when HTTP 200 carries a provider error', function()
    local chunks = {}
    local model = answer({
      '{"choices":[{"delta":{"content":"partial"}}]}',
      '{"error":{"message":"provider aborted"}}',
      '{"choices":[{"delta":{"content":"ignored"}}]}',
    }).model
    local ok, err = pcall(model.request, model, HISTORY, {
      on_delta = function(text)
        chunks[#chunks + 1] = text
      end,
    })

    eq(false, ok)
    eq('ProviderResponseMalformed', err.kind)
    eq('provider aborted', err.message)
    eq({ 'partial' }, chunks)
    eq('partial', err.partial_response.blocks[1].content)
    eq('interrupted', err.partial_response.state)
  end)

  it('distinguishes an unfinished provider stream from an explicit done marker', function()
    local frames = { '{"choices":[{"delta":{"content":"tail"}}]}' }
    local truncated = answer(frames, { status = 200, code = 0, done_marker = false }).model
    local ok, err = pcall(truncated.request, truncated, HISTORY)
    eq(false, ok)
    eq('ProviderResponseMalformed', err.kind)
    eq('The provider stream ended without a finish reason.', err.message)

    local completed = answer(frames, { status = 200, code = 0, done_marker = true }).model
    eq('tail', completed:request(HISTORY).blocks[1].content)
  end)

  it('keeps an explicit length finish even when a tool call was started', function()
    local model = answer({
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"probe","arguments":"{"}}]}}]}',
      '{"choices":[{"finish_reason":"length"}]}',
    }).model
    eq('length', model:request(HISTORY).finish_reason)
  end)

  it('estimates usage when the provider sends none', function()
    local model = answer({ '{"choices":[{"delta":{"content":"hi"}}]}' }).model
    local response = model:request(HISTORY, {})

    eq(true, response.usage.input_tokens > 0)
  end)

  it('reports an http failure as a provider error', function()
    local model = answer({}, { status = 401, code = 0, body = '{"error":{"message":"bad key"}}' }).model

    local ok, err = pcall(model.request, model, HISTORY, {})

    eq(false, ok)
    eq('ProviderRequestFailed', err.kind)
    eq(true, err.provider)
  end)

  it('reports a rate limit as a provider error', function()
    local model = answer({}, { status = 429, code = 0, body = 'slow down' }).model

    local ok, err = pcall(model.request, model, HISTORY, {})

    eq(false, ok)
    eq('ProviderRateLimited', err.kind)
  end)

  it('reports a dead connection as a provider error', function()
    local model = answer({}, { code = 7, status = nil, stderr = 'could not connect' }).model

    local ok, err = pcall(model.request, model, HISTORY, {})

    eq(false, ok)
    eq('ProviderConnectionFailed', err.kind)
  end)

  it('splits inline <think> tags across stream chunks and excludes them from text on_delta', function()
    local deltas = {}
    local model = answer({
      '{"choices":[{"delta":{"content":"<th"}}]}',
      '{"choices":[{"delta":{"content":"ink>step 1</th"}}]}',
      '{"choices":[{"delta":{"content":"ink>answer <"}}]}',
      '{"choices":[{"delta":{"content":" 2<"}}]}',
      '{"choices":[{"finish_reason":"stop"}]}',
    }).model

    local response = model:request(HISTORY, {
      on_delta = function(chunk)
        deltas[#deltas + 1] = chunk
      end,
    })

    eq('thinking', response.blocks[1].block_kind)
    eq('step 1', response.blocks[1].content)
    eq('text', response.blocks[2].block_kind)
    eq('answer < 2<', response.blocks[2].content)
    eq('answer < 2<', table.concat(deltas))
  end)

  it('synthesizes missing tool_call_id and handles reused tool_call index 0 across distinct calls', function()
    local model = answer({
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"first","arguments":"{\\"a\\":1}"}}]}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c2","function":{"name":"second","arguments":"{\\"b\\":2}"}}]}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":1,"function":{"name":"third","arguments":"{}"}}]}}]}',
      '{"choices":[{"finish_reason":"tool_calls"}]}',
    }).model

    local response = model:request(HISTORY, {})

    eq(3, #response.blocks)
    eq({ 'first', 'c1', '{"a":1}' }, {
      response.blocks[1].tool_name,
      response.blocks[1].tool_call_id,
      response.blocks[1].raw_arguments,
    })
    eq({ 'second', 'c2', '{"b":2}' }, {
      response.blocks[2].tool_name,
      response.blocks[2].tool_call_id,
      response.blocks[2].raw_arguments,
    })
    eq('third', response.blocks[3].tool_name)
    assert.is_string(response.blocks[3].tool_call_id)
    assert.is_true(response.blocks[3].tool_call_id ~= '')
    eq('tool_call', response.finish_reason)

    local unnamed_reuse = answer({
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"first","arguments":"{\\"a\\":1}"}}]}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"second","arguments":"{\\"b\\":2}"}}]}}]}',
      '{"choices":[{"finish_reason":"tool_calls"}]}',
    }).model:request(HISTORY, {})
    eq(2, #unnamed_reuse.blocks)
    eq({ 'first', '{"a":1}' }, { unnamed_reuse.blocks[1].tool_name, unnamed_reuse.blocks[1].raw_arguments })
    eq({ 'second', '{"b":2}' }, { unnamed_reuse.blocks[2].tool_name, unnamed_reuse.blocks[2].raw_arguments })
  end)

  it('merges model-level extra_body with per-request extra_body and forwards connect_timeout', function()
    local seen
    local model = (providers.build_model({
      model = 'llama-cpp/qwen4',
      extra_body = { cache_prompt = true, options = { num_ctx = 32768 } },
      connect_timeout = 3,
      transport = {
        stream = function(_, request, on_line)
          seen = request
          on_line('{"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}')
          return { status = 200, code = 0, body = '' }
        end,
      },
    }) or {}).model

    model:request(HISTORY, { extra_body = { enable_thinking = false } })

    local body = vim.json.decode(seen.body)
    eq(3, seen.connect_timeout)
    eq(true, body.cache_prompt)
    eq({ num_ctx = 32768 }, body.options)
    eq(false, body.enable_thinking)
  end)
end)
