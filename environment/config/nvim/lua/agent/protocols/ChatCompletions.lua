local Object = require('core.Object')
local str = require('core.utils.str')
local object = require('core.utils.object')
local json = require('core.utils.json')
local render = require('agent.messages.render')
local tokens = require('agent.tokens')

---@class agent.protocols.ChatCompletions : core.Object
---@field include_usage boolean
---@field replay_reasoning boolean
local ChatCompletions = Object:extend()

ChatCompletions.SETTINGS = {
  'temperature',
  'top_p',
  'top_k',
  'min_p',
  'repeat_penalty',
  'max_tokens',
  'max_completion_tokens',
  'reasoning_effort',
  'enable_thinking',
  'cache_prompt',
  'chat_template_kwargs',
  'options',
  'keep_alive',
  'response_format',
  'parallel_tool_calls',
  'stop',
  'seed',
  'presence_penalty',
  'frequency_penalty',
}

function ChatCompletions:constructor(options)
  options = options or {}

  return {
    include_usage = options.include_usage ~= false,
    replay_reasoning = options.replay_reasoning == true,
  }
end

function ChatCompletions:_format_text(value)
  if value == nil or value == json.null then return '' end

  if type(value) == 'string' then return value end

  return render.format_json(value)
end

function ChatCompletions:_extract_image(block)
  local content = block.content

  if type(content) ~= 'table' then return nil end

  if content.kind == 'binary' and content.data ~= nil and content.media_type ~= nil then
    return {
      type = 'image_url',
      image_url = { url = 'data:' .. content.media_type .. ';base64,' .. str.encode_base64(content.data) },
    }
  end

  if content.url ~= nil and (content.kind == 'image-url' or (content.media_type or ''):match('^image/')) then
    return { type = 'image_url', image_url = { url = content.url } }
  end
end

function ChatCompletions:_encode_tool_call(block)
  local args = block.raw_arguments

  if type(args) ~= 'string' then args = render.format_json(args or {}) end

  return {
    id = block.tool_call_id,
    type = 'function',
    ['function'] = { name = block.tool_name, arguments = args },
  }
end

local REQUEST_ROLES = {
  ['system-prompt'] = 'system',
  prompt = 'user',
  text = 'user',
  ['retry-feedback'] = 'user',
  compaction = 'user',
}

function ChatCompletions:_encode_prompt_content(value)
  if type(value) ~= 'table' then return self:_format_text(value) end

  local parts = {}

  for _, item in ipairs(value) do
    if type(item) == 'string' then
      parts[#parts + 1] = { type = 'text', text = item }
    elseif type(item) == 'table' then
      if item.kind == 'text-content' then
        parts[#parts + 1] = { type = 'text', text = item.content or '' }
      else
        local image = self:_extract_image({ content = item })

        parts[#parts + 1] = image or { type = 'text', text = self:_format_text(item) }
      end
    end
  end

  return parts
end

function ChatCompletions:_encode_speech_block(block)
  local role = block.speaker == 'assistant' and 'assistant' or 'user'
  local text = block.transcript ~= nil and block.transcript or block.content

  return { role = role, content = self:_format_text(text) }
end

function ChatCompletions:_encode_prompt_block(block)
  return { role = 'user', content = self:_encode_prompt_content(block.content) }
end

function ChatCompletions:_encode_tool_return_block(block)
  return { role = 'tool', tool_call_id = block.tool_call_id, content = tokens.format_value(block.content) }
end

function ChatCompletions:_encode_file_block(block)
  local part = self:_extract_image(block)

  return part and { role = 'user', content = { part } } or nil
end

ChatCompletions.REQUEST_ENCODERS = {
  speech = ChatCompletions._encode_speech_block,
  prompt = ChatCompletions._encode_prompt_block,
  ['tool-return'] = ChatCompletions._encode_tool_return_block,
  file = ChatCompletions._encode_file_block,
}

function ChatCompletions:_encode_request_block(block)
  local encode = ChatCompletions.REQUEST_ENCODERS[block.block_kind]
  if encode then return encode(self, block) end

  local role = REQUEST_ROLES[block.block_kind]
  if role then return { role = role, content = self:_format_text(block.content) } end
end

function ChatCompletions:_append_request_messages(message, out)
  for _, block in ipairs(message.blocks) do
    local encoded = self:_encode_request_block(block)
    if encoded then out[#out + 1] = encoded end
  end
end

function ChatCompletions:_append_response_message(message, out, returned_calls)
  local parts, calls, thinking = {}, {}, {}

  for _, block in ipairs(message.blocks) do
    if block.block_kind == 'text' and block.content ~= '' then
      parts[#parts + 1] = block.content
    elseif block.block_kind == 'tool-call' and (not returned_calls or returned_calls[block.tool_call_id]) then
      calls[#calls + 1] = self:_encode_tool_call(block)
    elseif self.replay_reasoning and block.block_kind == 'thinking' then
      thinking[#thinking + 1] = block.content
    end
  end

  if #parts == 0 and #calls == 0 and #thinking == 0 then return end

  out[#out + 1] = {
    role = 'assistant',
    content = table.concat(parts),
    tool_calls = #calls > 0 and calls or nil,
    reasoning_content = #thinking > 0 and table.concat(thinking) or nil,
  }
end

function ChatCompletions:_collect_returned_calls(history, index)
  local following = history[index + 1]
  local tool_round_interrupted = following and following.kind == 'request' and following.state == 'interrupted'
  if history[index].state ~= 'interrupted' and not tool_round_interrupted then return nil end

  local returned = {}
  for position = index + 1, #history do
    local message = history[position]
    if message.kind ~= 'request' then break end

    for _, block in ipairs(message.blocks) do
      if block.block_kind == 'tool-return' then returned[block.tool_call_id] = true end
    end
  end

  return returned
end

function ChatCompletions:convert_messages(history)
  local out = {}

  for index = #history, 1, -1 do
    local message = history[index]
    if message.kind == 'request' and type(message.instructions) == 'string' and message.instructions ~= '' then
      out[#out + 1] = { role = 'system', content = message.instructions }
      break
    end
  end

  for index, message in ipairs(history) do
    if message.kind == 'request' then
      self:_append_request_messages(message, out)
    elseif message.kind == 'response' then
      self:_append_response_message(message, out, self:_collect_returned_calls(history, index))
    end
  end

  return out
end

function ChatCompletions:build_body(history, options)
  local body = {
    model = options.model,
    messages = self:convert_messages(history),
    stream = options.stream ~= false,
  }

  if body.stream and self.include_usage then body.stream_options = { include_usage = true } end

  if options.tools and #options.tools > 0 then
    body.tools = object.map(function(tool)
      return { type = 'function', ['function'] = tool }
    end, options.tools)
  end

  for _, key in ipairs(ChatCompletions.SETTINGS) do
    if options.settings and options.settings[key] ~= nil then body[key] = options.settings[key] end
  end

  local extra_body = options.extra_body or (options.settings and options.settings.extra_body)
  if type(extra_body) == 'table' then
    for key, value in pairs(extra_body) do
      if body[key] == nil then body[key] = value end
    end
  end

  return body
end

function ChatCompletions:decode_event(payload)
  local ok, event = pcall(json.decode, payload)

  if not ok or type(event) ~= 'table' then return nil end

  return event
end

function ChatCompletions:parse_usage(raw)
  if type(raw) ~= 'table' then return nil end

  local prompt = type(raw.prompt_tokens_details) == 'table' and raw.prompt_tokens_details or {}
  local completion = type(raw.completion_tokens_details) == 'table' and raw.completion_tokens_details or {}

  return {
    input_tokens = raw.prompt_tokens or 0,
    output_tokens = raw.completion_tokens or 0,
    cache_read_tokens = prompt.cached_tokens or 0,
    output_reasoning_tokens = completion.reasoning_tokens or 0,
    input_audio_tokens = prompt.audio_tokens or 0,
    output_audio_tokens = completion.audio_tokens or 0,
  }
end

function ChatCompletions:finish(reason, calls)
  if reason == 'length' then return 'length' end

  if reason == 'content_filter' then return 'content_filter' end

  if reason == 'error' then return 'error' end

  if reason == 'tool_calls' or reason == 'function_call' or (calls and calls > 0) then return 'tool_call' end

  return 'stop'
end

function ChatCompletions:_normalize_tool_arguments(arguments)
  if type(arguments) == 'string' then return arguments end
  if type(arguments) == 'table' then return render.format_json(arguments) end

  return nil
end

function ChatCompletions:parse_delta(event)
  local choice = type(event.choices) == 'table' and event.choices[1] or nil
  local delta = type(choice) == 'table' and choice.delta or {}
  local tool_call_deltas = {}

  for _, call_delta in ipairs(type(delta.tool_calls) == 'table' and delta.tool_calls or {}) do
    local function_part = type(call_delta['function']) == 'table' and call_delta['function'] or {}

    tool_call_deltas[#tool_call_deltas + 1] = {
      index = call_delta.index or 0,
      tool_call_id = call_delta.id,
      tool_name = function_part.name,
      arguments_delta = self:_normalize_tool_arguments(function_part.arguments),
    }
  end

  return {
    text = type(delta.content) == 'string' and delta.content or nil,
    thinking = type(delta.reasoning_content) == 'string' and delta.reasoning_content
      or (type(delta.reasoning) == 'string' and delta.reasoning or nil),
    tool_call_deltas = tool_call_deltas,
    finish_reason = type(choice) == 'table' and choice.finish_reason or nil,
    usage = self:parse_usage(event.usage),
    model_id = type(event.model) == 'string' and event.model ~= '' and event.model or nil,
    error = event.error,
  }
end

return ChatCompletions
