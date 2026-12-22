local Message = require('agent.messages.Message')
local types = require('agent.schema.types')
local unions = require('agent.messages.unions')

local str, optional = types.str, types.optional

---@class agent.messages.ModelRequest : agent.messages.Message
---@field blocks agent.schema.Model[]
---@field timestamp? number
---@field instructions? string
---@field run_id? string
---@field conversation_id? string
---@field metadata? table<string, any>
---@field state 'complete'|'interrupted'
---@field kind 'request'
local ModelRequest = Message:extend()

ModelRequest.kind = 'request'
ModelRequest.fields = {
  blocks = types.list(unions.request),
  timestamp = optional(types.datetime),
  instructions = optional(str),
  run_id = optional(str),
  conversation_id = optional(str),
  metadata = optional(types.dict(types.any)),
  state = { types.literal('complete', 'interrupted'), default = 'complete' },
}

function ModelRequest._is_admissible(block)
  if block.block_kind == 'speech' then return block.speaker == 'user' end

  if block.block_kind == 'compaction' then
    return block.provider_name == nil and block.id == nil and block.provider_details == nil
  end

  return true
end

function ModelRequest:check()
  for _, block in ipairs(self.blocks) do
    if not ModelRequest._is_admissible(block) then return false end
  end

  return true
end

return ModelRequest
