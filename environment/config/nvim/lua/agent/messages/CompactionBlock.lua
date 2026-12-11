local Block = require('agent.messages.Block')
local types = require('agent.schema.types')

local str, optional = types.str, types.optional

---@class agent.messages.CompactionBlock : agent.messages.Block
---@field content? string
---@field id? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field metadata? table<string, any>
---@field block_kind 'compaction'
local CompactionBlock = Block:extend()

CompactionBlock.block_kind = 'compaction'
CompactionBlock.fields = {
  content = optional(str),
  id = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
  metadata = optional(types.dict(types.any)),
}

return CompactionBlock
