local CompactingModel = require('agent.acp.CompactingModel')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

local eq = assert.are.same

local function build_stub_model(overrides)
  local seen = {}
  local model = {
    seen = seen,
    begin = function()
      return 'started'
    end,
    get_model_route = function()
      return 'local:qwen'
    end,
    get_model_name = function()
      return 'qwen'
    end,
    get_provider_name = function()
      return 'llama-cpp'
    end,
    is_local = function()
      return true
    end,
    get_context_window = function()
      return 32768
    end,
    get_endpoint_key = function()
      return 'http://127.0.0.1:8080/v1'
    end,
    request = function(_, history, settings)
      seen[#seen + 1] = { history = history, settings = settings }

      return 'response'
    end,
  }

  for key, value in pairs(overrides or {}) do
    model[key] = value
  end

  return model
end

describe('agent.acp.CompactingModel:', function()
  it('returns the original model untouched when neither system prompt nor context window is set', function()
    local base = build_stub_model()

    eq(base, CompactingModel.wrap(base, nil, nil))
  end)

  it('delegates model metadata and prefers the configured context window', function()
    local base = build_stub_model()
    local wrapped = CompactingModel.wrap(base, 'Be concise.', 16384)
    local prompt_only = CompactingModel.wrap(base, 'Be concise.', nil)

    eq('local:qwen', wrapped:get_model_route())
    eq('qwen', wrapped:get_model_name())
    eq('llama-cpp', wrapped:get_provider_name())
    eq(true, wrapped:is_local())
    eq(16384, wrapped:get_context_window())
    eq(32768, prompt_only:get_context_window())
    eq('http://127.0.0.1:8080/v1', wrapped:get_endpoint_key())
    eq('started', wrapped:begin())
  end)

  it('injects or replaces the leading system prompt without mutating caller history', function()
    local base = build_stub_model()
    local wrapped = CompactingModel.wrap(base, 'New system prompt', nil)
    local history = {
      {
        kind = 'request',
        blocks = {
          SystemPromptBlock({ content = 'Old prompt' }),
          { block_kind = 'prompt', content = 'hello' },
        },
      },
    }

    eq('response', wrapped:request(history, { temperature = 0 }))
    eq(1, #base.seen)
    eq('New system prompt', base.seen[1].history[1].blocks[1].content)
    eq('hello', base.seen[1].history[1].blocks[2].content)
    eq('Old prompt', history[1].blocks[1].content)
    eq({ temperature = 0 }, base.seen[1].settings)
  end)

  it('retries a rejected context once with a smaller view and preserves the latest prompt', function()
    local base = build_stub_model()
    local attempts = 0
    function base:request(history)
      attempts = attempts + 1
      if attempts == 1 then
        error({ kind = 'ProviderRequestFailed', status = 400, response_body = 'context_length_exceeded' })
      end
      eq('latest', history[#history].blocks[1].content)
      return 'ok'
    end
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = string.rep('x', 4000) } } },
      { kind = 'response', blocks = { { block_kind = 'text', content = 'ok' } } },
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'latest' } } },
    }
    eq('ok', CompactingModel.wrap(base, 'System', 32768):request(history))
    eq(2, attempts)
    eq(4000, #history[1].blocks[1].content)
  end)

  it('compacts oversized history before delegating to the wrapped model', function()
    local base = build_stub_model()
    local wrapped = CompactingModel.wrap(base, 'System', 5000)
    local big = string.rep('x', 2000)
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'fix it' } } },
    }

    for i = 1, 9 do
      history[#history + 1] = {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c' .. i, raw_arguments = '{}' },
        },
      }
      history[#history + 1] = {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'shell', tool_call_id = 'c' .. i, content = big },
        },
      }
    end

    wrapped:request(history)

    local sent = base.seen[1].history
    eq('System', sent[1].blocks[1].content)
    assert.is_truthy(sent[3].blocks[1].content:find('Earlier shell output omitted', 1, true))
    eq(big, history[3].blocks[1].content)
  end)
end)
