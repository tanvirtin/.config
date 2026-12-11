local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local instruction_keys = require('agent.messages.instruction_keys')

---@class agent.messages.InstructionBlock : agent.messages.Block
---@field content string
---@field dynamic boolean
---@field on_change 'rewrite'|'append'
---@field name? string
---@field id? agent.messages.InstructionId
---@field block_kind 'instruction'
local InstructionBlock = Block:extend()

InstructionBlock.block_kind = 'instruction'
InstructionBlock.fields = {
  content = types.str,
  dynamic = { types.bool, default = false },
  on_change = { types.literal('rewrite', 'append'), default = 'rewrite' },
  name = types.optional(types.str),
  id = types.optional(instruction_keys.serialized),
}

return InstructionBlock
