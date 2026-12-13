local schema = require('agent.schema')
local messages = require('agent.messages')
local unions = require('agent.messages.unions')

local observe = {}

local function dump_calls(calls)
  local out = {}

  for index, call in ipairs(calls) do
    out[index] = schema.dump(unions.response, call)
  end

  return out
end

function observe.dump_output(output)
  if output == nil then return nil end

  if output.kind == 'object' then
    local class = getmetatable(output.value)

    return { kind = 'object', name = output.name, value = class:dump(output.value) }
  end

  if output.kind == 'deferred' then
    return {
      kind = 'deferred',
      calls = dump_calls(output.calls),
      approvals = dump_calls(output.approvals),
      metadata = output.metadata,
      validated_args = output.validated_args,
      kinds = output.kinds,
    }
  end

  return output
end

function observe.dump_event(event)
  for _, key in ipairs({ 'block', 'reason', 'response' }) do
    local value = event[key]
    if value then event[key] = getmetatable(value):dump(value) end
  end
  if event.requests then
    event.requests = observe.dump_output(event.requests)
    event.requests.kind = nil
    if not next(event.requests.kinds) then event.requests.kinds = nil end
  end
  return event
end

function observe.run(result, events)
  local out = {
    messages = messages.dump(result.messages),
    usage = result.usage,
    error = result.error,
    output = observe.dump_output(result.output),
  }

  out.events = events

  return out
end

return observe
