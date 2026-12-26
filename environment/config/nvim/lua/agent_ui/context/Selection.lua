local text = require('core.text')
local Object = require('core.Object')

local Selection = Object:extend()

Selection.STATE = { included = 'included', excluded = 'excluded', over_budget = 'over_budget' }
Selection.MAX_BYTES = 4096
Selection.MAX_TOTAL_BYTES = 12 * 1024

function Selection:constructor(items, limit)
  local entries, seen = {}, {}
  local remaining = limit or Selection.MAX_TOTAL_BYTES
  for _, item in ipairs(items or {}) do
    if not seen[item.text] and item.text:find('%S') then
      seen[item.text] = true
      local value = text.clip_bytes(item.text, Selection.MAX_BYTES)
      local state

      if item.disabled then
        state = Selection.STATE.excluded
      elseif #value <= remaining then
        state = Selection.STATE.included
        remaining = remaining - #value
      else
        state = Selection.STATE.over_budget
      end

      entries[#entries + 1] = {
        label = item.label:gsub('%c', ' '),
        text = value,
        state = state,
      }
    end
  end
  return { _entries = entries, _remaining = remaining }
end

function Selection:count()
  return #self._entries
end

function Selection:get_state(index)
  local entry = self._entries[index]

  return entry and entry.state or nil
end

function Selection:get(index)
  local entry = self._entries[index]
  local included = entry.state == Selection.STATE.included

  return {
    label = entry.label,
    text = included and entry.text or nil,
    over_budget = entry.state == Selection.STATE.over_budget,
  }
end

function Selection:toggle(index)
  local entry = self._entries[index]
  local included = entry.state == Selection.STATE.included

  if not included and #entry.text > self._remaining then
    return false,
      'Remove another context item first. This one needs ' .. (#entry.text - self._remaining) .. ' more bytes.'
  end

  self._remaining = self._remaining + (included and #entry.text or -#entry.text)
  entry.state = included and Selection.STATE.excluded or Selection.STATE.included

  return true
end

function Selection:snapshot()
  local parts = {}
  for _, entry in ipairs(self._entries) do
    if entry.state == Selection.STATE.included then parts[#parts + 1] = entry.text end
  end
  return parts
end

return Selection
