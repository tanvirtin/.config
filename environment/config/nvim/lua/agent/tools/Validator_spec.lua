local types = require('agent.schema.types')
local env = require('agent.testing.env')
local Model = require('agent.schema.Model')
local Validator = require('agent.tools.Validator')

local eq = assert.are.same

local function build_validator()
  local class = Model:extend()

  class.fields = { a = types.int, b = types.str, c = types.bool, d = types.float }

  return Validator(class, env.freeze())
end

describe('Validator:', function()
  it('coerces lax scalars', function()
    local values = build_validator():check('{"a":"3","b":"x","c":"yes","d":"1.5"}')

    eq({ a = 3, b = 'x', c = true, d = 1.5 }, values)
  end)

  it('reports every field problem in field order', function()
    local _, details = build_validator():check({ a = 'one', b = 2, c = 'maybe', d = 'x' })

    eq(
      { 'int_parsing', 'string_type', 'bool_parsing', 'float_parsing' },
      vim.tbl_map(
        function(d)
          return d.type
        end,
        vim.fn.sort(details, function(x, y)
          return x.loc[1] < y.loc[1] and -1 or 1
        end)
      )
    )
  end)

  it('reports missing and extra fields', function()
    local _, details = build_validator():check({ a = 1, b = 'x', c = true, z = 1 })

    eq('missing', details[1].type)
    eq({ 'd' }, details[1].loc)
    eq('extra_forbidden', details[2].type)
    eq(1, details[2].input)
  end)

  it('keeps the whole input only on the first root-level error', function()
    local _, details = build_validator():check({})

    eq({}, details[1].input)
    eq(nil, details[2].input)
  end)

  it('rejects malformed JSON as a single json_invalid error', function()
    local _, details = build_validator():check('{"a": 1,')

    eq('json_invalid', details[1].type)
    eq(1, #details)
  end)
end)
