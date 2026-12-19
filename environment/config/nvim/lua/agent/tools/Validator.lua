local Object = require('core.Object')
local json = require('core.utils.json')
local core_object = require('core.utils.object')
local arguments = require('agent.tools.arguments')

local NIL = json.null

---@class agent.tools.Validator : core.Object
---@field model agent.schema.Model
---@field env table
local Validator = Object:extend()

function Validator:constructor(model, env)
  return { model = model, env = env }
end

function Validator:_build_detail(kind, loc, message, input)
  return { type = kind, loc = loc, msg = message, input = input }
end

function Validator:_coerce_integer(value, loc)
  if type(value) == 'number' then
    if value % 1 == 0 then return value end

    return nil,
      self:_build_detail(
        'int_from_float',
        loc,
        'Input should be a valid integer, got a number with a fractional part',
        value
      )
  end

  if type(value) == 'string' then
    local parsed = tonumber(value:match('^%s*([+-]?%d+)%s*$'))

    if parsed then return parsed end

    return nil,
      self:_build_detail(
        'int_parsing',
        loc,
        'Input should be a valid integer, unable to parse string as an integer',
        value
      )
  end

  return nil, self:_build_detail('int_type', loc, 'Input should be a valid integer', value)
end

function Validator:_coerce_float(value, loc)
  if type(value) == 'number' then return value end

  if type(value) == 'string' then
    local parsed = tonumber(value)

    if parsed then return parsed end

    return nil,
      self:_build_detail(
        'float_parsing',
        loc,
        'Input should be a valid number, unable to parse string as a number',
        value
      )
  end

  return nil, self:_build_detail('float_type', loc, 'Input should be a valid number', value)
end

function Validator:_coerce_string(value, loc)
  if type(value) == 'string' then return value end

  return nil, self:_build_detail('string_type', loc, 'Input should be a valid string', value)
end

local TRUTHY = { ['1'] = true, t = true, y = true, yes = true, on = true, ['true'] = true }
local FALSY = { ['0'] = false, f = false, n = false, no = false, off = false, ['false'] = false }

function Validator:_coerce_boolean(value, loc)
  if type(value) == 'boolean' then return value end

  local key = type(value) == 'string' and value:lower() or (type(value) == 'number' and tostring(value))

  if key and TRUTHY[key] then return true end

  if key and FALSY[key] ~= nil then return false end

  if type(value) == 'string' or type(value) == 'number' then
    return nil,
      self:_build_detail('bool_parsing', loc, 'Input should be a valid boolean, unable to interpret input', value)
  end

  return nil, self:_build_detail('bool_type', loc, 'Input should be a valid boolean', value)
end

local SCALAR_COERCERS = {
  int = Validator._coerce_integer,
  float = Validator._coerce_float,
  str = Validator._coerce_string,
  bool = Validator._coerce_boolean,
}

function Validator:_coerce_field(field, value, loc)
  local descriptor = field.type

  if descriptor.name == 'nullable' then
    if value == NIL then return nil end

    if field.nullable_accepts and field.nullable_accepts(value) then return value end

    return nil, self:_build_detail('invalid', loc, 'Input is invalid', value)
  end

  local coerce_scalar = SCALAR_COERCERS[descriptor.name]

  if coerce_scalar then return coerce_scalar(self, value, loc) end

  if descriptor.is_instance and descriptor:is_instance(value) then return value end

  return nil, self:_build_detail('invalid', loc, 'Input is invalid', value)
end

function Validator:_dedupe_details(details)
  local root, seen = nil, false

  for _, entry in ipairs(details) do
    if #entry.loc <= 1 then
      if not seen then
        root, seen = entry.input, true
      elseif core_object.deep_equal(entry.input, root) then
        entry.input = nil
      end
    end
  end

  return details
end

function Validator:check(raw)
  local object, problem = arguments.decode(raw)

  if not object then return nil, self:_dedupe_details({ problem }) end

  local layout = self.model:get_layout()
  local values, details = {}, {}

  for _, field in ipairs(layout.fields) do
    local value = object[field.name]

    if value == nil then
      if not field.has_default then
        details[#details + 1] = self:_build_detail('missing', { field.name }, 'Field required', object)
      end
    else
      local converted, problem_detail = self:_coerce_field(field, value, { field.name })

      if problem_detail then
        details[#details + 1] = problem_detail
      else
        values[field.name] = converted
      end
    end
  end

  local extras = core_object.keys(object)

  table.sort(extras)

  for _, name in ipairs(extras) do
    if not layout.by_name[name] then
      details[#details + 1] =
        self:_build_detail('extra_forbidden', { name }, 'Extra inputs are not permitted', object[name])
    end
  end

  if #details > 0 then return nil, self:_dedupe_details(details) end

  return values, nil
end

function Validator:create_instance(values)
  return self.model(values, self.env)
end

return Validator
