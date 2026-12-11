local Block = require('agent.messages.Block')
local types = require('agent.schema.types')

local str, optional = types.str, types.optional

---@class agent.messages.SystemPromptBlock : agent.messages.Block
---@field content string
---@field timestamp number
---@field dynamic_ref? string
---@field context_id? string
---@field scope 'conversation'|'request'
---@field metadata? table<string, any>
---@field block_kind 'system-prompt'
local SystemPromptBlock = Block:extend()

SystemPromptBlock.block_kind = 'system-prompt'
SystemPromptBlock.fields = {
  content = str,
  timestamp = { types.datetime, default_factory = types.now },
  dynamic_ref = optional(str),
  context_id = optional(str),
  scope = { types.literal('conversation', 'request'), default = 'conversation' },
  metadata = optional(types.dict(types.any)),
}

return SystemPromptBlock
