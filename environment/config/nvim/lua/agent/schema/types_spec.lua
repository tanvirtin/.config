local schema = require('agent.schema')

local eq = assert.are.same

local function load(descriptor, doc)
  return schema.load(descriptor, vim.json.decode(doc))
end

describe('agent.schema scalars:', function()
  it('accepts only json strings for str', function()
    eq('a', load(schema.str, '"a"'))
    eq({ {} }, select(2, load(schema.str, '1')))
    eq({ {} }, select(2, load(schema.str, 'null')))
  end)

  it('accepts only integral numbers for int', function()
    eq(3, load(schema.int, '3'))
    eq(3, load(schema.int, '3.0'))
    assert.is_nil(load(schema.int, '3.5'))
    assert.is_nil(load(schema.int, '"3"'))
    assert.is_nil(load(schema.int, 'true'))
  end)

  it('accepts only numbers for float and only booleans for bool', function()
    eq(1.5, load(schema.float, '1.5'))
    assert.is_nil(load(schema.float, '"1.5"'))
    eq(false, load(schema.bool, 'false'))
    assert.is_nil(load(schema.bool, '"yes"'))
    assert.is_nil(load(schema.bool, '0'))
  end)

  it('keeps any untouched, null included', function()
    eq({ a = { 1 } }, load(schema.any, '{"a":[1]}'))
    eq(vim.NIL, load(schema.any, 'null'))
  end)

  it('restricts a literal to its values', function()
    local kind = schema.literal('a', 'b')

    eq('b', load(kind, '"b"'))
    assert.is_nil(load(kind, '"c"'))
  end)

  it('decodes padded base64 bytes in either alphabet and dumps the standard one', function()
    eq('hello?>', load(schema.bytes, '"aGVsbG8/Pg=="'))
    eq('hello?>', load(schema.bytes, '"aGVsbG8_Pg=="'))
    eq('aGVsbG8/Pg==', schema.dump(schema.bytes, 'hello?>'))
    assert.is_nil(load(schema.bytes, '"!!"'))
    assert.is_nil(load(schema.bytes, '1'))
  end)

  it('reads a full iso datetime and rejects every other shape', function()
    eq({ seconds = 946684800, micro = 500000 }, load(schema.datetime, '"2000-01-01T05:30:00.5+05:30"'))
    eq(
      '2000-01-01T00:00:00.500000Z',
      schema.dump(schema.datetime, load(schema.datetime, '"2000-01-01T05:30:00.5+05:30"'))
    )

    for _, text in ipairs({ '"2000-01-01"', '"2000-01-01T00:00:00"', '946684800', '"2000-01-01t00:00:00z"', 'true' }) do
      assert.is_nil(load(schema.datetime, text))
    end
  end)

  it('reads an iso duration and rejects numbers and clock text', function()
    eq(90.5, load(schema.duration, '"PT1M30.5S"'))
    eq('PT1M30.5S', schema.dump(schema.duration, 90.5))
    assert.is_nil(load(schema.duration, '5'))
    assert.is_nil(load(schema.duration, '"00:00:01"'))
  end)
end)

describe('agent.schema composites:', function()
  it('treats nullable as null or the inner type, and optional as nullable with a default', function()
    eq(nil, load(schema.nullable(schema.str), 'null'))
    eq('a', load(schema.nullable(schema.str), '"a"'))
    assert.is_false(schema.nullable(schema.str).optional == true)
    assert.is_true(schema.optional(schema.str).optional)
    eq(vim.NIL, schema.dump(schema.optional(schema.str), nil))
  end)

  it('reports every failing list item', function()
    local ok, errors = load(schema.list(schema.int), '[1,"x",2,null,{}]')

    assert.is_nil(ok)
    eq({ { 1 }, { 3 }, { 4 } }, errors)
  end)

  it('rejects a non list for list and a non object for dict', function()
    eq({ {} }, select(2, load(schema.list(schema.str), '{}')))
    eq({ {} }, select(2, load(schema.dict(schema.str), '[]')))
  end)

  it('keeps false and null values inside a dict through a round trip', function()
    local value = load(schema.dict(schema.any), '{"a":false,"b":null,"c":1}')
    local dumped = schema.dump(schema.dict(schema.any), value)

    eq({ a = false, b = vim.NIL, c = 1 }, dumped)
  end)

  it('dumps an empty dict as an object', function()
    eq(vim.empty_dict(), schema.dump(schema.dict(schema.str), {}))
    assert.is_not_nil(getmetatable(schema.dump(schema.dict(schema.str), {})))
  end)

  it('takes the first arm that accepts', function()
    local union = schema.union(schema.int, schema.str)

    eq('5', load(union, '"5"'))
    eq(5, load(union, '5'))
  end)

  it('reports the errors of the arm that got furthest when no arm matches', function()
    local union = schema.union(schema.list(schema.int), schema.str)
    local ok, errors = load(union, '[1,"x"]')

    assert.is_nil(ok)
    eq({ { 1 } }, errors)
  end)

  it('dumps a union value through the arm that owns it', function()
    local union = schema.union(schema.str, schema.list(schema.int))

    eq('a', schema.dump(union, 'a'))
    eq({ 1 }, schema.dump(union, { 1 }))
    assert.has_error(function()
      schema.dump(union, true)
    end)
  end)
end)
