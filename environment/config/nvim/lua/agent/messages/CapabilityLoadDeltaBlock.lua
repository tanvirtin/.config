local Block = require('agent.messages.Block')
local types = require('agent.schema.types')

local str = types.str

---@class agent.messages.CapabilityLoadDeltaBlock : agent.messages.Block
---@field loaded string[]
---@field tool_call_id? string
---@field block_kind 'capability-load-delta'
local CapabilityLoadDeltaBlock = Block:extend()

CapabilityLoadDeltaBlock.block_kind = 'capability-load-delta'
CapabilityLoadDeltaBlock.fields = {
  loaded = { types.list(str), default_factory = types.create_empty },
  tool_call_id = types.optional(str),
}

return CapabilityLoadDeltaBlock
