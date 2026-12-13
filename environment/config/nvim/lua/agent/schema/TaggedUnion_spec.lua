local schema = require('agent.schema')

local Model = require('agent.schema.Model')

local eq = assert.are.same

---@class agent.schema.spec.Cat : agent.schema.Model
local Cat = Model:extend()

Cat.kind = 'cat'
Cat.fields = { kind = schema.tag, lives = { schema.int, default = 9 } }

---@class agent.schema.spec.Dog : agent.schema.Model
local Dog = Model:extend()

Dog.kind = 'dog'
Dog.fields = { kind = schema.tag, good = { schema.bool, default = true } }

local function load(union, text)
  return schema.load(union, vim.json.decode(text))
end

describe('agent.schema.TaggedUnion:', function()
  it('loads each document into the class its tag names', function()
    local union = schema.tagged('kind', { Cat, Dog })

    eq(Cat, getmetatable(load(union, '{"kind":"cat"}')))
    eq(Dog, getmetatable(load(union, '{"kind":"dog","good":false}')))
  end)

  it('rejects a missing, unknown or non string tag at the document', function()
    local union = schema.tagged('kind', { Cat, Dog })

    for _, text in ipairs({ '{}', '{"kind":"bird"}', '{"kind":1}', '{"kind":null}', '[]', '"cat"' }) do
      eq({ {} }, select(2, load(union, text)))
    end
  end)

  it('reports the errors of the chosen class only', function()
    local _, errors = load(schema.tagged('kind', { Cat, Dog }), '{"kind":"cat","lives":"many"}')

    eq({ { 'lives' } }, errors)
  end)

  it('reports the errors of the first class when asked and the tag is present but unknown', function()
    local union = schema.tagged('kind', { Cat, Dog }, true)

    eq({ { 'kind' } }, select(2, load(union, '{"kind":"bird"}')))
    eq({ { 'kind' } }, select(2, load(union, '{"kind":null}')))
    eq({ {} }, select(2, load(union, '{}')))
  end)

  it('dumps through the class of the value', function()
    local union = schema.tagged('kind', { Cat, Dog })

    eq({ kind = 'dog', good = true }, schema.dump(union, Dog({})))
    assert.has_error(function()
      schema.dump(union, { kind = 'cat' })
    end)
  end)

  it('lists its tags sorted', function()
    eq({ 'cat', 'dog' }, schema.tagged('kind', { Dog, Cat }):collect_tags())
  end)

  it('matches a value to the handler of its tag', function()
    local union = schema.tagged('kind', { Cat, Dog })
    local handlers = {
      cat = function(cat)
        return 'cat ' .. cat.lives
      end,
      dog = function()
        return 'dog'
      end,
    }

    eq('cat 9', union:dispatch(Cat({}), handlers))
    eq('dog', union:dispatch(Dog({}), handlers))
  end)

  it('demands a handler for every tag and no handler for an unknown one', function()
    local union = schema.tagged('kind', { Cat, Dog })
    local ignore = function() end

    assert.has_error(function()
      union:dispatch(Cat({}), { cat = ignore })
    end)
    assert.has_error(function()
      union:dispatch(Cat({}), { cat = ignore, dog = ignore, bird = ignore })
    end)
  end)

  it('refuses a class without a tag default and a duplicate tag', function()
    assert.has_error(function()
      schema.tagged('kind', { Model:extend() })
    end)
    assert.has_error(function()
      schema.tagged('kind', { Cat, Cat })
    end)
    assert.has_error(function()
      local Undeclared = Model:extend()

      Undeclared.kind = 'bird'
      schema.tagged('kind', { Undeclared })
    end)
  end)
end)
