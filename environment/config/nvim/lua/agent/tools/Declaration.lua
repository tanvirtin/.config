local schema = require('core.schema')
local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

local str, optional = types.str, types.optional

---@class agent.tools.Declaration : agent.schema.Model
---@field name string
---@field description? string
---@field parameters table
local Declaration = Model:extend()

Declaration.fields = {
  name = str,
  description = optional(str),
  parameters = types.dict(types.any),
}

function Declaration.coerce(source)
  if getmetatable(source) == Declaration then return source end

  return Declaration({
    name = source.name,
    description = source.description,
    parameters = source.parameters or schema.parameters(source.fields),
  })
end

function Declaration.build(spec)
  return Declaration({
    name = spec.name,
    description = spec.description,
    parameters = schema.parameters(spec.params),
  })
end

function Declaration:copy_with_description(description)
  return Declaration({ name = self.name, description = description, parameters = self.parameters })
end

return Declaration
