local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.ToolSearchCallBlock:', function()
  it('defaults the tool name to search_tools', function()
    eq('search_tools', load_block({ block_kind = 'tool-search-call', tool_kind = 'tool-search' }).tool_name)
  end)

  it('loads typed queries from the arguments', function()
    eq({ queries = { 'git' } }, load_block({ block_kind = 'tool-search-call', args = { queries = { 'git' } } }).args)
  end)

  it('rejects arguments that are neither text nor a query list', function()
    assert.is_nil(messages.load_json(vim.json.encode({
      { kind = 'response', blocks = { { block_kind = 'tool-search-call', args = { queries = 'git' } } } },
    })))
  end)
end)
