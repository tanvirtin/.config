local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local content = require('agent.messages.content')
local SpeechTimestamp = require('agent.messages.SpeechTimestamp')

local str, optional = types.str, types.optional

---@class agent.messages.SpeechBlock : agent.messages.Block
---@field speaker 'user'|'assistant'
---@field transcript? string
---@field audio? agent.messages.BinaryContent
---@field interrupted_at_ms? integer
---@field timestamps? agent.messages.SpeechTimestamp[]
---@field id? string
---@field provider_name? string
---@field provider_details? table<string, any>
---@field block_kind 'speech'
local SpeechBlock = Block:extend()

SpeechBlock.block_kind = 'speech'
SpeechBlock.fields = {
  speaker = types.literal('user', 'assistant'),
  transcript = optional(str),
  audio = optional(content.BinaryContent),
  interrupted_at_ms = optional(types.int),
  timestamps = optional(types.list(SpeechTimestamp)),
  id = optional(str),
  provider_name = optional(str),
  provider_details = optional(types.dict(types.any)),
}

return SpeechBlock
