local InstructionSource = require('agent.messages.InstructionSource')
local types = require('agent.schema.types')

---@class agent.messages.CapabilityInstructionSource : agent.messages.InstructionSource
---@field id string
---@field kind 'capability'
local CapabilityInstructionSource = InstructionSource:extend()

CapabilityInstructionSource.kind = 'capability'
CapabilityInstructionSource.fields = {
  id = types.str,
}

return CapabilityInstructionSource
