local types = require('agent.schema.types')
local tool_search = require('agent.messages.tool_search')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')

---@class agent.messages.ToolSearchReturnBlock : agent.messages.ToolReturnBlock
---@field content agent.messages.ToolSearchReturnContent
---@field block_kind 'tool-search-return'
local ToolSearchReturnBlock = ToolReturnBlock:extend()

ToolSearchReturnBlock.block_kind = 'tool-search-return'
ToolSearchReturnBlock.fields = {
  tool_name = { types.str, default = 'search_tools' },
  content = tool_search.ToolSearchReturnContent,
}

return ToolSearchReturnBlock
