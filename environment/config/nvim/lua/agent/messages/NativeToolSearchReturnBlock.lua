local types = require('agent.schema.types')
local tool_search = require('agent.messages.tool_search')
local NativeToolReturnBlock = require('agent.messages.NativeToolReturnBlock')

---@class agent.messages.NativeToolSearchReturnBlock : agent.messages.NativeToolReturnBlock
---@field content agent.messages.ToolSearchReturnContent
---@field block_kind 'native-tool-search-return'
local NativeToolSearchReturnBlock = NativeToolReturnBlock:extend()

NativeToolSearchReturnBlock.block_kind = 'native-tool-search-return'
NativeToolSearchReturnBlock.fields = {
  tool_name = { types.str, default = 'tool_search' },
  content = tool_search.ToolSearchReturnContent,
}

return NativeToolSearchReturnBlock
