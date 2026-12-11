local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local instruction_keys = require('agent.messages.instruction_keys')

---@class agent.messages.InstructionDigest : agent.messages.Block
---@field id? agent.messages.InstructionId
---@field dynamic boolean
---@field content_hash string
---@field block_kind 'instruction-digest'
local InstructionDigest = Block:extend()

InstructionDigest.block_kind = 'instruction-digest'
InstructionDigest.fields = {
  id = types.optional(instruction_keys.serialized),
  dynamic = { types.bool, default = false },
  content_hash = types.str,
}

return InstructionDigest
