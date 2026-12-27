local Object = require('core.Object')
local json = require('core.utils.json')
local list = require('core.utils.list')
local object = require('core.utils.object')
local str = require('core.utils.str')
local JsonScanner = require('agent.schema.JsonScanner')

local NIL = json.null

---@class agent.output.JsonSchemaProcessor : core.Object
---@field name string
---@field display_name string
---@field schema table
local JsonSchemaProcessor = Object:extend()

function JsonSchemaProcessor:constructor(schema, options)
  assert(type(schema) == 'table', 'output_schema must be a JSON Schema table')
  options = options or {}

  return {
    name = options.name or 'json_schema',
    display_name = options.name or 'json_schema',
    schema = object.deep_copy(schema),
  }
end

function JsonSchemaProcessor:_strip_fences(raw)
  local trimmed = str.trim(raw)
  local fenced = trimmed:match('^```[%w_%-]*%s*\n(.-)\n```$')
  if fenced then return str.trim(fenced) end

  return trimmed
end

function JsonSchemaProcessor:_build_detail(kind, loc, message, input)
  return { type = kind, loc = loc, msg = message, input = input }
end

function JsonSchemaProcessor:_append_loc(loc, segment)
  local next_loc = {}

  for index = 1, #loc do
    next_loc[index] = loc[index]
  end

  next_loc[#next_loc + 1] = segment

  return next_loc
end

function JsonSchemaProcessor:_is_object(value)
  return type(value) == 'table' and value ~= NIL and not list.is_list(value)
end

function JsonSchemaProcessor:_is_array(value)
  return type(value) == 'table' and value ~= NIL and list.is_list(value)
end

function JsonSchemaProcessor:_is_type(value, expected)
  if expected == 'null' then return value == NIL end
  if expected == 'string' then return type(value) == 'string' end
  if expected == 'boolean' then return type(value) == 'boolean' end
  if expected == 'number' then return type(value) == 'number' end
  if expected == 'integer' then return type(value) == 'number' and value % 1 == 0 end
  if expected == 'array' then return self:_is_array(value) end
  if expected == 'object' then return self:_is_object(value) end

  return true
end

function JsonSchemaProcessor:_check_type(value, expected, loc, details)
  if expected == nil then return true end

  if type(expected) == 'string' then
    if self:_is_type(value, expected) then return true end

    details[#details + 1] = self:_build_detail('type_error', loc, 'Expected value of type ' .. expected, value)
    return false
  end

  if list.is_list(expected) then
    for _, kind in ipairs(expected) do
      if self:_is_type(value, kind) then return true end
    end

    details[#details + 1] =
      self:_build_detail('type_error', loc, 'Expected value of type ' .. table.concat(expected, ' or '), value)
    return false
  end

  return true
end

function JsonSchemaProcessor:_check_enum(value, allowed, loc, details)
  for _, candidate in ipairs(allowed) do
    if object.deep_equal(value, candidate) then return true end
  end

  details[#details + 1] = self:_build_detail('enum', loc, 'Value is not one of the allowed enum values', value)
  return false
end

function JsonSchemaProcessor:_validate_value(value, node, loc, details)
  if type(node) ~= 'table' then return end

  if node.const ~= nil and not object.deep_equal(value, node.const) then
    details[#details + 1] = self:_build_detail('const', loc, 'Value does not match required constant', value)
    return
  end

  if list.is_list(node.enum) and not self:_check_enum(value, node.enum, loc, details) then return end

  if not self:_check_type(value, node.type, loc, details) then return end

  if type(value) == 'string' then
    if type(node.minLength) == 'number' and #value < node.minLength then
      details[#details + 1] = self:_build_detail(
        'string_too_short',
        loc,
        'String must have at least ' .. node.minLength .. ' characters',
        value
      )
    end
    if type(node.maxLength) == 'number' and #value > node.maxLength then
      details[#details + 1] = self:_build_detail(
        'string_too_long',
        loc,
        'String must have at most ' .. node.maxLength .. ' characters',
        value
      )
    end
  elseif type(value) == 'number' then
    if type(node.minimum) == 'number' and value < node.minimum then
      details[#details + 1] = self:_build_detail('greater_than_equal', loc, 'Value must be >= ' .. node.minimum, value)
    end
    if type(node.maximum) == 'number' and value > node.maximum then
      details[#details + 1] = self:_build_detail('less_than_equal', loc, 'Value must be <= ' .. node.maximum, value)
    end
  elseif self:_is_array(value) then
    if type(node.minItems) == 'number' and #value < node.minItems then
      details[#details + 1] =
        self:_build_detail('too_short', loc, 'Array must contain at least ' .. node.minItems .. ' items', value)
    end
    if type(node.maxItems) == 'number' and #value > node.maxItems then
      details[#details + 1] =
        self:_build_detail('too_long', loc, 'Array must contain at most ' .. node.maxItems .. ' items', value)
    end
    if type(node.items) == 'table' then
      for index, item in ipairs(value) do
        self:_validate_value(item, node.items, self:_append_loc(loc, index), details)
      end
    end
  elseif self:_is_object(value) then
    local properties = type(node.properties) == 'table' and node.properties or {}
    for _, key in ipairs(list.is_list(node.required) and node.required or {}) do
      if value[key] == nil then
        details[#details + 1] = self:_build_detail('missing', self:_append_loc(loc, key), 'Field required', value)
      end
    end

    local keys = object.keys(value)
    table.sort(keys)
    for _, key in ipairs(keys) do
      local prop_schema = properties[key]
      if prop_schema ~= nil then
        self:_validate_value(value[key], prop_schema, self:_append_loc(loc, key), details)
      elseif node.additionalProperties == false then
        details[#details + 1] = self:_build_detail(
          'extra_forbidden',
          self:_append_loc(loc, key),
          'Extra inputs are not permitted',
          value[key]
        )
      elseif type(node.additionalProperties) == 'table' then
        self:_validate_value(value[key], node.additionalProperties, self:_append_loc(loc, key), details)
      end
    end
  end
end

function JsonSchemaProcessor:validate(raw)
  if type(raw) ~= 'string' then
    return nil, { self:_build_detail('json_invalid', {}, 'Expected JSON text output', raw) }
  end

  local text = self:_strip_fences(raw)
  local syntax_error = JsonScanner.find_syntax_error(text)
  if syntax_error then return nil, { self:_build_detail('json_invalid', {}, syntax_error, raw) } end

  local ok, decoded = pcall(json.decode, text)
  if not ok then return nil, { self:_build_detail('json_invalid', {}, tostring(decoded), raw) } end

  local details = {}
  self:_validate_value(decoded, self.schema, {}, details)
  if #details > 0 then return nil, details end

  return decoded, nil
end

function JsonSchemaProcessor:execute(instance)
  return { kind = 'object', name = self.name, value = instance }
end

return JsonSchemaProcessor
