local Source = require('agent.messages.Source')
local types = require('agent.schema.types')

---@class agent.messages.ImportedSource : agent.messages.Source
---@field harness string
---@field source_kind 'imported'
local ImportedSource = Source:extend()

ImportedSource.source_kind = 'imported'
ImportedSource.fields = {
  harness = types.str,
}

return ImportedSource
