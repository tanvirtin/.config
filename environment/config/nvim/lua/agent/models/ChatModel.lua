local object = require('core.utils.object')
local errors = require('agent.errors')
local Object = require('core.Object')
local render = require('agent.messages.render')
local ChatCompletions = require('agent.protocols.ChatCompletions')
local Transport = require('agent.providers.Transport')
local ResponseAssembler = require('agent.models.ResponseAssembler')

---@class agent.models.ChatModel : core.Object
---@field model_name string
---@field provider_name string
---@field base_url string
---@field api_key? string
---@field headers table
---@field env? table
---@field transport table
---@field protocol table
---@field extra_headers? fun(conversation_id: string): table
local ChatModel = Object:extend()

function ChatModel:constructor(options)
  return {
    model_route = options.model_route or options.name,
    model_name = options.model_name or options.model,
    provider_name = options.provider_name or options.provider,
    base_url = options.base_url,
    api_key = options.api_key,
    headers = options.headers or {},
    env = options.env,
    transport = options.transport or Transport(),
    protocol = options.protocol or ChatCompletions(),
    extra_headers = options.extra_headers,
    extra_body = options.extra_body,
    connect_timeout = options.connect_timeout,
    context_window = type(options.context_window) == 'number' and options.context_window > 0 and options.context_window
      or nil,
    local_server = options.is_local == true,
  }
end

function ChatModel:begin() end

function ChatModel:get_model_route()
  return self.model_route or self.model_name
end

function ChatModel:get_model_name()
  return self.model_name
end

function ChatModel:get_provider_name()
  return self.provider_name
end

function ChatModel:is_local()
  return self.local_server == true
end

function ChatModel:get_context_window()
  return self.context_window
end

function ChatModel:get_endpoint_key()
  return type(self.base_url) == 'string' and self.base_url:gsub('/+$', '') or nil
end

function ChatModel:build_url()
  return (self.base_url:gsub('/+$', '')) .. '/chat/completions'
end

function ChatModel:request_headers(conversation_id)
  local headers = { ['Content-Type'] = 'application/json', Accept = 'text/event-stream' }

  if self.extra_headers then
    for name, value in pairs(self.extra_headers(conversation_id or self:get_model_route())) do
      headers[name] = value
    end
  end

  if self.api_key ~= nil and self.api_key ~= '' then headers.Authorization = 'Bearer ' .. self.api_key end

  for name, value in pairs(self.headers) do
    headers[name] = value
  end

  return headers
end

function ChatModel:_detect_failure(result, partial_response)
  if (result.code and result.code ~= 0) or not result.status then
    local message = result.code and result.code ~= 0 and 'connection failed' or 'no response'
    if result.stderr and result.stderr ~= '' then message = result.stderr end
    errors.raise('ProviderConnectionFailed', message, { provider = true, partial_response = partial_response })
  end

  if result.status >= 400 then
    local failure = errors.build_provider_error({
      kind = result.status == 429 and 'rate_limit' or 'http',
      status = result.status,
      body = (result.body or ''):sub(1, 2000),
    }, self:get_model_name())
    local headers = result.headers or {}
    local milliseconds = tonumber(headers['retry-after-ms'])
    local seconds = milliseconds and milliseconds / 1000 or tonumber(headers['retry-after'])
    failure.retry_after = seconds and seconds >= 0 and seconds < math.huge and seconds or nil
    failure.should_retry = headers['x-should-retry'] ~= 'false'
    failure.partial_response = partial_response
    error(failure, 0)
  end
end

function ChatModel:request(history, settings, options)
  settings = settings or {}

  local extra_body
  if type(self.extra_body) == 'table' or type(settings.extra_body) == 'table' then
    extra_body = object.extend({}, self.extra_body or {}, settings.extra_body or {})
  end

  local body = self.protocol:build_body(history, {
    model = self.model_name,
    tools = options and options.tools,
    settings = settings,
    extra_body = extra_body,
  })

  local assembler = ResponseAssembler(self, options and options.stream, settings)
  local last_message = history[#history]
  local request = {
    url = self:build_url(),
    headers = self:request_headers(last_message and last_message.conversation_id),
    body = render.format_json(body),
  }
  if self.connect_timeout ~= nil then request.connect_timeout = self.connect_timeout end

  local result = self.transport:stream(request, function(payload)
    assembler:accept_payload(payload)
  end)

  assembler:join_content()
  local partial = assembler:get_partial_response()
  self:_detect_failure(result, partial)

  return assembler:finish(history, result.done_marker, partial)
end

return ChatModel
