local types = require('agent.schema.types')
local ToolCallBlock = require('agent.messages.ToolCallBlock')
local deferred_capabilities = require('agent.messages.deferred_capabilities')

local str = types.str

---@class agent.messages.LoadCapabilityCallBlock : agent.messages.ToolCallBlock
---@field args? string|agent.messages.LoadCapabilityArgs
---@field block_kind 'capability-load-call'
local LoadCapabilityCallBlock = ToolCallBlock:extend()

LoadCapabilityCallBlock.block_kind = 'capability-load-call'
LoadCapabilityCallBlock.fields = {
  tool_name = { str, default = 'load_capability' },
  raw_arguments = false,
  args = types.optional(types.union(str, deferred_capabilities.LoadCapabilityArgs)),
}

return LoadCapabilityCallBlock
