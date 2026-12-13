local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local identifier = require('agent.schema.identifier')

local str, optional = types.str, types.optional

---@class agent.messages.ToolCallBlock : agent.messages.Block
---@field tool_name string
---@field raw_arguments? string|table<string, any>
---@field tool_call_id string
---@field tool_kind? string
---@field ui_visibility? 'public'|'redacted'|'private'
---@field id? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field block_kind 'tool-call'
local ToolCallBlock = Block:extend()

ToolCallBlock.block_kind = 'tool-call'
ToolCallBlock.fields = {
  tool_name = str,
  raw_arguments = { optional(types.union(str, types.dict(types.any))), serialized_name = 'args' },
  tool_call_id = {
    str,
    default_factory = function(env)
      return identifier.generate('call_', env)
    end,
  },
  tool_kind = optional(str),
  ui_visibility = optional(types.literal('public', 'redacted', 'private')),
  id = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
}

return ToolCallBlock
