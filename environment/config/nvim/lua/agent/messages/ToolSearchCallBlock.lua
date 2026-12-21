local types = require('agent.schema.types')
local tool_search = require('agent.messages.tool_search')
local ToolCallBlock = require('agent.messages.ToolCallBlock')

local str = types.str

---@class agent.messages.ToolSearchCallBlock : agent.messages.ToolCallBlock
---@field args? string|agent.messages.ToolSearchArgs
---@field block_kind 'tool-search-call'
local ToolSearchCallBlock = ToolCallBlock:extend()

ToolSearchCallBlock.block_kind = 'tool-search-call'
ToolSearchCallBlock.fields = {
  tool_name = { str, default = 'search_tools' },
  raw_arguments = false,
  args = types.optional(types.union(str, tool_search.ToolSearchArgs)),
}

return ToolSearchCallBlock
