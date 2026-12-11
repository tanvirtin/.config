local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.SpeechTimestamp : agent.schema.Model
---@field text string
---@field start_ms integer
---@field duration_ms integer
---@field granularity 'word'|'segment'
local SpeechTimestamp = Model:extend()

SpeechTimestamp.fields = {
  text = types.str,
  start_ms = types.int,
  duration_ms = types.int,
  granularity = { types.literal('word', 'segment'), default = 'word' },
}

return SpeechTimestamp
