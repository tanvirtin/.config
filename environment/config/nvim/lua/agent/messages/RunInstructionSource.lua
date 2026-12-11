local InstructionSource = require('agent.messages.InstructionSource')

---@class agent.messages.RunInstructionSource : agent.messages.InstructionSource
---@field kind 'run'
local RunInstructionSource = InstructionSource:extend()

RunInstructionSource.kind = 'run'

return RunInstructionSource
