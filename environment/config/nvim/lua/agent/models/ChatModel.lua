local errors = require('agent.errors')
local tokens = require('agent.tokens')
local types = require('agent.schema.types')
local Model = require('agent.models.Model')
local render = require('agent.messages.render')
local ChatCompletions = require('agent.protocols.ChatCompletions')
local TextBlock = require('agent.messages.TextBlock')
local Transport = require('agent.providers.Transport')
local RequestUsage = require('agent.messages.RequestUsage')
local ModelResponse = require('agent.messages.ModelResponse')
local ThinkingBlock = require('agent.messages.ThinkingBlock')
local ToolCallBlock = require('agent.messages.ToolCallBlock')

---@class agent.models.ChatModel : agent.models.Model
---@field model string
---@field provider string
---@field base_url string
---@field api_key? string
---@field headers table
---@field env? table
---@field transport table
---@field protocol table
---@field extra_headers? fun(conversation_id: string): table
local ChatModel = Model:extend()

function ChatModel:constructor(options)
  return {
    name = options.name,
    model = options.model,
    provider = options.provider,
    base_url = options.base_url,
    api_key = options.api_key,
    headers = options.headers or {},
    env = options.env,
    transport = options.transport or Transport(),
    protocol = options.protocol or ChatCompletions(),
    extra_headers = options.extra_headers,
  }
end

function ChatModel:begin() end

function ChatModel:get_model_name()
  return self.model
end

function ChatModel:get_provider_name()
  return self.provider
end

function ChatModel:build_url()
  return (self.base_url:gsub('/+$', '')) .. '/chat/completions'
end

function ChatModel:request_headers(conversation_id)
  local headers = { ['Content-Type'] = 'application/json', Accept = 'text/event-stream' }

  if self.extra_headers then
    for name, value in pairs(self.extra_headers(conversation_id or self.name)) do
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

  local body = self.protocol:build_body(history, {
    model = self.model,
    tools = options and options.tools,
    settings = settings,
  })

  local stream = options and options.stream
  local response = stream and stream.response
    or ModelResponse({ blocks = {}, model_name = self:get_model_name() }, self.env)
  response.model_name = self:get_model_name()
  response.provider_name = self:get_provider_name()
  response.timestamp = types.now(self.env)

  local content, slots, calls = {}, {}, {}
  local active_content
  local usage, finish, stream_error
  local published_text = false

  local function publish(entry, block)
    entry.block = block
    if stream then
      entry.index = stream:start(block, true)
    else
      response.blocks[#response.blocks + 1] = block
    end
  end

  local function close_content(next_kind)
    if not active_content then return end
    if stream then stream:close_block(active_content.index, next_kind) end
    active_content = nil
  end

  local function append_content(kind, constructor, piece)
    if piece == nil or piece == '' then return end

    if active_content and active_content.block.block_kind ~= kind then close_content(kind) end

    local entry = active_content
    if not entry then
      entry = { fragments = not stream and { piece } or nil }
      active_content = entry
      content[#content + 1] = entry
      publish(entry, constructor({ content = piece, provider_name = self.provider }, self.env))
    elseif stream then
      stream:apply_delta({ block_delta_kind = kind, content_delta = piece }, entry.index)
    else
      entry.fragments[#entry.fragments + 1] = piece
    end
  end

  local function start_call(entry)
    close_content('tool-call')
    publish(
      entry,
      ToolCallBlock({
        tool_name = entry.name,
        args = entry.args,
        tool_call_id = entry.id,
        provider_name = self.provider,
      }, self.env)
    )
  end

  local function append_call(delta)
    local entry = slots[delta.index]
    if not entry then
      entry = { args = '' }
      slots[delta.index] = entry
      calls[#calls + 1] = entry
    end

    if entry.block then
      if not delta.arguments or delta.arguments == '' then return end
      if stream then
        stream:apply_delta({
          block_delta_kind = 'tool_call',
          args_delta = delta.arguments,
          tool_call_id = entry.block.tool_call_id,
        }, entry.index)
      else
        entry.block.args = entry.block.args .. delta.arguments
      end
      return
    end

    entry.name = entry.name or delta.name
    entry.id = entry.id or delta.id
    entry.args = entry.args .. (delta.arguments or '')
    if entry.name and entry.id then start_call(entry) end
  end

  local result = self.transport:stream({
    url = self:build_url(),
    headers = self:request_headers(history[#history] and history[#history].conversation_id),
    body = render.format_json(body),
  }, function(payload)
    local event = self.protocol:decode_event(payload)
    if not event or stream_error then return end

    local delta = self.protocol:parse_delta(event)
    if delta.error ~= nil and delta.error ~= vim.NIL then
      stream_error = delta.error
      return
    end

    if delta.model_id then response.model_id = delta.model_id end

    if delta.usage then
      usage = RequestUsage(delta.usage, self.env)
      response.usage = usage
    end
    if delta.finish_reason ~= nil then finish = delta.finish_reason end

    append_content('thinking', ThinkingBlock, delta.thinking)
    append_content('text', TextBlock, delta.text)
    if delta.text and delta.text ~= '' and type(settings.on_delta) == 'function' then
      published_text = true
      settings.on_delta(delta.text)
    end

    for _, call in ipairs(delta.calls) do
      append_call(call)
    end
  end)

  if not stream then
    for _, entry in ipairs(content) do
      entry.block.content = table.concat(entry.fragments)
    end
  end
  local partial = #response.blocks > 0 and (stream or published_text) and response or nil
  self:_detect_failure(result, partial)

  local missing_finish = finish == nil and result.done_marker == false
  if stream_error or finish == 'error' or missing_finish then
    if partial then partial.state = 'interrupted' end
    local detail = type(stream_error) == 'table' and stream_error.message or stream_error
    local message = missing_finish and not stream_error and 'The provider stream ended without a finish reason.'
      or 'The provider aborted the response.'
    errors.raise('ProviderResponseMalformed', type(detail) == 'string' and detail or message, {
      provider = true,
      partial_response = partial,
    })
  end

  for _, entry in ipairs(calls) do
    if not entry.block then start_call(entry) end
  end

  response.finish_reason = self.protocol:finish(finish, #calls)
  response.usage = usage or tokens.estimate(history, response)
  return response
end

return ChatModel
