local Object = require('core.Object')
local errors = require('agent.errors')

local DEFAULT_REQUEST_LIMIT = 50

---@class agent.UsageLimits : core.Object
---@field request_limit? integer
---@field tool_calls_limit? integer
---@field input_tokens_limit? integer
---@field output_tokens_limit? integer
---@field total_tokens_limit? integer
---@field per_request_input_tokens_limit? integer
local UsageLimits = Object:extend()

function UsageLimits:constructor(options)
  options = options or {}

  return {
    request_limit = options.request_limit or DEFAULT_REQUEST_LIMIT,
    tool_calls_limit = options.tool_calls_limit,
    input_tokens_limit = options.input_tokens_limit,
    output_tokens_limit = options.output_tokens_limit,
    total_tokens_limit = options.total_tokens_limit,
    per_request_input_tokens_limit = options.per_request_input_tokens_limit,
  }
end

function UsageLimits:snapshot()
  return {
    request_limit = self.request_limit,
    tool_calls_limit = self.tool_calls_limit,
    input_tokens_limit = self.input_tokens_limit,
    output_tokens_limit = self.output_tokens_limit,
    total_tokens_limit = self.total_tokens_limit,
    per_request_input_tokens_limit = self.per_request_input_tokens_limit,
  }
end

function UsageLimits:_raise_exceeded(message)
  errors.raise('LimitExceeded', message)
end

function UsageLimits:check_before_request(usage)
  if usage.requests >= self.request_limit then
    self:_raise_exceeded(string.format('The next request would exceed the request_limit of %d.', self.request_limit))
  end

  if self.input_tokens_limit and usage.input_tokens > self.input_tokens_limit then
    self:_raise_exceeded(
      string.format(
        'The next request would exceed the input_tokens_limit of %d (input_tokens=%d).',
        self.input_tokens_limit,
        usage.input_tokens
      )
    )
  end

  if self.total_tokens_limit and usage:get_total_tokens() > self.total_tokens_limit then
    self:_raise_exceeded(
      string.format(
        'The next request would exceed the total_tokens_limit of %d (total_tokens=%d).',
        self.total_tokens_limit,
        usage:get_total_tokens()
      )
    )
  end
end

function UsageLimits:check_tokens(usage)
  if self.input_tokens_limit and usage.input_tokens > self.input_tokens_limit then
    self:_raise_exceeded(
      string.format(
        'Exceeded the input_tokens_limit of %d (input_tokens=%d).',
        self.input_tokens_limit,
        usage.input_tokens
      )
    )
  end

  if self.output_tokens_limit and usage.output_tokens > self.output_tokens_limit then
    self:_raise_exceeded(
      string.format(
        'Exceeded the output_tokens_limit of %d (output_tokens=%d).',
        self.output_tokens_limit,
        usage.output_tokens
      )
    )
  end

  if self.total_tokens_limit and usage:get_total_tokens() > self.total_tokens_limit then
    self:_raise_exceeded(
      string.format(
        'Exceeded the total_tokens_limit of %d (total_tokens=%d).',
        self.total_tokens_limit,
        usage:get_total_tokens()
      )
    )
  end
end

function UsageLimits:check_before_tool_calls(projected)
  if self.tool_calls_limit and projected > self.tool_calls_limit then
    self:_raise_exceeded(
      string.format(
        'The next tool call(s) would exceed the tool_calls_limit of %d (tool_calls=%d).',
        self.tool_calls_limit,
        projected
      )
    )
  end
end

function UsageLimits:check_per_request_input_tokens(request_input_tokens)
  local limit = self.per_request_input_tokens_limit

  if limit and request_input_tokens > limit then
    self:_raise_exceeded(
      string.format(
        'Exceeded the per_request_input_tokens_limit of %d (request_input_tokens=%d).',
        limit,
        request_input_tokens
      )
    )
  end
end

return UsageLimits
