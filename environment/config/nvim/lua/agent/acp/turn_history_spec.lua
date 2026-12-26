local turn_history = require('agent.acp.turn_history')

local eq = assert.are.same

describe('agent.acp.turn_history:', function()
  it('extracts and formats provider error messages concisely', function()
    eq(
      'ProviderRequestFailed: status_code: 400 — context length exceeded',
      turn_history.format_error({
        kind = 'ProviderRequestFailed',
        message = 'status_code: 400',
        response_body = '{"error":{"message":"context length exceeded"}}',
      })
    )
    eq(true, turn_history.is_client_request_error({ kind = 'ProviderRequestFailed', status = 400 }))
    eq(false, turn_history.is_client_request_error({ kind = 'ProviderRequestFailed', status = 500 }))
  end)

  it('removes incomplete tool calls before requesting smaller arguments', function()
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'edit' } } },
      { kind = 'response', finish_reason = 'length', blocks = { { block_kind = 'tool-call', raw_arguments = '{' } } },
    }
    local recovered = turn_history.prepare_truncation_recovery(history, 'ToolCallTruncated')
    eq(1, #recovered)
    assert.matches('smaller calls', recovered[1].blocks[2].content)
    eq(1, #history[1].blocks)
  end)

  it('drops thinking-only truncated responses and appends retry feedback to the prior request', function()
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'hi' } } },
      { kind = 'response', finish_reason = 'length', blocks = { { block_kind = 'thinking', content = 'hmm' } } },
    }

    local recovered = turn_history.prepare_truncation_recovery(history)

    eq(1, #recovered)
    eq(2, #recovered[1].blocks)
    eq('retry-feedback', recovered[1].blocks[2].block_kind)
    eq(2, #history)
  end)

  it('trims trailing empty responses and unpersisted failed prompt requests without dropping tool returns', function()
    local prompt_failed = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'old' } } },
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'bad' } } },
      { kind = 'response', blocks = {} },
    }
    turn_history.trim_failed_request(prompt_failed, 1)
    eq(1, #prompt_failed)

    local tool_return = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'old' } } },
      { kind = 'request', blocks = { { block_kind = 'tool-return', content = 'ok' } } },
    }
    turn_history.trim_failed_request(tool_return, 1)
    eq(2, #tool_return)
  end)

  it('marks unpersisted partial responses interrupted without mutating persisted entries', function()
    local partial = { kind = 'response', blocks = { { block_kind = 'text', content = 'half' } } }
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'hi' } } },
    }

    turn_history.finalize_interrupted(history, partial, 1)

    eq(2, #history)
    eq('interrupted', history[2].state)
    eq(nil, partial.state)
  end)
end)
