local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

local int = types.int

local function nonzero(_, stored)
  if stored ~= 0 then return stored end
end

local function counter()
  return { int, default = 0 }
end

---@class agent.messages.RequestUsage : agent.schema.Model
---@field input_tokens integer
---@field cache_write_tokens integer
---@field cache_write_1h_tokens integer
---@field cache_read_tokens integer
---@field output_tokens integer
---@field unmeasured_requests integer
---@field output_reasoning_tokens integer
---@field input_audio_tokens integer
---@field cache_audio_read_tokens integer
---@field output_audio_tokens integer
---@field audio_seconds number
---@field details table<string, integer>
---@field cost? number
local RequestUsage = Model:extend()

RequestUsage.fields = {
  input_tokens = counter(),
  cache_write_tokens = counter(),
  cache_write_1h_tokens = counter(),
  cache_read_tokens = counter(),
  output_tokens = counter(),
  unmeasured_requests = { int, default = 0, derive = nonzero },
  output_reasoning_tokens = counter(),
  input_audio_tokens = counter(),
  cache_audio_read_tokens = counter(),
  output_audio_tokens = counter(),
  audio_seconds = { types.float, default = 0 },
  details = { types.dict(int), default_factory = types.empty },
  cost = types.optional(types.float),
}

return RequestUsage
