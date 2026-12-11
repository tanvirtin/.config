local Block = require('agent.messages.Block')
local types = require('agent.schema.types')

local str, optional = types.str, types.optional

---@class agent.messages.ThinkingBlock : agent.messages.Block
---@field content string
---@field id? string
---@field signature? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field block_kind 'thinking'
local ThinkingBlock = Block:extend()

ThinkingBlock.block_kind = 'thinking'
ThinkingBlock.fields = {
  content = str,
  id = optional(str),
  signature = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
}

return ThinkingBlock
