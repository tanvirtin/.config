local Object = require('core.Object')
local errors = require('agent.errors')
local tokens = require('agent.tokens')
local json = require('core.utils.json')
local types = require('agent.schema.types')
local TextBlock = require('agent.messages.TextBlock')
local RequestUsage = require('agent.messages.RequestUsage')
local ModelResponse = require('agent.messages.ModelResponse')
local ThinkingBlock = require('agent.messages.ThinkingBlock')
local ToolCallBlock = require('agent.messages.ToolCallBlock')

local ResponseAssembler = Object:extend()

ResponseAssembler.THINK_OPEN = '<think>'
ResponseAssembler.THINK_CLOSE = '</think>'

function ResponseAssembler:constructor(model, stream, settings)
  local response = stream and stream.response
    or ModelResponse({ blocks = {}, model_name = model:get_model_name() }, model.env)
  response.model_name = model:get_model_name()
  response.provider_name = model:get_provider_name()
  response.timestamp = types.now(model.env)

  return {
    model = model,
    stream = stream,
    settings = settings,
    response = response,
    content = {},
    calls = {},
    call_slots = {},
    published_text = false,
    in_think = false,
    think_buffer = '',
  }
end

function ResponseAssembler:_publish_block(entry, block)
  entry.block = block
  if self.stream then
    entry.index = self.stream:start(block, true)
  else
    self.response.blocks[#self.response.blocks + 1] = block
  end
end

function ResponseAssembler:_close_content(next_kind)
  local active = self.active_content
  if not active then return end
  if self.stream then self.stream:close_block(active.index, next_kind) end
  self.active_content = nil
end

function ResponseAssembler:_append_content(kind, constructor, piece)
  if piece == nil or piece == '' then return end

  if self.active_content and self.active_content.block.block_kind ~= kind then self:_close_content(kind) end

  local entry = self.active_content
  if not entry then
    entry = { fragments = not self.stream and { piece } or nil }
    self.active_content = entry
    self.content[#self.content + 1] = entry
    local block = constructor({ content = piece, provider_name = self.response.provider_name }, self.model.env)
    self:_publish_block(entry, block)
  elseif self.stream then
    self.stream:apply_delta({ block_delta_kind = kind, content_delta = piece }, entry.index)
  else
    entry.fragments[#entry.fragments + 1] = piece
  end
end

function ResponseAssembler:_emit_text_chunk(piece)
  if piece == nil or piece == '' then return end

  self:_append_content('text', TextBlock, piece)
  if type(self.settings.on_delta) == 'function' then
    self.published_text = true
    self.settings.on_delta(piece)
  end
end

function ResponseAssembler:_find_tag_prefix(text, tag)
  local max_len = math.min(#text, #tag - 1)

  for len = max_len, 1, -1 do
    if text:sub(-len) == tag:sub(1, len) then return len end
  end

  return 0
end

function ResponseAssembler:_consume_text(piece)
  if piece == nil or piece == '' then return end

  local remaining = self.think_buffer .. piece
  self.think_buffer = ''

  while remaining ~= '' do
    if not self.in_think then
      local open_pos = remaining:find(ResponseAssembler.THINK_OPEN, 1, true)
      if open_pos then
        self:_emit_text_chunk(remaining:sub(1, open_pos - 1))
        self.in_think = true
        remaining = remaining:sub(open_pos + #ResponseAssembler.THINK_OPEN)
      else
        local hold = self:_find_tag_prefix(remaining, ResponseAssembler.THINK_OPEN)
        if hold > 0 then
          self:_emit_text_chunk(remaining:sub(1, #remaining - hold))
          self.think_buffer = remaining:sub(#remaining - hold + 1)
        else
          self:_emit_text_chunk(remaining)
        end
        break
      end
    else
      local close_pos = remaining:find(ResponseAssembler.THINK_CLOSE, 1, true)
      if close_pos then
        self:_append_content('thinking', ThinkingBlock, remaining:sub(1, close_pos - 1))
        self.in_think = false
        remaining = remaining:sub(close_pos + #ResponseAssembler.THINK_CLOSE)
      else
        local hold = self:_find_tag_prefix(remaining, ResponseAssembler.THINK_CLOSE)
        if hold > 0 then
          self:_append_content('thinking', ThinkingBlock, remaining:sub(1, #remaining - hold))
          self.think_buffer = remaining:sub(#remaining - hold + 1)
        else
          self:_append_content('thinking', ThinkingBlock, remaining)
        end
        break
      end
    end
  end
end

function ResponseAssembler:_flush_think_buffer()
  if self.think_buffer == '' then return end

  local leftover = self.think_buffer
  self.think_buffer = ''

  if self.in_think then
    self:_append_content('thinking', ThinkingBlock, leftover)
  else
    self:_emit_text_chunk(leftover)
  end
end

function ResponseAssembler:_start_tool_call(entry)
  if not entry.tool_name or entry.tool_name == '' then return end

  if not entry.tool_call_id or entry.tool_call_id == '' then
    entry.tool_call_id = 'call-' .. tostring(self.model.env.generate_id())
  end

  self:_flush_think_buffer()
  self:_close_content('tool-call')
  self:_publish_block(
    entry,
    ToolCallBlock({
      tool_name = entry.tool_name,
      raw_arguments = entry.raw_arguments,
      tool_call_id = entry.tool_call_id,
      provider_name = self.response.provider_name,
    }, self.model.env)
  )
end

function ResponseAssembler:_append_tool_arguments(entry, arguments)
  if not arguments or arguments == '' then return end

  if self.stream then
    self.stream:apply_delta({
      block_delta_kind = 'tool-call',
      arguments_delta = arguments,
      tool_call_id = entry.block.tool_call_id,
    }, entry.index)
  else
    entry.block.raw_arguments = entry.block.raw_arguments .. arguments
  end
end

function ResponseAssembler:_append_tool_call(delta)
  local entry = self.call_slots[delta.index]
  local has_id = type(delta.tool_call_id) == 'string' and delta.tool_call_id ~= ''
  local same_id = has_id and entry and delta.tool_call_id == entry.tool_call_id
  local has_new_id = has_id and entry and entry.tool_call_id ~= nil and delta.tool_call_id ~= entry.tool_call_id
  local has_new_name = not same_id
    and type(delta.tool_name) == 'string'
    and delta.tool_name ~= ''
    and entry
    and entry.tool_name ~= nil
    and (entry.block ~= nil or entry.raw_arguments ~= '' or delta.tool_name ~= entry.tool_name)

  if not entry or has_new_id or has_new_name then
    entry = { raw_arguments = '' }
    self.call_slots[delta.index] = entry
    self.calls[#self.calls + 1] = entry
  end

  if entry.block then return self:_append_tool_arguments(entry, delta.arguments_delta) end

  entry.tool_name = entry.tool_name or delta.tool_name
  entry.tool_call_id = entry.tool_call_id or delta.tool_call_id
  entry.raw_arguments = entry.raw_arguments .. (delta.arguments_delta or '')
  if entry.tool_name and entry.tool_call_id then self:_start_tool_call(entry) end
end

function ResponseAssembler:_accept_metadata(delta)
  if delta.model_id then self.response.model_id = delta.model_id end
  if delta.usage then
    self.usage = RequestUsage(delta.usage, self.model.env)
    self.response.usage = self.usage
  end
  if delta.finish_reason ~= nil then self.finish_reason = delta.finish_reason end
end

function ResponseAssembler:accept_payload(payload)
  local event = self.model.protocol:decode_event(payload)
  if not event or self.stream_error then return end

  local delta = self.model.protocol:parse_delta(event)
  if delta.error ~= nil and delta.error ~= json.null then
    self.stream_error = delta.error
    return
  end

  self:_accept_metadata(delta)
  self:_append_content('thinking', ThinkingBlock, delta.thinking)
  self:_consume_text(delta.text)

  for _, call in ipairs(delta.tool_call_deltas) do
    self:_append_tool_call(call)
  end
end

function ResponseAssembler:join_content()
  self:_flush_think_buffer()
  if self.stream then return end

  for _, entry in ipairs(self.content) do
    entry.block.content = table.concat(entry.fragments)
  end
end

function ResponseAssembler:get_partial_response()
  if #self.response.blocks > 0 and (self.stream or self.published_text) then return self.response end
end

function ResponseAssembler:_check_finish(done_marker, partial)
  local missing_finish = self.finish_reason == nil and done_marker == false
  local stream_error = self.stream_error
  if not (stream_error or self.finish_reason == 'error' or missing_finish) then return end

  if partial then partial.state = 'interrupted' end
  local detail = type(stream_error) == 'table' and stream_error.message or stream_error
  local message = missing_finish and not stream_error and 'The provider stream ended without a finish reason.'
    or 'The provider aborted the response.'
  errors.raise('ProviderResponseMalformed', type(detail) == 'string' and detail or message, {
    provider = true,
    partial_response = partial,
  })
end

function ResponseAssembler:finish(history, done_marker, partial)
  self:_flush_think_buffer()
  self:_check_finish(done_marker, partial)

  local started = 0
  for _, entry in ipairs(self.calls) do
    if not entry.block then self:_start_tool_call(entry) end
    if entry.block then started = started + 1 end
  end

  local response = self.response
  response.finish_reason = self.model.protocol:finish(self.finish_reason, started)
  response.usage = self.usage or tokens.estimate(history, response)

  return response
end

return ResponseAssembler
