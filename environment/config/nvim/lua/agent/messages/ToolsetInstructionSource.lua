local InstructionSource = require('agent.messages.InstructionSource')
local types = require('agent.schema.types')

---@class agent.messages.ToolsetInstructionSource : agent.messages.InstructionSource
---@field id string
---@field kind 'toolset'
local ToolsetInstructionSource = InstructionSource:extend()

ToolsetInstructionSource.kind = 'toolset'
ToolsetInstructionSource.fields = {
  id = types.str,
}

return ToolsetInstructionSource
