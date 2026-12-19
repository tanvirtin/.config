local json = require('core.utils.json')
local render = require('agent.messages.render')

local FRAMING =
  'Your previous response failed the application\'s validation (this is automated feedback, not a message from the user):'

local SLOTS = {
  { 'return text' },
  { 'include your response in a tool call', 'call a tool' },
  { 'return an image' },
}

local feedback = {}

local DETAIL_KEYS = { 'type', 'loc', 'msg', 'input' }

function feedback._is_details(value)
  return type(value) == 'table'
    and value[1] ~= nil
    and type(value[1]) == 'table'
    and value[1].loc ~= nil
    and value[1].msg ~= nil
end

function feedback.format_json(value)
  if not feedback._is_details(value) then return render.format_json(value) end

  local items = {}

  for index, detail in ipairs(value) do
    local fields = {}

    for _, key in ipairs(DETAIL_KEYS) do
      if detail[key] ~= nil then fields[#fields + 1] = json.encode(key) .. ':' .. render.format_json(detail[key]) end
    end

    items[index] = '{' .. table.concat(fields, ',') .. '}'
  end

  return '[' .. table.concat(items, ',') .. ']'
end
local harness_texts = {}

function feedback.describe_missing_output(alternatives)
  return 'Please ' .. table.concat(alternatives, ' or ') .. '.'
end

function feedback._walk(slot, chosen)
  if slot > #SLOTS then
    harness_texts[feedback.describe_missing_output(chosen)] = true

    return
  end

  feedback._walk(slot + 1, chosen)

  for _, alternative in ipairs(SLOTS[slot]) do
    local extended = { unpack(chosen) }

    extended[#extended + 1] = alternative
    feedback._walk(slot + 1, extended)
  end
end

feedback._walk(1, {})

function feedback.format_text(block)
  local content = block.content

  if type(content) ~= 'string' then content = feedback.format_json(content) end

  if block.retry.cause == 'no_output' and harness_texts[content] then return content end

  local tag = block.retry.cause == 'validation_error' and 'agent:validation_errors' or 'agent:retry_feedback'

  return string.format('%s\n<%s>\n%s\n</%s>', FRAMING, tag, content, tag)
end

return feedback
