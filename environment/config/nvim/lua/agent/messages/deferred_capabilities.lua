local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

local str, optional = types.str, types.optional

local deferred_capabilities = {}

---@class agent.messages.LoadCapabilityArgs : agent.schema.Model
---@field id string
local LoadCapabilityArgs = Model:extend()

LoadCapabilityArgs.fields = {
  id = str,
}

---@class agent.messages.LoadCapabilityReturn : agent.schema.Model
---@field message? string
---@field instructions? string
local LoadCapabilityReturn = Model:extend()

LoadCapabilityReturn.fields = {
  message = optional(str),
  instructions = optional(str),
}

deferred_capabilities.LoadCapabilityArgs = LoadCapabilityArgs
deferred_capabilities.LoadCapabilityReturn = LoadCapabilityReturn

return deferred_capabilities
