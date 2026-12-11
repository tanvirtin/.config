local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local authority = require('agent.messages.authority')
local instruction_keys = require('agent.messages.instruction_keys')

local str = types.str

---@class agent.messages.InstructionDeltaBlock : agent.messages.Block
---@field id? agent.messages.InstructionId
---@field content? string
---@field base_hash? string
---@field authority 'operator'|'user'|'none'
---@field block_kind 'instruction-delta'
local InstructionDeltaBlock = Block:extend()

InstructionDeltaBlock.block_kind = 'instruction-delta'
InstructionDeltaBlock.fields = {
  id = types.nullable(instruction_keys.serialized),
  content = types.nullable(str),
  base_hash = types.optional(str),
  authority = { authority, default = 'operator' },
}

return InstructionDeltaBlock
