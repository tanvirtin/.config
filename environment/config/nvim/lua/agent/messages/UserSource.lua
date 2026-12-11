local Source = require('agent.messages.Source')

---@class agent.messages.UserSource : agent.messages.Source
---@field source_kind 'user'
local UserSource = Source:extend()

UserSource.source_kind = 'user'

return UserSource
