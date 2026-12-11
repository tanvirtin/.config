local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local citations = require('agent.messages.citations')

local str, optional = types.str, types.optional

---@class agent.messages.TextBlock : agent.messages.Block
---@field content string
---@field id? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field citations? agent.messages.Citation[]
---@field block_kind 'text'
local TextBlock = Block:extend()

TextBlock.block_kind = 'text'
TextBlock.fields = {
  content = str,
  id = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
  citations = optional(types.list(citations.Citation)),
}

return TextBlock
