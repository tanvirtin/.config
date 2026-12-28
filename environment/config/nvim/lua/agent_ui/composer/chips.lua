local text = require('core.text')
local surfaces = require('surfaces')
local pact_render = require('ui.pact.render')
local composer_bar = require('ui.pact.gen.composer_bar')

local chips = {}

function chips.render(selection)
  local items = {}
  for i = 1, selection:count() do
    local entry = selection:get(i)
    local label, value = entry.label, entry.text
    if value then
      items[#items + 1] = {
        id = tostring(i),
        text = ' ' .. text.truncate(label, 36) .. ' ',
        has_hl = true,
        hl = 'UiChip',
      }
    end
  end

  if #items == 0 then return {} end

  local projected, err = pact_render.build_view(composer_bar.ChipBar, {
    initial_ports = { bar = { model = { id = 'composer-chips', chips = items } } },
  })
  if err then error(err) end

  return pact_render.build_chunks(projected.plan)[1]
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
