local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.NativeToolSearchCallBlock:', function()
  it('defaults the tool name to tool_search', function()
    eq('tool_search', load_block({ block_kind = 'native-tool-search-call', tool_kind = 'tool-search' }).tool_name)
  end)

  it('keeps raw text arguments streamed before they parse', function()
    eq('{"queries"', load_block({ block_kind = 'native-tool-search-call', args = '{"queries"' }).args)
  end)
end)
