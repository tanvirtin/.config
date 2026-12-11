local messages = require('agent.messages')

local eq = assert.are.same

local function loads(kind, block)
  return messages.load_json(vim.json.encode({ { kind = kind, blocks = { block } } })) ~= nil
end

describe('agent.messages tool blocks:', function()
  it('loads tool search and capability returns only in requests', function()
    eq(true, loads('request', { block_kind = 'tool-search-return', content = { discovered_tools = {} } }))
    eq(true, loads('request', { block_kind = 'capability-load-return', content = vim.empty_dict() }))
    eq(false, loads('response', { block_kind = 'tool-search-return', content = { discovered_tools = {} } }))
  end)

  it('loads native and call blocks only in responses', function()
    eq(true, loads('response', { block_kind = 'native-tool-call', tool_name = 'web' }))
    eq(true, loads('response', { block_kind = 'native-tool-search-return', content = { discovered_tools = {} } }))
    eq(false, loads('request', { block_kind = 'native-tool-call', tool_name = 'web' }))
    eq(false, loads('request', { block_kind = 'capability-load-call', args = 'x' }))
  end)
end)
