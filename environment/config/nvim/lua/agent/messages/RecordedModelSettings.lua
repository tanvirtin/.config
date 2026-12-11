local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.RecordedModelSettings : agent.schema.Model
---@field thinking? 'minimal'|'low'|'medium'|'high'|'xhigh'|'max'
local RecordedModelSettings = Model:extend()

RecordedModelSettings.fields = {
  thinking = types.optional(types.literal('minimal', 'low', 'medium', 'high', 'xhigh', 'max')),
}

return RecordedModelSettings
