local types = require('agent.schema.types')
local tool_search = require('agent.messages.tool_search')
local ToolCallBlock = require('agent.messages.ToolCallBlock')

local str = types.str

---@class agent.messages.NativeToolSearchCallBlock : agent.messages.ToolCallBlock
---@field args? string|agent.messages.ToolSearchArgs
---@field block_kind 'native-tool-search-call'
local NativeToolSearchCallBlock = ToolCallBlock:extend()

NativeToolSearchCallBlock.block_kind = 'native-tool-search-call'
NativeToolSearchCallBlock.fields = {
  tool_name = { str, default = 'tool_search' },
  raw_arguments = false,
  args = types.optional(types.union(str, tool_search.ToolSearchArgs)),
}

return NativeToolSearchCallBlock
