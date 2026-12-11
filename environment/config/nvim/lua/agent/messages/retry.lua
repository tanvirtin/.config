local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

local str, int, optional = types.str, types.int, types.optional

local retry = {}

---@class agent.messages.ToolRetryInfo : agent.schema.Model
---@field cause 'validation_error'|'model_retry'|'unknown_tool'|'unavailable_tool'
---@field attempt? integer
---@field max_retries? integer
local ToolRetryInfo = Model:extend()

ToolRetryInfo.fields = {
  cause = types.literal('validation_error', 'model_retry', 'unknown_tool', 'unavailable_tool'),
  attempt = optional(int),
  max_retries = optional(int),
}

---@class agent.messages.FeedbackRetryInfo : agent.schema.Model
---@field cause 'validation_error'|'no_output'|'model_retry'
---@field attempt? integer
---@field max_retries? integer
local FeedbackRetryInfo = Model:extend()

FeedbackRetryInfo.fields = {
  cause = types.literal('validation_error', 'no_output', 'model_retry'),
  attempt = optional(int),
  max_retries = optional(int),
}

---@class agent.messages.ErrorDetail : agent.schema.Model
---@field type string
---@field loc (integer|string)[]
---@field msg string
---@field input any
---@field ctx? table<string, any>
---@field url? string
local ErrorDetail = Model:extend()

ErrorDetail.fields = {
  type = str,
  loc = types.list(types.union(int, str)),
  msg = str,
  input = types.any,
  ctx = optional(types.dict(types.any)),
  url = optional(str),
}

retry.ToolRetryInfo = ToolRetryInfo
retry.FeedbackRetryInfo = FeedbackRetryInfo
retry.ErrorDetail = ErrorDetail

return retry
