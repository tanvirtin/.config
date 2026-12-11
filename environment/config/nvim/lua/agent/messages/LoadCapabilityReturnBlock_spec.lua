local messages = require('agent.messages')

local eq = assert.are.same

local function block(value)
  local text = vim.json.encode({ { kind = 'request', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.LoadCapabilityReturnBlock:', function()
  it('defaults the tool name to load_capability', function()
    eq('load_capability', block({ block_kind = 'capability-load-return', content = vim.empty_dict() }).tool_name)
  end)

  it('dumps the confirmation message and omits absent instructions', function()
    eq(
      { message = 'loaded' },
      block({ block_kind = 'capability-load-return', content = { message = 'loaded' } }).content
    )
  end)

  it('requires content to be an object', function()
    assert.is_nil(messages.load_json(vim.json.encode({
      { kind = 'request', blocks = { { block_kind = 'capability-load-return', content = 'loaded' } } },
    })))
  end)
end)
