local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local retry = require('agent.messages.retry')
local content = require('agent.messages.content')
local identifier = require('agent.schema.identifier')

local str, optional = types.str, types.optional

---@class agent.messages.ToolReturnBlock : agent.messages.Block
---@field tool_name string
---@field content any
---@field tool_call_id string
---@field tool_kind? string
---@field ui_visibility? 'public'|'redacted'|'private'
---@field metadata? any
---@field timestamp number
---@field outcome 'success'|'failed'|'denied'|'interrupted'|'retried'
---@field retry? agent.messages.ToolRetryInfo
---@field block_kind 'tool-return'
local ToolReturnBlock = Block:extend()

ToolReturnBlock.block_kind = 'tool-return'
ToolReturnBlock.fields = {
  tool_name = str,
  content = content.tool_value,
  tool_call_id = {
    str,
    default_factory = function(env)
      return identifier.generate('call_', env)
    end,
  },
  tool_kind = optional(str),
  ui_visibility = optional(types.literal('public', 'redacted', 'private')),
  metadata = optional(types.any),
  timestamp = { types.datetime, default_factory = types.now },
  outcome = {
    types.literal('success', 'failed', 'denied', 'interrupted', 'retried'),
    default = 'success',
  },
  retry = optional(retry.ToolRetryInfo),
}

return ToolReturnBlock
