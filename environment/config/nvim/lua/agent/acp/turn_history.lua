local json = require('core.utils.json')
local str = require('core.utils.str')
local object = require('core.utils.object')
local ModelRequest = require('agent.messages.ModelRequest')
local RetryFeedbackBlock = require('agent.messages.RetryFeedbackBlock')
local FeedbackRetryInfo = require('agent.messages.retry').FeedbackRetryInfo

local turn_history = {}

function turn_history.extract_provider_body(detail, response_body)
  local body = type(response_body) == 'string' and response_body ~= '' and response_body
    or (type(detail) == 'string' and detail:match(', body: (.+)$'))
  if not body or body == '' or body == 'None' then return nil end

  local ok, decoded = pcall(json.decode, body)
  if ok and type(decoded) == 'table' then
    local inner = type(decoded.error) == 'table' and decoded.error.message
      or type(decoded.error) == 'string' and decoded.error
      or decoded.message
    if type(inner) == 'string' and inner ~= '' then body = inner end
  end

  local compact = str.clean_utf8(body):gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  if compact == '' then return nil end
  if #compact > 200 then
    local last = 197
    while last > 0 and compact:byte(last + 1) >= 128 and compact:byte(last + 1) < 192 do
      last = last - 1
    end
    compact = compact:sub(1, last) .. '...'
  end

  return compact
end

function turn_history.is_client_request_error(err)
  return type(err) == 'table'
    and err.kind == 'ProviderRequestFailed'
    and type(err.status) == 'number'
    and err.status >= 400
    and err.status < 500
end

function turn_history.format_error(err)
  local kind = err.kind
  if kind == 'ProviderRequestFailed' or kind == 'ProviderConnectionFailed' then
    local head = kind .. ': ' .. err.message
    local detail = turn_history.extract_provider_body(err.detail, err.response_body)
    return detail and (head .. ' — ' .. detail) or head
  end

  if type(err.message) == 'string' and err.message ~= '' and err.message ~= kind then
    return kind .. ': ' .. err.message
  end

  return kind
end

function turn_history.has_actionable_block(message)
  for _, block in ipairs(message and message.blocks or {}) do
    if block.block_kind ~= 'thinking' and not (block.block_kind == 'text' and block.content == '') then return true end
  end

  return false
end

function turn_history.prepare_truncation_recovery(history, kind)
  local recovered = {}
  for index, message in ipairs(history or {}) do
    recovered[index] = message
  end

  local tail = recovered[#recovered]
  if
    tail
    and tail.kind == 'response'
    and tail.finish_reason == 'length'
    and (kind == 'ToolCallTruncated' or not turn_history.has_actionable_block(tail))
  then
    recovered[#recovered] = nil
  end

  local feedback = RetryFeedbackBlock({
    content = kind == 'ToolCallTruncated'
        and 'The tool arguments were cut off. Split the work into smaller calls with complete JSON arguments.'
      or 'Your previous response hit the output token limit while reasoning. Respond concisely now with the required tool call or final answer.',
    retry = FeedbackRetryInfo({ cause = 'no_output' }),
  })
  local last = recovered[#recovered]
  if last and last.kind == 'request' then
    local blocks = {}
    for index, block in ipairs(last.blocks or {}) do
      blocks[index] = block
    end
    blocks[#blocks + 1] = feedback
    recovered[#recovered] = ModelRequest({
      blocks = blocks,
      run_id = last.run_id,
      conversation_id = last.conversation_id,
      metadata = last.metadata,
    })
  else
    recovered[#recovered + 1] = ModelRequest({ blocks = { feedback } })
  end

  return recovered
end

function turn_history.finalize_interrupted(history, partial, persisted_history_length)
  if partial then
    local already_appended = history[#history] == partial
    if #partial.blocks > 0 and not already_appended then
      history[#history + 1] = partial
    elseif #partial.blocks == 0 and already_appended then
      history[#history] = nil
    end
  end

  if #history > persisted_history_length then
    local last = object.deep_copy(history[#history])
    last.state = 'interrupted'
    history[#history] = last
  end
end

function turn_history.has_tool_return(message)
  for _, block in ipairs(type(message) == 'table' and message.blocks or {}) do
    if block.block_kind == 'tool-return' then return true end
  end

  return false
end

function turn_history.trim_failed_request(history, persisted_history_length)
  while #history > persisted_history_length do
    local last = history[#history]
    if last.kind == 'response' and #(last.blocks or {}) == 0 then
      history[#history] = nil
    elseif last.kind == 'request' and not turn_history.has_tool_return(last) then
      history[#history] = nil
      break
    else
      break
    end
  end
end

return turn_history
