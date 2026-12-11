local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.Source : agent.schema.Model
---@field source_kind string
local Source = Model:extend()

Source.fields = {
  source_kind = types.tag,
}

return Source
