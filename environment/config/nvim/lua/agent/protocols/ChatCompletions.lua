local Object = require('core.Object')
local render = require('agent.messages.render')
local tokens = require('agent.tokens')

local function format_text(value)
  if value == nil or value == vim.NIL then return '' end

  if type(value) == 'string' then return value end

  return render.format_json(value)
end

local function extract_image(block)
  local content = block.content

  if type(content) ~= 'table' then return nil end

  if content.kind == 'binary' and content.data ~= nil and content.media_type ~= nil then
    return {
      type = 'image_url',
      image_url = { url = 'data:' .. content.media_type .. ';base64,' .. vim.base64.encode(content.data) },
    }
  end

  if content.url ~= nil and (content.kind == 'image-url' or (content.media_type or ''):match('^image/')) then
    return { type = 'image_url', image_url = { url = content.url } }
  end
end

local function call(block)
  local args = block.args

  if type(args) ~= 'string' then args = render.format_json(args or {}) end

  return {
    id = block.tool_call_id,
    type = 'function',
    ['function'] = { name = block.tool_name, arguments = args },
  }
end

local REQUESTS = {
  ['system-prompt'] = function(block)
    return { role = 'system', content = format_text(block.content) }
  end,
  prompt = function(block)
    return { role = 'user', content = format_text(block.content) }
  end,
  text = function(block)
    return { role = 'user', content = format_text(block.content) }
  end,
  ['retry-feedback'] = function(block)
    return { role = 'user', content = format_text(block.content) }
  end,
  compaction = function(block)
    return { role = 'user', content = format_text(block.content) }
  end,
  speech = function(block)
    return { role = block.speaker == 'assistant' and 'assistant' or 'user', content = format_text(block.content) }
  end,
  ['tool-return'] = function(block)
    return { role = 'tool', tool_call_id = block.tool_call_id, content = tokens.format_value(block.content) }
  end,
}

local function request(message, out)
  for _, block in ipairs(message.blocks) do
    local convert = REQUESTS[block.block_kind]

    if convert then
      out[#out + 1] = convert(block)
    elseif block.block_kind == 'file' then
      local part = extract_image(block)

      if part then out[#out + 1] = { role = 'user', content = { part } } end
    end
  end
end

local function convert_response(message, out, replay_reasoning, returned_calls)
  local parts, calls, thinking = {}, {}, {}

  for _, block in ipairs(message.blocks) do
    if block.block_kind == 'text' and block.content ~= '' then
      parts[#parts + 1] = block.content
    elseif block.block_kind == 'tool-call' and (not returned_calls or returned_calls[block.tool_call_id]) then
      calls[#calls + 1] = call(block)
    elseif replay_reasoning and block.block_kind == 'thinking' then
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

---@class agent.protocols.ChatCompletions : core.Object
---@field include_usage boolean
---@field replay_reasoning boolean
local ChatCompletions = Object:extend()

ChatCompletions.SETTINGS = {
  'temperature',
  'top_p',
  'max_tokens',
  'max_completion_tokens',
  'reasoning_effort',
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

  for index, message in ipairs(history) do
    if message.kind == 'request' then
      request(message, out)
    elseif message.kind == 'response' then
      convert_response(message, out, self.replay_reasoning, self:_collect_returned_calls(history, index))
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
    body.tools = vim.tbl_map(function(tool)
      return { type = 'function', ['function'] = tool }
    end, options.tools)
  end

  for _, key in ipairs(ChatCompletions.SETTINGS) do
    if options.settings and options.settings[key] ~= nil then body[key] = options.settings[key] end
  end

  return body
end

function ChatCompletions:decode_event(payload)
  local ok, event = pcall(vim.json.decode, payload)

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

function ChatCompletions:parse_delta(event)
  local choice = type(event.choices) == 'table' and event.choices[1] or nil
  local delta = type(choice) == 'table' and choice.delta or {}
  local calls = {}

  for _, call_delta in ipairs(type(delta.tool_calls) == 'table' and delta.tool_calls or {}) do
    local function_part = type(call_delta['function']) == 'table' and call_delta['function'] or {}

    calls[#calls + 1] = {
      index = call_delta.index or 0,
      id = call_delta.id,
      name = function_part.name,
      arguments = function_part.arguments,
    }
  end

  return {
    text = type(delta.content) == 'string' and delta.content or nil,
    thinking = type(delta.reasoning_content) == 'string' and delta.reasoning_content
      or (type(delta.reasoning) == 'string' and delta.reasoning or nil),
    calls = calls,
    finish_reason = type(choice) == 'table' and choice.finish_reason or nil,
    usage = self:parse_usage(event.usage),
    model_id = type(event.model) == 'string' and event.model ~= '' and event.model or nil,
    error = event.error,
  }
end

return ChatCompletions
