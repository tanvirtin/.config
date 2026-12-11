local Source = require('agent.messages.Source')
local types = require('agent.schema.types')

---@class agent.messages.ToolResultSource : agent.messages.Source
---@field tool_name string
---@field tool_call_id? string
---@field source_kind 'tool-result'
local ToolResultSource = Source:extend()

ToolResultSource.source_kind = 'tool-result'
ToolResultSource.fields = {
  tool_name = types.str,
  tool_call_id = types.optional(types.str),
}

return ToolResultSource
