local object = require('core.utils.object')
local schema = require('agent.schema')
local messages = require('agent.messages')
local unions = require('agent.messages.unions')

local observe = {}

observe.REFERENCE_EVENT_KINDS = {
  block_started = 'block_start',
  block_updated = 'block_delta',
  block_ended = 'block_end',
  function_tool_called = 'function_tool_call',
  function_tool_returned = 'function_tool_result',
  output_tool_called = 'output_tool_call',
  output_tool_returned = 'output_tool_result',
  output_candidate_started = 'final_result',
}

observe.REFERENCE_ERROR_KINDS = {
  InputRejected = 'UserError',
  ModelMisbehaved = 'ModelMisbehavior',
  ProviderConnectionFailed = 'ProviderConnection',
  ProviderRequestFailed = 'ProviderHttpError',
  ProviderRateLimited = 'ProviderRateLimit',
  ProviderResponseMalformed = 'ProviderResponseError',
  RetryRequested = 'ModelRetry',
}

function observe._convert_error_kind(kind)
  return observe.REFERENCE_ERROR_KINDS[kind] or kind
end

function observe._dump_failure(failure)
  if not failure then return nil end

  local kind = observe._convert_error_kind(failure.kind)

  if failure.kind == 'AllModelsFailed' then return { type = kind, message = failure.message } end

  local out = { type = kind }

  for key, value in pairs(failure) do
    if key ~= 'kind' and key ~= 'detail' and key ~= 'status' then out[key] = value end
  end

  return out
end

function observe._convert_attempt_errors(history)
  for _, message in ipairs(history) do
    for _, attempt in ipairs(message.failed_attempts or {}) do
      if type(attempt.error) == 'string' then
        local kind, rest = attempt.error:match('^(%w+): (.*)$')
        if kind then attempt.error = observe._convert_error_kind(kind) .. ': ' .. rest end
      end
    end
  end

  return history
end

function observe._dump_pending(pending, calls_by_id, deferral_metadata)
  local output = {
    kind = 'deferred',
    calls = {},
    approvals = {},
    metadata = {},
    validated_args = {},
    kinds = {},
  }

  for _, item in ipairs(pending) do
    local id = item.tool_call_id
    local call = schema.dump(unions.response, assert(calls_by_id[id], id))
    local kind = item.requirement.kind
    local bucket = kind == 'approval' and output.approvals or output.calls
    bucket[#bucket + 1] = call
    output.validated_args[id] = item.arguments
    output.metadata[id] = deferral_metadata and deferral_metadata[id]
    if kind == 'user_answer' then output.kinds[id] = 'question' end
  end

  return output
end

function observe.dump_output(output)
  if output and output.kind == 'object' then
    local class = getmetatable(output.value)
    return { kind = 'object', name = output.name, value = class:dump(output.value) }
  end

  return output
end

function observe.dump_event(event, calls_by_id, deferral_metadata)
  if event.event_kind == 'function_tool_called' then calls_by_id[event.block.tool_call_id] = event.block end

  for _, key in ipairs({ 'block', 'reason', 'response' }) do
    local value = event[key]
    if value then event[key] = getmetatable(value):dump(value) end
  end

  if event.event_kind == 'tool_resolutions_requested' then
    local requests = observe._dump_pending(event.pending_tool_calls, calls_by_id, deferral_metadata)
    requests.kind = nil
    if not next(requests.kinds) then requests.kinds = nil end
    return { event_kind = 'deferred_tool_requests', requests = requests }
  end

  local delta = event.delta
  if delta and delta.block_delta_kind == 'tool-call' then
    delta.block_delta_kind = 'tool_call'
    delta.args_delta = delta.arguments_delta
    delta.arguments_delta = nil
  end

  event.event_kind = observe.REFERENCE_EVENT_KINDS[event.event_kind] or event.event_kind
  return event
end

function observe.run(result, events, paused_records, preceding_usage, initial_usage, deferral_metadata)
  local history = observe._convert_attempt_errors(messages.dump(result.history))
  local output = observe.dump_output(result.output)

  if result.pending_tool_calls then
    local calls_by_id = {}
    local last = result.history[#result.history]
    if last.kind == 'request' then paused_records[#result.history] = last.run_id end

    for _, message in ipairs(result.history) do
      for _, block in ipairs(message.blocks) do
        if block.block_kind == 'tool-call' then calls_by_id[block.tool_call_id] = block end
      end
    end

    output = observe._dump_pending(result.pending_tool_calls, calls_by_id, deferral_metadata)
  end

  for index, record in ipairs(result.history) do
    if paused_records[index] and paused_records[index] == record.run_id then
      history[index].metadata = { __agent__ = { deferred_pause = true } }
    end
  end

  local usage = result.usage
  if result.status == 'failed' and result.error.kind ~= 'RunTimedOut' then usage = nil end
  if usage and preceding_usage then
    usage = object.deep_copy(usage)
    for field, old in pairs(preceding_usage) do
      if type(old) == 'number' and type(usage[field]) == 'number' then
        usage[field] = usage[field] - old + (initial_usage and initial_usage[field] or 0)
      end
    end
  end

  return {
    history = history,
    usage = usage,
    error = observe._dump_failure(result.error),
    output = output,
    events = events,
  }
end

return observe
