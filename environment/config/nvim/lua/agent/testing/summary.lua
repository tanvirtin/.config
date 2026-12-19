local list = require('core.utils.list')
local object = require('core.utils.object')
local json = require('core.utils.json')

local summary = {}

summary.DEFAULTS = {
  timestamp = '2000-01-01T00:00:00Z',
  conversation_id = 'conv-1',
  run_id = 'run-1',
}

summary.LEADING_KEYS = {
  'tool_kind',
  'tool_name',
  'tool_call_id',
  'outcome',
  'index',
  'content',
  'args',
  'delta',
  'retry',
}

function summary.normalize(value)
  if value == nil then return json.null end

  return json.decode(json.encode(value), { luanil = { object = false, array = false } })
end

function summary.is_empty(value)
  return value == json.null or (type(value) == 'table' and next(value) == nil)
end

function summary.encode(value)
  if value == json.null or value == nil then return 'null' end

  if type(value) == 'number' then
    if value == math.floor(value) and math.abs(value) < 1e15 then return string.format('%d', value) end

    return string.format('%.14g', value)
  end

  if type(value) ~= 'table' then return json.encode(value) end

  if list.is_list(value) and next(value) ~= nil then
    local items = {}

    for index, item in ipairs(value) do
      items[index] = summary.encode(item)
    end

    return '[' .. table.concat(items, ',') .. ']'
  end

  local keys = {}

  for key, item in pairs(value) do
    if not summary.is_empty(item) then keys[#keys + 1] = key end
  end

  table.sort(keys)

  local items = {}

  for index, key in ipairs(keys) do
    items[index] = key .. '=' .. summary.encode(value[key])
  end

  return '{' .. table.concat(items, ',') .. '}'
end

function summary.collect_fields(record, skip)
  local leading, rest = {}, {}
  local seen = {}

  for _, key in ipairs(summary.LEADING_KEYS) do
    seen[key] = true
    if record[key] ~= nil then leading[#leading + 1] = key end
  end

  for key in pairs(record) do
    if not seen[key] and not skip[key] then rest[#rest + 1] = key end
  end

  table.sort(rest)
  list.extend(leading, rest)

  local fields = {}

  for _, key in ipairs(leading) do
    local value = record[key]
    local default = summary.DEFAULTS[key]

    if default ~= nil and record.block_kind == nil then
      if value ~= default then fields[#fields + 1] = key .. '=' .. summary.encode(value) end
    elseif value ~= default and not summary.is_empty(value) then
      fields[#fields + 1] = key .. '=' .. summary.encode(value)
    end
  end

  return fields
end

function summary.render_block(block)
  local fields = summary.collect_fields(block, { block_kind = true })

  table.insert(fields, 1, block.block_kind)

  return table.concat(fields, ' ')
end

function summary.render_usage(usage)
  local counts = {}

  for key, value in pairs(usage) do
    if type(value) == 'number' and value ~= 0 then counts[key] = value end
  end

  return counts
end

function summary.render_message(message)
  local record = object.deep_copy(message)

  if type(record.usage) == 'table' then record.usage = summary.render_usage(record.usage) end

  for key in pairs(summary.DEFAULTS) do
    if record[key] == nil then record[key] = json.null end
  end

  local fields = summary.collect_fields(record, { kind = true, state = true, blocks = true })

  table.insert(fields, 1, record.kind .. ' ' .. tostring(record.state))

  local lines = { table.concat(fields, ' ') }

  for _, block in ipairs(record.blocks) do
    lines[#lines + 1] = '  ' .. summary.render_block(block)
  end

  return lines
end

function summary.render_history(history)
  local lines = {}

  for _, message in ipairs(history) do
    list.extend(lines, summary.render_message(message))
  end

  return lines
end

function summary.render_event(event)
  local fields = summary.collect_fields(event, { event_kind = true, block = true, response = true })

  table.insert(fields, 1, event.event_kind)

  if type(event.block) == 'table' then fields[#fields + 1] = 'block=<' .. summary.render_block(event.block) .. '>' end

  if type(event.response) == 'table' then
    fields[#fields + 1] = 'response=<' .. table.concat(summary.render_message(event.response), ' |') .. '>'
  end

  return table.concat(fields, ' ')
end

function summary.is_same_delta(previous, event)
  if not previous or previous.event_kind ~= 'block_delta' or event.event_kind ~= 'block_delta' then return false end

  if previous.index ~= event.index then return false end

  for key, value in pairs(event.delta) do
    if not key:match('_delta$') and value ~= previous.delta[key] then return false end
  end

  return true
end

function summary.merge_delta(previous, event)
  for key, value in pairs(event.delta) do
    if key:match('_delta$') and type(value) == 'string' then
      local joined = previous.delta[key]
      previous.delta[key] = (type(joined) == 'string' and joined or '') .. value
    end
  end

  previous.chunks = (previous.chunks or 1) + 1
end

function summary.render_events(events)
  if events == json.null then return nil end

  local merged = {}

  for _, event in ipairs(events) do
    local previous = merged[#merged]

    if summary.is_same_delta(previous, event) then
      summary.merge_delta(previous, event)
    else
      merged[#merged + 1] = object.deep_copy(event)
    end
  end

  local lines = {}

  for index, event in ipairs(merged) do
    lines[index] = summary.render_event(event)
  end

  return lines
end

function summary.count_repeats(lines, start, period)
  local count = 1

  while true do
    local offset = start + count * period

    for step = 0, period - 1 do
      if lines[offset + step] ~= lines[start + step] then return count end
    end

    count = count + 1
  end
end

function summary.fold_repeats(lines)
  if not lines then return nil end

  local out = {}
  local index = 1

  while index <= #lines do
    local best_period, best_count = 1, 1

    for period = 1, math.floor((#lines - index + 1) / 3) do
      local count = summary.count_repeats(lines, index, period)

      if count >= 3 and period * count > best_period * best_count then
        best_period, best_count = period, count
      end
    end

    for step = 0, best_period - 1 do
      out[#out + 1] = lines[index + step]
    end

    if best_count > 1 then out[#out + 1] = string.format('(previous %d lines x%d)', best_period, best_count) end

    index = index + best_period * best_count
  end

  return out
end

function summary.render_error(failure)
  if failure == json.null then return nil end

  local text = failure.type

  if failure.message ~= json.null and failure.message ~= nil then text = text .. ': ' .. failure.message end

  return text
end

function summary.render_run_usage(usage, with_tokens)
  if usage == json.null then return nil end

  if not with_tokens then return { requests = usage.requests, tool_calls = usage.tool_calls } end

  return summary.render_usage(usage)
end

function summary.build_run(run, options)
  local normalized = {}

  for _, key in ipairs({ 'history', 'events', 'output', 'error', 'usage' }) do
    normalized[key] = summary.normalize(run[key])
  end

  local output = normalized.output

  return {
    history = summary.fold_repeats(summary.render_history(normalized.history)),
    events = summary.fold_repeats(summary.render_events(normalized.events)),
    output = output ~= json.null and summary.encode(output) or nil,
    error = summary.render_error(normalized.error),
    usage = summary.render_run_usage(normalized.usage, options and options.tokens),
  }
end

function summary.build_runs(runs, options)
  local out = {}

  for index, run in ipairs(runs) do
    out[index] = summary.build_run(run, options)
  end

  return out
end

return summary
