local Source = require('agent.messages.Source')
local types = require('agent.schema.types')
local authority = require('agent.messages.authority')

---@class agent.messages.CapabilitySource : agent.messages.Source
---@field capability_id string
---@field authority 'operator'|'user'|'none'
---@field source_kind 'capability'
local CapabilitySource = Source:extend()

CapabilitySource.source_kind = 'capability'
CapabilitySource.fields = {
  capability_id = types.str,
  authority = authority,
}

return CapabilitySource
