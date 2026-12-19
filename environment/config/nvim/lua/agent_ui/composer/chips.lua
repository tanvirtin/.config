local text = require('core.text')
local surfaces = require('surfaces')

local chips = {}

function chips.render(items)
  local chunks = {}
  for _, item in ipairs(items or {}) do
    if not item.disabled then
      chunks[#chunks + 1] = { ' ' .. text.truncate(item.label:gsub('%c', ' '), 36) .. ' ', 'UiChip' }
    end
  end
  return chunks
end

function chips.open(items, refresh)
  local choices = {}
  for _, item in ipairs(items) do
    choices[#choices + 1] = {
      label = (item.disabled and 'Include ' or 'Remove ') .. item.label,
      description = item.disabled and '' or text.truncate(text.clip_bytes(item.text, 256):gsub('%c', ' '), 90),
      item = item,
    }
  end

  surfaces.pick({
    title = 'Prompt context',
    items = choices,
    on_select = function(choice)
      choice.item.disabled = not choice.item.disabled
      refresh()
    end,
  })
end

return chips
