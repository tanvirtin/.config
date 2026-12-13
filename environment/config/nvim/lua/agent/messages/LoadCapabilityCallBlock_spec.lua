local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.LoadCapabilityCallBlock:', function()
  it('defaults the tool name to load_capability', function()
    eq('load_capability', load_block({ block_kind = 'capability-load-call', tool_kind = 'capability-load' }).tool_name)
  end)

  it('loads the capability id from the arguments', function()
    eq({ id = 'git' }, load_block({ block_kind = 'capability-load-call', args = { id = 'git' } }).args)
  end)

  it('rejects arguments without an id', function()
    assert.is_nil(messages.load_json(vim.json.encode({
      { kind = 'response', blocks = { { block_kind = 'capability-load-call', args = { name = 'git' } } } },
    })))
  end)
end)
