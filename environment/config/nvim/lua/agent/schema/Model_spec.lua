local schema = require('agent.schema')
local Model = require('agent.schema.Model')

local eq = assert.are.same

---@class agent.schema.spec.Point : agent.schema.Model
local Point = Model:extend()

Point.fields = {
  x = schema.int,
  y = { schema.int, default = 0 },
  label = schema.optional(schema.str),
  tags = { schema.list(schema.str), default_factory = schema.empty },
  stamp = { schema.datetime, default_factory = schema.now },
}

local function declare(fields, parent)
  local class = (parent or Model):extend()

  class.fields = fields

  return class
end

local function load(class, text)
  return schema.load(class, vim.json.decode(text))
end

describe('agent.schema.Model:', function()
  it('applies defaults, with a fresh default for every instance', function()
    local a, b = Point({ x = 1 }), Point({ x = 2 })

    eq({ 1, 0 }, { a.x, a.y })
    assert.is_true(a.tags ~= b.tags)
    assert.is_not_nil(a.stamp)
    assert.is_true(a:is(Point))
  end)

  it('stores the fields on the instance itself', function()
    local point = Point({ x = 1, label = 'a' })

    eq(1, rawget(point, 'x'))
    eq('a', rawget(point, 'label'))
    eq(0, rawget(point, 'y'))
  end)

  it('loads a document, ignoring unknown keys', function()
    local point = load(Point, '{"x":3,"extra":true}')

    eq({ 3, 0 }, { point.x, point.y })
    assert.is_true(point:is(Point))
  end)

  it('reports a missing required field at the field itself', function()
    local value, errors = load(Point, '{"y":1}')

    assert.is_nil(value)
    eq({ { 'x' } }, errors)
  end)

  it('reports every failing field, each at its own path', function()
    local value, errors = load(Point, '{"x":"a","y":"b","label":1}')

    assert.is_nil(value)
    table.sort(errors, function(a, b)
      return a[1] < b[1]
    end)
    eq({ { 'label' }, { 'x' }, { 'y' } }, errors)
  end)

  it('rejects a non object', function()
    eq({ {} }, select(2, load(Point, '[1]')))
  end)

  it('dumps the fields that have a value and leaves out the empty optional ones', function()
    local dumped = schema.dump(Point, load(Point, '{"x":3,"stamp":"2026-12-06T10:00:00Z"}'))

    eq({ x = 3, y = 0, tags = {}, stamp = '2026-12-06T10:00:00Z' }, dumped)
  end)

  it('dumps null for a required field that holds nothing', function()
    local Required = declare({ id = schema.nullable(schema.str) })

    eq({ id = vim.NIL }, schema.dump(Required, load(Required, '{"id":null}')))
    eq({ { 'id' } }, select(2, load(Required, '{}')))
  end)

  it('dumps an object without fields as an empty object', function()
    local Empty = declare({})

    eq(vim.empty_dict(), schema.dump(Empty, load(Empty, '{}')))
  end)

  it('inherits the fields of its parent, overriding and adding by name', function()
    local Point3 = declare({ y = { schema.int, default = 9 }, z = { schema.int, default = 0 } }, Point)

    eq({ 9, 0 }, { Point3({ x = 1 }).y, Point3({ x = 1 }).z })
    eq(6, #Point3:get_layout().fields)
    eq(5, #Point:get_layout().fields)
    assert.is_true(Point3({ x = 1 }):is(Point))
  end)

  it('drops the inherited fields a subclass sets to false', function()
    local Slim = declare({ label = false, tags = false }, Point)

    eq(3, #Slim:get_layout().fields)
    eq(
      { x = 1, y = 0, stamp = '2026-12-06T10:00:00Z' },
      schema.dump(Slim, load(Slim, '{"x":1,"stamp":"2026-12-06T10:00:00Z"}'))
    )
  end)

  it('caches the effective fields per class, never reading the parent cache', function()
    local Child = declare({ z = schema.int }, Point)

    eq(5, #Point:get_layout().fields)
    eq(6, #Child:get_layout().fields)
    assert.is_true(Point:get_layout() == Point:get_layout())
    assert.is_true(Child:get_layout() ~= Point:get_layout())
  end)

  it('computes derived fields at dump and never dumps a load only field', function()
    local Rule = declare({
      n = { schema.int, default = 0 },
      hint = { schema.optional(schema.str), load_only = true },
      derived = {
        schema.optional(schema.str),
        derive = function(instance)
          return 'n' .. instance.n
        end,
      },
    })

    eq({ n = 0, derived = 'n0' }, schema.dump(Rule, Rule({})))
    eq({ n = 2, derived = 'n2' }, schema.dump(Rule, load(Rule, '{"n":2,"hint":"x"}')))
  end)

  it('lets a field without a default be omitted when it says so', function()
    local Loose = declare({ part = { declare({}), omittable = true } })

    assert.is_nil(load(Loose, '{}').part)
    eq({ { 'part' } }, select(2, load(Loose, '{"part":null}')))
  end)

  it('fails a load whose check fails, at the object', function()
    local Checked = declare({ n = schema.int })

    function Checked:check()
      return self.n > 0
    end

    assert.is_not_nil(load(Checked, '{"n":1}'))
    eq({ { 'a' } }, select(2, schema.load(schema.dict(Checked), { a = { n = 0 } })))
  end)

  it('lets a subclass inherit the check of its parent', function()
    local Checked = declare({ n = schema.int })

    function Checked:check()
      return self.n > 0
    end

    local Sub = declare({}, Checked)

    eq({ {} }, select(2, load(Sub, '{"n":0}')))
  end)

  it('lets a check fail the load at an ancestor path or at the root', function()
    local Leaf, Root = declare({}), declare({})

    function Leaf:check()
      return { valid = false, up = 1 }
    end

    function Root:check()
      return { valid = false, up = schema.ROOT }
    end

    eq({ { 'a' } }, select(2, schema.load(schema.dict(schema.dict(Leaf)), { a = { b = vim.empty_dict() } })))
    eq({ {} }, select(2, schema.load(schema.dict(Root), { a = vim.empty_dict() })))
  end)

  it('fills generated defaults from the injected environment', function()
    local Stamped = declare({
      at = { schema.datetime, default_factory = schema.now },
      id = {
        schema.int,
        default_factory = function(env)
          return env.generate_id()
        end,
      },
    })
    local env = {
      get_time = function()
        return 946684800.5
      end,
      generate_id = function()
        return 7
      end,
    }

    eq(
      { at = '2000-01-01T00:00:00.500000Z', id = 7 },
      schema.dump(Stamped, schema.load(Stamped, vim.empty_dict(), env))
    )
  end)

  it('takes a tag from the class field of the same name', function()
    local Cat = declare({ kind = schema.tag })

    Cat.kind = 'cat'

    eq('cat', Cat({}).kind)
    eq({ kind = 'cat' }, schema.dump(Cat, load(Cat, '{"kind":"cat"}')))
    eq({ { 'kind' } }, select(2, load(Cat, '{"kind":"dog"}')))
  end)

  it('rejects duplicate serialized names across inherited fields', function()
    local Parent = declare({ raw_arguments = { schema.optional(schema.str), serialized_name = 'args' } })
    local Child = declare({ args = schema.optional(schema.str) }, Parent)

    assert.has_error(function()
      Child({})
    end, 'duplicate serialized_name "args" on fields "args" and "raw_arguments"')
  end)
end)
