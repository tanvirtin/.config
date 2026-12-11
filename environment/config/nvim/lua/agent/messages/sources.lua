local schema = require('agent.schema')
local UserSource = require('agent.messages.UserSource')
local ModelSource = require('agent.messages.ModelSource')
local OperatorSource = require('agent.messages.OperatorSource')
local ImportedSource = require('agent.messages.ImportedSource')
local WorkspaceSource = require('agent.messages.WorkspaceSource')
local ToolResultSource = require('agent.messages.ToolResultSource')
local CapabilitySource = require('agent.messages.CapabilitySource')

local sources = schema.tagged('source_kind', {
  OperatorSource,
  WorkspaceSource,
  ToolResultSource,
  UserSource,
  ModelSource,
  ImportedSource,
  CapabilitySource,
})

return sources
