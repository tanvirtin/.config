local Object = require('core.Object')
local types = require('agent.schema.types')
local errors = require('agent.schema.errors')

---@class agent.schema.TaggedUnion : core.Object
---@field key string
---@field classes table<string, agent.schema.Model>
---@field first? agent.schema.Model
local TaggedUnion = Object:extend()

function TaggedUnion:constructor(key, classes, report_first)
  local union = { key = key, classes = {}, first = report_first and classes[1] or nil }

  for _, class in ipairs(classes or {}) do
    local field = class:get_layout().by_name[key]
    local tag = field and field.tag and field.default

    if type(tag) ~= 'string' then error(string.format('a class has no "%s" tag field', key), 2) end

    if union.classes[tag] then error(string.format('tag "%s" is already registered', tag), 2) end

    union.classes[tag] = class
  end

  return union
end

function TaggedUnion:load(doc, path, errs)
  local object = types.is_object(doc)
  local tag = object and doc[self.key]
  local class = self.classes[tag] or (object and tag ~= nil and self.first) or nil

  if not class then
    errors.add(errs, path)

    return false
  end

  return class:load(doc, path, errs)
end

function TaggedUnion:find_class(value)
  local class = type(value) == 'table' and self.classes[rawget(value, self.key)]

  if class and class:is_instance(value) then return class end
end

function TaggedUnion:is_instance(value)
  return self:find_class(value) ~= nil
end

function TaggedUnion:collect_tags()
  local tags = {}

  for tag in pairs(self.classes) do
    tags[#tags + 1] = tag
  end

  table.sort(tags)

  return tags
end

function TaggedUnion:dispatch(value, handlers)
  for tag in pairs(self.classes) do
    if not handlers[tag] then error(string.format('no handler for "%s" "%s"', self.key, tag), 2) end
  end

  for tag in pairs(handlers) do
    if not self.classes[tag] then error(string.format('"%s" is not a registered "%s"', tag, self.key), 2) end
  end

  local class = self:find_class(value)

  if not class then error(string.format('no "%s" class owns this value', self.key), 2) end

  return handlers[rawget(value, self.key)](value)
end

function TaggedUnion:dump(value)
  local class = self:find_class(value)

  if not class then error(string.format('no "%s" class owns this value', self.key), 2) end

  return class:dump(value)
end

return TaggedUnion
