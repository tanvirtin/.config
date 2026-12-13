local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.NativeToolSearchReturnBlock:', function()
  it('defaults the tool name to tool_search and keeps provider details', function()
    local dumped = load_block({
      block_kind = 'native-tool-search-return',
      content = { discovered_tools = {}, message = 'nothing matched' },
      provider_name = 'anthropic',
      provider_details = { id = 'x' },
    })

    eq({ 'tool_search', 'anthropic', { id = 'x' }, nil }, {
      dumped.tool_name,
      dumped.provider_name,
      dumped.provider_details,
      dumped.retry,
    })
    eq('nothing matched', dumped.content.message)
  end)
end)
