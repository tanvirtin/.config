local types = require('agent.schema.types')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')
local deferred_capabilities = require('agent.messages.deferred_capabilities')

---@class agent.messages.LoadCapabilityReturnBlock : agent.messages.ToolReturnBlock
---@field content agent.messages.LoadCapabilityReturn
---@field block_kind 'capability-load-return'
local LoadCapabilityReturnBlock = ToolReturnBlock:extend()

LoadCapabilityReturnBlock.block_kind = 'capability-load-return'
LoadCapabilityReturnBlock.fields = {
  tool_name = { types.str, default = 'load_capability' },
  content = deferred_capabilities.LoadCapabilityReturn,
}

return LoadCapabilityReturnBlock
