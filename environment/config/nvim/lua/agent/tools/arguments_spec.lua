local arguments = require('agent.tools.arguments')

local eq = assert.are.same

describe('tool arguments:', function()
  it('decodes an object and defaults empty input to an empty object', function()
    eq({ a = 1 }, (arguments.decode('{"a": 1}')))
    eq({}, (arguments.decode('')))
    eq({ a = 1 }, (arguments.decode({ a = 1 })))
  end)

  it('tracks member boundaries inside arrays of nested objects', function()
    local value = arguments.decode('{"items":[{"id":1},{"id":2}]}')
    eq({ items = { { id = 1 }, { id = 2 } } }, value)
    local _, detail = arguments.decode('{"items":[{"id":1},\n{"id" 2}]}')
    eq('Invalid JSON: expected `:` at line 2 column 7', detail.msg)
  end)

  it('reports a string cut off mid-value', function()
    local _, detail = arguments.decode('{"a": 1, "b')

    eq('json_invalid', detail.type)
    eq('Invalid JSON: EOF while parsing a string at line 1 column 11', detail.msg)
    eq('{"a": 1, "b', detail.input)
  end)

  it('reports an unexpected word', function()
    local _, detail = arguments.decode('no json here')

    eq('Invalid JSON: expected ident at line 1 column 2', detail.msg)
  end)

  it('reports structural problems', function()
    eq('Invalid JSON: EOF while parsing an object at line 1 column 1', select(2, arguments.decode('{')).msg)
    eq('Invalid JSON: expected `,` or `}` at line 1 column 8', select(2, arguments.decode('{"a":1 "b":2}')).msg)
    eq('Invalid JSON: trailing characters at line 1 column 4', select(2, arguments.decode('{} x')).msg)
    eq('Invalid JSON: key must be a string at line 1 column 2', select(2, arguments.decode('{a:1}')).msg)
  end)

  it('rejects valid JSON that is not an object', function()
    local _, detail = arguments.decode('[1]')

    eq('dict_type', detail.type)
  end)
end)
