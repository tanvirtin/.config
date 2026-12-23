local ChatCompletions = require('agent.protocols.ChatCompletions')

local eq = assert.are.same

local HISTORY = {
  {
    kind = 'request',
    blocks = {
      { block_kind = 'system-prompt', content = 'be brief' },
      { block_kind = 'prompt', content = 'hello' },
    },
  },
  {
    kind = 'response',
    blocks = {
      { block_kind = 'text', content = 'looking' },
      { block_kind = 'tool-call', tool_name = 'buffer_read', raw_arguments = '{"bufnr":1}', tool_call_id = 'c1' },
    },
  },
  {
    kind = 'request',
    blocks = {
      { block_kind = 'tool-return', tool_name = 'buffer_read', content = 'file text', tool_call_id = 'c1' },
    },
  },
}

describe('protocols.ChatCompletions:', function()
  it('replays reasoning with the assistant tool call only when the route enables it', function()
    local history = {
      {
        kind = 'response',
        blocks = {
          { block_kind = 'thinking', content = 'reasoning' },
          { block_kind = 'tool-call', tool_name = 'read', raw_arguments = '{}', tool_call_id = 'call-1' },
        },
      },
      {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_call_id = 'call-1', content = 'result' },
        },
      },
    }
    local configured =
      ChatCompletions({ replay_reasoning = true, include_usage = false }):build_body(history, { model = 'm' })
    local default = ChatCompletions():build_body(history, { model = 'm' })

    eq('reasoning', configured.messages[1].reasoning_content)
    eq('call-1', configured.messages[1].tool_calls[1].id)
    eq('call-1', configured.messages[2].tool_call_id)
    eq(nil, configured.stream_options)
    eq(nil, default.messages[1].reasoning_content)
    eq({ include_usage = true }, default.stream_options)
  end)
  it('keeps a reasoning-only turn on a route configured to replay reasoning', function()
    local history = { { kind = 'response', blocks = { { block_kind = 'thinking', content = 'plan' } } } }
    eq(
      { { role = 'assistant', content = '', reasoning_content = 'plan' } },
      ChatCompletions({ replay_reasoning = true }):convert_messages(history)
    )
    eq({}, ChatCompletions():convert_messages(history))
  end)

  it('sends only answered tool calls from interrupted history', function()
    local history = {
      {
        kind = 'response',
        state = 'interrupted',
        blocks = {
          { block_kind = 'text', content = 'Checking' },
          { block_kind = 'tool-call', tool_name = 'probe', tool_call_id = 'answered', raw_arguments = '{}' },
          { block_kind = 'tool-call', tool_name = 'probe', tool_call_id = 'cancelled', raw_arguments = '{}' },
        },
      },
      {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'probe', tool_call_id = 'answered', content = 'result' },
          { block_kind = 'prompt', content = 'continue' },
        },
      },
    }
    local converted = ChatCompletions():convert_messages(history)
    eq('Checking', converted[1].content)
    eq(1, #converted[1].tool_calls)
    eq('answered', converted[1].tool_calls[1].id)
    eq('answered', converted[2].tool_call_id)
    eq('continue', converted[3].content)
    eq('cancelled', history[1].blocks[3].tool_call_id)
  end)

  local protocol = ChatCompletions({ provider = 'google' })

  it('turns a history into chat messages', function()
    local messages = protocol:convert_messages(HISTORY)

    eq({ role = 'system', content = 'be brief' }, messages[1])
    eq({ role = 'user', content = 'hello' }, messages[2])
    eq('assistant', messages[3].role)
    eq('looking', messages[3].content)
    eq(
      { id = 'c1', type = 'function', ['function'] = { name = 'buffer_read', arguments = '{"bufnr":1}' } },
      messages[3].tool_calls[1]
    )
    eq({ role = 'tool', tool_call_id = 'c1', content = 'file text' }, messages[4])
  end)

  it('builds a streaming body with tools and settings', function()
    local body = protocol:build_body(HISTORY, {
      model = 'gemini-2.5-flash',
      tools = { { name = 'buffer_read', description = 'read', parameters = { type = 'object' } } },
      settings = { temperature = 0.2, max_tokens = 64, on_delta = function() end },
    })

    eq('gemini-2.5-flash', body.model)
    eq(true, body.stream)
    eq({ include_usage = true }, body.stream_options)
    eq('buffer_read', body.tools[1]['function'].name)
    eq(0.2, body.temperature)
    eq(64, body.max_tokens)
    eq(nil, body.on_delta)
  end)

  it('reads a text delta', function()
    local delta = protocol:parse_delta({
      choices = { { delta = { content = 'he' }, finish_reason = nil } },
    })

    eq('he', delta.text)
    eq(nil, delta.thinking)
    eq(0, #delta.tool_call_deltas)
  end)

  it('reads reasoning and tool call deltas', function()
    local delta = protocol:parse_delta({
      choices = {
        {
          delta = {
            reasoning_content = 'think',
            tool_calls = { { index = 0, id = 'c1', ['function'] = { name = 'read', arguments = '{"a"' } } },
          },
          finish_reason = 'tool_calls',
        },
      },
      usage = { prompt_tokens = 9, completion_tokens = 4, completion_tokens_details = { reasoning_tokens = 2 } },
    })

    eq('think', delta.thinking)
    eq('tool_calls', delta.finish_reason)
    eq({ index = 0, tool_call_id = 'c1', tool_name = 'read', arguments_delta = '{"a"' }, delta.tool_call_deltas[1])
    eq(9, delta.usage.input_tokens)
    eq(4, delta.usage.output_tokens)
    eq(2, delta.usage.output_reasoning_tokens)
  end)

  it('maps a finish reason', function()
    eq('tool_call', protocol:finish('stop', 1))
    eq('length', protocol:finish('length', 0))
    eq('content_filter', protocol:finish('content_filter', 0))
    eq('stop', protocol:finish('stop', 0))
    eq('stop', protocol:finish(nil, 0))
  end)

  it('ignores a payload that is not json', function()
    eq(nil, protocol:decode_event('data: nope'))
  end)

  it('encodes latest request instructions, speech transcripts, and multimodal prompts', function()
    local converted = protocol:convert_messages({
      {
        kind = 'request',
        instructions = 'old instructions',
        blocks = {
          { block_kind = 'speech', speaker = 'user', transcript = 'spoken question' },
        },
      },
      {
        kind = 'request',
        instructions = 'current instructions',
        blocks = {
          {
            block_kind = 'prompt',
            content = {
              { kind = 'text-content', content = 'describe this' },
              { kind = 'image-url', url = 'https://example.com/a.png' },
            },
          },
        },
      },
    })

    eq({
      { role = 'system', content = 'current instructions' },
      { role = 'user', content = 'spoken question' },
      {
        role = 'user',
        content = {
          { type = 'text', text = 'describe this' },
          { type = 'image_url', image_url = { url = 'https://example.com/a.png' } },
        },
      },
    }, converted)
  end)

  it('forwards local tuning settings and merges extra_body without overwriting core request fields', function()
    local body = protocol:build_body(HISTORY, {
      model = 'qwen4',
      settings = {
        enable_thinking = false,
        top_k = 20,
        min_p = 0.05,
        cache_prompt = true,
        response_format = { type = 'json_object' },
      },
      extra_body = {
        model = 'hijack',
        options = { num_ctx = 65536 },
        chat_template_kwargs = { enable_thinking = false },
      },
    })

    eq('qwen4', body.model)
    eq(false, body.enable_thinking)
    eq(20, body.top_k)
    eq(0.05, body.min_p)
    eq(true, body.cache_prompt)
    eq({ type = 'json_object' }, body.response_format)
    eq({ num_ctx = 65536 }, body.options)
    eq({ enable_thinking = false }, body.chat_template_kwargs)
  end)

  it('normalizes table-encoded tool call arguments from local OpenAI-compatible servers', function()
    local delta = protocol:parse_delta({
      choices = {
        {
          delta = {
            tool_calls = {
              { index = 0, ['function'] = { name = 'buffer_read', arguments = { path = 'init.lua', start_line = 1 } } },
            },
          },
          finish_reason = 'tool_calls',
        },
      },
    })

    eq(1, #delta.tool_call_deltas)
    eq({ path = 'init.lua', start_line = 1 }, vim.json.decode(delta.tool_call_deltas[1].arguments_delta))
  end)
end)
