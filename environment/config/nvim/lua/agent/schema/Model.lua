local Object = require('core.Object')
local json = require('core.utils.json')
local types = require('agent.schema.types')
local errors = require('agent.schema.errors')
local default_env = require('agent.schema.env')

local NIL = json.null
local NO_OPTIONS = {}

---@class agent.schema.FieldOptions
---@field [1] table
---@field default? any
---@field default_factory? fun(env: table): any
---@field derive? fun(instance: table, stored: any): any
---@field load_only? boolean
---@field omittable? boolean
---@field serialized_name? string

---@alias agent.schema.FieldSpec table|agent.schema.FieldOptions|false

---@class agent.schema.Field
---@field name string
---@field serialized_name string
---@field type table
---@field default any
---@field default_factory? fun(env: table): any
---@field has_default boolean
---@field derive? fun(instance: table, stored: any): any
---@field load_only? boolean
---@field tag? boolean

---@class agent.schema.Layout
---@field fields agent.schema.Field[]
---@field defaulted agent.schema.Field[]
---@field by_name table<string, agent.schema.Field>
---@field check? fun(instance: table): boolean|{ valid: boolean, up: integer }

---@class agent.schema.Model : core.Object
---@field fields table<string, agent.schema.FieldSpec>
---@field check? fun(self: table): boolean|{ valid: boolean, up: integer }
local Model = Object:extend()

Model.fields = {}

function Model:_collect_lineage()
  local chain, class = {}, self

  while class do
    table.insert(chain, 1, class)
    class = getmetatable(class)
  end

  return chain
end

function Model:_resolve(name, spec)
  local options, descriptor = NO_OPTIONS, spec

  if spec ~= types.tag and spec[1] ~= nil then
    options, descriptor = spec, spec[1]
  end

  local field = {
    name = name,
    serialized_name = options.serialized_name or name,
    type = descriptor,
    default = options.default,
    default_factory = options.default_factory,
    derive = options.derive,
    load_only = options.load_only,
  }

  if spec == types.tag then
    local tag = self[name]

    if type(tag) ~= 'string' then error(string.format('tag field "%s" needs a string class field', name), 0) end

    field.type, field.default, field.tag = types.literal(tag), tag, true
  end

  field.accepts = field.type.accepts
  field.nullable_accepts = field.type.accepts_inner
  field.plain_dump = field.type.plain_dump

  field.has_default = field.default ~= nil
    or field.default_factory ~= nil
    or options.omittable == true
    or descriptor.optional == true

  return field
end

function Model:_compile()
  local specs = {}

  for _, ancestor in ipairs(self:_collect_lineage()) do
    for name, spec in pairs(rawget(ancestor, 'fields') or {}) do
      specs[name] = spec or nil
    end
  end

  local names = {}

  for name in pairs(specs) do
    names[#names + 1] = name
  end

  table.sort(names)

  local layout = { fields = {}, defaulted = {}, by_name = {}, check = self.check }
  local seen_serialized = {}

  for index, name in ipairs(names) do
    local field = self:_resolve(name, specs[name])
    local existing = seen_serialized[field.serialized_name]

    if existing then
      error(
        string.format(
          'duplicate serialized_name "%s" on fields "%s" and "%s"',
          field.serialized_name,
          existing,
          field.name
        ),
        0
      )
    end

    seen_serialized[field.serialized_name] = field.name
    layout.fields[index] = field
    layout.by_name[name] = field

    if field.default ~= nil or field.default_factory ~= nil then layout.defaulted[#layout.defaulted + 1] = field end
  end

  rawset(self, 'compiled', layout)

  return layout
end

---@return agent.schema.Layout
function Model:get_layout()
  return rawget(self, 'compiled') or self:_compile()
end

function Model:_resolve_default(field, env)
  if field.default_factory then return field.default_factory(env or default_env) end

  return field.default
end

function Model:constructor(values, env)
  local fields = self:get_layout().fields
  local instance = {}

  for index = 1, #fields do
    local field = fields[index]
    local name = field.name
    local value = values and values[name]

    if value == nil then value = self:_resolve_default(field, env) end

    instance[name] = value
  end

  return instance
end

function Model:_load_field(field, doc, path, errs)
  local name = field.serialized_name
  local raw = doc[name]

  if raw == nil then
    if field.has_default then return { valid = true } end

    errors.add(errs, errors.build_child_path(path, name))

    return { valid = false }
  end

  if field.accepts and field.accepts(raw) then return { valid = true, value = raw } end

  if field.nullable_accepts then
    if raw == NIL then return { valid = true } end
    if field.nullable_accepts(raw) then return { valid = true, value = raw } end
  end

  return field.type:load(raw, errors.build_child_path(path, name), errs)
end

function Model:_load_fields(fields, doc, path, errs)
  local instance, valid = {}, true

  for _, field in ipairs(fields) do
    local validation = self:_load_field(field, doc, path, errs)
    local ok, value = validation and validation.valid, validation and validation.value
    if ok then
      instance[field.name] = value
    else
      valid = false
    end
  end

  if valid then return instance end
end

function Model:_apply_defaults(instance, fields, env)
  for _, field in ipairs(fields) do
    local name = field.name
    if instance[name] == nil then instance[name] = self:_resolve_default(field, env) end
  end
end

function Model:load(doc, path, errs)
  if not types.is_object(doc) then
    errors.add(errs, path)

    return { valid = false }
  end

  local layout = self:get_layout()
  local instance = self:_load_fields(layout.fields, doc, path, errs)
  if not instance then return { valid = false } end

  self:_apply_defaults(instance, layout.defaulted, errs.env)
  setmetatable(instance, self)

  local passed, up = true, 0

  if layout.check then
    local validation = layout.check(instance)
    if type(validation) == 'table' then
      passed, up = validation.valid, validation.up
    else
      passed = validation
    end
  end

  if not passed then
    errors.add(errs, errors.build_ancestor_path(path, up))

    return { valid = false }
  end

  return { valid = true, value = instance }
end

function Model:dump(value)
  local fields = self:get_layout().fields
  local out = {}

  for index = 1, #fields do
    local field = fields[index]

    if not field.load_only then
      local name = field.serialized_name
      local stored = rawget(value, field.name)

      if field.derive then stored = field.derive(value, stored) end

      if stored ~= nil then
        if field.plain_dump then
          out[name] = stored
        else
          out[name] = field.type:dump(stored)
        end
      elseif not field.has_default then
        out[name] = NIL
      end
    end
  end

  if next(out) == nil then return json.empty_object() end

  return out
end

function Model:is_instance(value)
  return types.is_owned_by(value, self)
end

return Model
