local Model = require('agent.schema.Model')
local types = require('agent.schema.types')
local RequestUsage = require('agent.messages.RequestUsage')

local str, optional = types.str, types.optional

local attempt = {}

---@class agent.messages.WorkspaceRef : agent.schema.Model
---@field provider string
---@field id string
local WorkspaceRef = Model:extend()

WorkspaceRef.fields = {
  provider = str,
  id = str,
}

---@class agent.messages.ModelRequestAttempt : agent.schema.Model
---@field model_name string
---@field provider_name? string
---@field outcome 'error'|'rejected'
---@field error? string
---@field timestamp number
---@field duration number
---@field usage? agent.messages.RequestUsage
---@field kind 'retry'|'fallback'
---@field retry_after? number
local ModelRequestAttempt = Model:extend()

ModelRequestAttempt.fields = {
  model_name = str,
  provider_name = optional(str),
  outcome = types.literal('error', 'rejected'),
  error = optional(str),
  timestamp = types.datetime,
  duration = types.duration,
  usage = optional(RequestUsage),
  kind = { types.literal('retry', 'fallback'), default = 'fallback' },
  retry_after = optional(types.float),
}

attempt.WorkspaceRef = WorkspaceRef
attempt.ModelRequestAttempt = ModelRequestAttempt

return attempt
