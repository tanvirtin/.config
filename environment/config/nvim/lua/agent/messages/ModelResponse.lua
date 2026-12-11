local Message = require('agent.messages.Message')
local types = require('agent.schema.types')
local unions = require('agent.messages.unions')
local attempt = require('agent.messages.attempt')
local RequestUsage = require('agent.messages.RequestUsage')

local str, optional = types.str, types.optional

---@class agent.messages.ModelResponse : agent.messages.Message
---@field blocks agent.schema.Model[]
---@field usage agent.messages.RequestUsage
---@field model_name? string
---@field model_id? string
---@field timestamp number
---@field request_timestamp? number
---@field duration? number
---@field provider_name? string
---@field provider_url? string
---@field pricing_provider? string
---@field canonical_system? string
---@field provider_details? table<string, any>
---@field provider_response_id? string
---@field finish_reason? 'stop'|'length'|'content_filter'|'tool_call'|'error'
---@field run_id? string
---@field conversation_id? string
---@field metadata? table<string, any>
---@field workspace_ref? agent.messages.WorkspaceRef
---@field history_digest? string
---@field failed_attempts? agent.messages.ModelRequestAttempt[]
---@field state 'complete'|'incomplete'|'suspended'|'interrupted'
---@field kind 'response'
local ModelResponse = Message:extend()

ModelResponse.kind = 'response'
ModelResponse.fields = {
  blocks = types.list(unions.response),
  usage = {
    RequestUsage,
    default_factory = function()
      return RequestUsage()
    end,
  },
  model_name = optional(str),
  model_id = optional(str),
  timestamp = { types.datetime, default_factory = types.now },
  request_timestamp = optional(types.datetime),
  duration = optional(types.duration),
  provider_name = optional(str),
  provider_url = optional(str),
  pricing_provider = optional(str),
  canonical_system = optional(str),
  provider_details = optional(types.dict(types.any)),
  provider_response_id = optional(str),
  finish_reason = optional(types.literal('stop', 'length', 'content_filter', 'tool_call', 'error')),
  run_id = optional(str),
  conversation_id = optional(str),
  metadata = optional(types.dict(types.any)),
  workspace_ref = optional(attempt.WorkspaceRef),
  history_digest = optional(str),
  failed_attempts = optional(types.list(attempt.ModelRequestAttempt)),
  state = { types.literal('complete', 'incomplete', 'suspended', 'interrupted'), default = 'complete' },
}

function ModelResponse:check()
  for _, block in ipairs(self.blocks) do
    if block.block_kind == 'speech' and block.speaker ~= 'assistant' then return false end
  end

  return true
end

return ModelResponse
