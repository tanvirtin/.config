local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.NativeToolCallBlock:', function()
  it('keeps the provider name and details it was sent with', function()
    local dumped = load_block({
      block_kind = 'native-tool-call',
      tool_name = 'web_search',
      provider_name = 'anthropic',
      provider_details = { id = 'x' },
    })

    eq({ 'web_search', 'anthropic', { id = 'x' } }, { dumped.tool_name, dumped.provider_name, dumped.provider_details })
  end)

  it('requires a tool name', function()
    assert.is_nil(
      messages.load_json(vim.json.encode({ { kind = 'response', blocks = { { block_kind = 'native-tool-call' } } } }))
    )
  end)
end)
