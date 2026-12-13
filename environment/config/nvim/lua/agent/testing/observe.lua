local schema = require('agent.schema')
local messages = require('agent.messages')
local unions = require('agent.messages.unions')

local observe = {}

function observe._dump_pending(pending, calls_by_id)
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
    local bucket = item.requires == 'approval' and output.approvals or output.calls
    bucket[#bucket + 1] = call
    output.validated_args[id] = item.arguments
    output.metadata[id] = item.details
    if item.requires == 'user_answer' then output.kinds[id] = 'question' end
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

function observe.dump_event(event, calls_by_id)
  if event.event_kind == 'function_tool_call' then calls_by_id[event.block.tool_call_id] = event.block end

  for _, key in ipairs({ 'block', 'reason', 'response' }) do
    local value = event[key]
    if value then event[key] = getmetatable(value):dump(value) end
  end

  if event.event_kind == 'tool_resolutions_requested' then
    local requests = observe._dump_pending(event.pending, calls_by_id)
    requests.kind = nil
    if not next(requests.kinds) then requests.kinds = nil end
    return { event_kind = 'deferred_tool_requests', requests = requests }
  end

  if event.event_kind == 'output_candidate_started' then event.event_kind = 'final_result' end
  return event
end

function observe.run(result, events, paused_records, preceding_usage, initial_usage)
  local history = messages.dump(result.history)
  local output = observe.dump_output(result.output)

  if result.pending then
    local calls_by_id = {}
    local last = result.history[#result.history]
    if last.kind == 'request' then paused_records[#result.history] = last.run_id end

    for _, message in ipairs(result.history) do
      for _, block in ipairs(message.blocks) do
        if block.block_kind == 'tool-call' then calls_by_id[block.tool_call_id] = block end
      end
    end

    output = observe._dump_pending(result.pending, calls_by_id)
  end

  for index, record in ipairs(result.history) do
    if paused_records[index] and paused_records[index] == record.run_id then
      history[index].metadata = { __agent__ = { deferred_pause = true } }
    end
  end

  local usage = result.usage
  if usage and preceding_usage then
    usage = vim.deepcopy(usage)
    for field, old in pairs(preceding_usage) do
      if type(old) == 'number' and type(usage[field]) == 'number' then
        usage[field] = usage[field] - old + (initial_usage and initial_usage[field] or 0)
      end
    end
  end

  local failure = result.error
  if failure and failure.type == 'AllModelsFailed' then failure = { type = failure.type, message = failure.message } end

  return { history = history, usage = usage, error = failure, output = output, events = events }
end

return observe
