local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local schema = require('agent.schema')
local InstructionBlock = require('agent.messages.InstructionBlock')
local InstructionDigest = require('agent.messages.InstructionDigest')

local entries = schema.tagged('block_kind', { InstructionBlock, InstructionDigest }, true)

---@class agent.messages.InstructionBaselineBlock : agent.messages.Block
---@field instructions (agent.messages.InstructionBlock|agent.messages.InstructionDigest)[]
---@field block_kind 'instruction-baseline'
local InstructionBaselineBlock = Block:extend()

InstructionBaselineBlock.block_kind = 'instruction-baseline'
InstructionBaselineBlock.fields = {
  instructions = types.list(entries),
}

return InstructionBaselineBlock
