local InstructionSource = require('agent.messages.InstructionSource')

---@class agent.messages.AgentInstructionSource : agent.messages.InstructionSource
---@field kind 'agent'
local AgentInstructionSource = InstructionSource:extend()

AgentInstructionSource.kind = 'agent'

return AgentInstructionSource
