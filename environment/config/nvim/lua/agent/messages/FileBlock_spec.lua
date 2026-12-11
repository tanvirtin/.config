local schema = require('agent.schema')
local messages = require('agent.messages')

local eq = assert.are.same

local function load(descriptor, text)
  return schema.load(descriptor, vim.json.decode(text, { luanil = { object = false, array = false } }))
end

describe('agent.messages.FileBlock:', function()
  it('loads a file as response binary content and fills in its identifier', function()
    local dumped = schema.dump(
      messages.unions.response,
      load(
        messages.unions.response,
        '{"block_kind":"file","content":{"data":"aGk=","media_type":"text/plain","kind":"binary"}}'
      )
    )

    eq('file', dumped.block_kind)
    eq('aGk=', dumped.content.data)
    eq(6, #dumped.content.identifier)
  end)

  it('rejects a file in a request', function()
    assert.is_nil(
      load(messages.unions.request, '{"block_kind":"file","content":{"data":"","media_type":"text/plain"}}')
    )
  end)

  it('rejects a file without content', function()
    assert.is_nil(load(messages.unions.response, '{"block_kind":"file"}'))
  end)
end)
