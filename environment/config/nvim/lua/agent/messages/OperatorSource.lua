local Source = require('agent.messages.Source')

---@class agent.messages.OperatorSource : agent.messages.Source
---@field source_kind 'operator'
local OperatorSource = Source:extend()

OperatorSource.source_kind = 'operator'

return OperatorSource
