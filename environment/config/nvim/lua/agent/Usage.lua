local Object = require('core.Object')

---@class agent.Usage : core.Object
---@field requests integer
---@field tool_calls integer
---@field input_tokens integer
---@field output_tokens integer
local Usage = Object:extend()

function Usage:constructor(carried)
  carried = carried or {}

  return {
    requests = carried.requests or 0,
    tool_calls = carried.tool_calls or 0,
    input_tokens = carried.input_tokens or 0,
    output_tokens = carried.output_tokens or 0,
  }
end

function Usage:get_total_tokens()
  return self.input_tokens + self.output_tokens
end

function Usage:add_response(usage)
  self.input_tokens = self.input_tokens + usage.input_tokens
  self.output_tokens = self.output_tokens + usage.output_tokens
end

function Usage:snapshot()
  return {
    requests = self.requests,
    tool_calls = self.tool_calls,
    input_tokens = self.input_tokens,
    output_tokens = self.output_tokens,
  }
end

return Usage
