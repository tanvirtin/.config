local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.InstructionSource : agent.schema.Model
---@field kind string
local InstructionSource = Model:extend()

InstructionSource.fields = {
  kind = types.tag,
}

return InstructionSource
