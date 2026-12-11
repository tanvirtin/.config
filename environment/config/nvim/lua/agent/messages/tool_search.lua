local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

local str = types.str

local tool_search = {}

---@class agent.messages.ToolSearchArgs : agent.schema.Model
---@field queries string[]
local ToolSearchArgs = Model:extend()

ToolSearchArgs.fields = {
  queries = types.list(str),
}

---@class agent.messages.ToolSearchMatch : agent.schema.Model
---@field name string
local ToolSearchMatch = Model:extend()

ToolSearchMatch.fields = {
  name = str,
}

---@class agent.messages.ToolSearchReturnContent : agent.schema.Model
---@field discovered_tools agent.messages.ToolSearchMatch[]
---@field message? string
local ToolSearchReturnContent = Model:extend()

ToolSearchReturnContent.fields = {
  discovered_tools = types.list(ToolSearchMatch),
  message = types.optional(str),
}

tool_search.ToolSearchArgs = ToolSearchArgs
tool_search.ToolSearchMatch = ToolSearchMatch
tool_search.ToolSearchReturnContent = ToolSearchReturnContent

return tool_search
