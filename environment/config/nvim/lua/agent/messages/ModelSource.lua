local Source = require('agent.messages.Source')
local types = require('agent.schema.types')

---@class agent.messages.ModelSource : agent.messages.Source
---@field author string
---@field source_kind 'model'
local ModelSource = Source:extend()

ModelSource.source_kind = 'model'
ModelSource.fields = {
  author = types.str,
}

return ModelSource
