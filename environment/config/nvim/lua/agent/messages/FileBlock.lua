local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local content = require('agent.messages.content')

local str, optional = types.str, types.optional

---@class agent.messages.FileBlock : agent.messages.Block
---@field content agent.messages.BinaryContent
---@field id? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field block_kind 'file'
local FileBlock = Block:extend()

FileBlock.block_kind = 'file'
FileBlock.fields = {
  content = content.BinaryContent,
  id = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
}

return FileBlock
