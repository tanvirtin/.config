local text = require('core.text')
local Object = require('core.Object')

local Selection = Object:extend()

Selection.MAX_BYTES = 4096
Selection.MAX_TOTAL_BYTES = 12 * 1024

function Selection:constructor(items, limit)
  local entries, seen = {}, {}
  local remaining = limit or Selection.MAX_TOTAL_BYTES
  for _, item in ipairs(items or {}) do
    if not seen[item.text] and item.text:find('%S') then
      seen[item.text] = true
      local value = text.clip_bytes(item.text, Selection.MAX_BYTES)
      local enabled = not item.disabled and #value <= remaining
      if enabled then remaining = remaining - #value end
      entries[#entries + 1] = {
        label = item.label:gsub('%c', ' '),
        text = value,
        enabled = enabled,
        limited = not enabled and not item.disabled,
      }
    end
  end
  return { _entries = entries, _remaining = remaining }
end

function Selection:count()
  return #self._entries
end

function Selection:get(index)
  local entry = self._entries[index]
  return entry.label, entry.enabled and entry.text or nil, entry.limited
end

function Selection:toggle(index)
  local entry = self._entries[index]
  if not entry.enabled and #entry.text > self._remaining then
    return false,
      'Remove another context item first. This one needs ' .. (#entry.text - self._remaining) .. ' more bytes.'
  end
  self._remaining = self._remaining + (entry.enabled and #entry.text or -#entry.text)
  entry.enabled = not entry.enabled
  entry.limited = false
  return true
end

function Selection:snapshot()
  local parts = {}
  for _, entry in ipairs(self._entries) do
    if entry.enabled then parts[#parts + 1] = entry.text end
  end
  return parts
end

return Selection
