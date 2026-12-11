local types = require('agent.schema.types')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')

local optional = types.optional

---@class agent.messages.NativeToolReturnBlock : agent.messages.ToolReturnBlock
---@field provider_name? string
---@field provider_details? table<string, any>
---@field block_kind 'native-tool-return'
local NativeToolReturnBlock = ToolReturnBlock:extend()

NativeToolReturnBlock.block_kind = 'native-tool-return'
NativeToolReturnBlock.fields = {
  provider_name = optional(types.str),
  provider_details = optional(types.dict(types.any)),
  retry = false,
}

return NativeToolReturnBlock
