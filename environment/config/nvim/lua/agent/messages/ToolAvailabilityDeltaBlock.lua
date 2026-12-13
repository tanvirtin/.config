local Block = require('agent.messages.Block')
local types = require('agent.schema.types')

local str = types.str

---@class agent.messages.ToolAvailabilityDeltaBlock : agent.messages.Block
---@field tools_added string[]
---@field tool_call_id? string
---@field block_kind 'tool-availability-delta'
local ToolAvailabilityDeltaBlock = Block:extend()

ToolAvailabilityDeltaBlock.block_kind = 'tool-availability-delta'
ToolAvailabilityDeltaBlock.fields = {
  tools_added = { types.list(str), default_factory = types.create_empty },
  tool_call_id = types.optional(str),
}

return ToolAvailabilityDeltaBlock
