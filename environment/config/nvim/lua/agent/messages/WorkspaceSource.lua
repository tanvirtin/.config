local Source = require('agent.messages.Source')
local types = require('agent.schema.types')
local authority = require('agent.messages.authority')

---@class agent.messages.WorkspaceSource : agent.messages.Source
---@field path string
---@field authority 'operator'|'user'|'none'
---@field source_kind 'workspace'
local WorkspaceSource = Source:extend()

WorkspaceSource.source_kind = 'workspace'
WorkspaceSource.fields = {
  path = types.str,
  authority = authority,
}

return WorkspaceSource
