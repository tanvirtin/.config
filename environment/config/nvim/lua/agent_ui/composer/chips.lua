local text = require('core.text')
local surfaces = require('surfaces')

local chips = {}

function chips.render(selection)
  local chunks = {}
  for i = 1, selection:count() do
    local entry = selection:get(i)
    local label, value = entry.label, entry.text
    if value then chunks[#chunks + 1] = { ' ' .. text.truncate(label, 36) .. ' ', 'UiChip' } end
  end
  return chunks
end

function chips.open(selection, on_toggle)
  local choices = {}
  for i = 1, selection:count() do
    local entry = selection:get(i)
    local label, value, limited = entry.label, entry.text, entry.over_budget
    choices[i] = {
      label = (value and 'Remove ' or 'Include ') .. label,
      description = limited and 'Skipped by context budget'
        or (value and text.truncate(text.clip_bytes(value, 256):gsub('%c', ' '), 90) or ''),
      index = i,
    }
  end

  surfaces.pick({
    title = 'Prompt context',
    items = choices,
    on_select = function(choice)
      on_toggle(choice.index)
    end,
  })
end

return chips
