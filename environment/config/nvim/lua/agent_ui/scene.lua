local lazy = require('core.lazy')

local guides = lazy('ui.guides')
local fs = lazy('core.system.fs')
local panes = lazy('core.editor.panes')
local Window = lazy('core.editor.Window')

local scene = {}

local function place(window)
  local name = window:get_buffer():get_name()

  return string.format('%s:%d', name ~= '' and fs.display(name) or '[No Name]', window:get_cursor()[1])
end

function scene.notes(session, opts)
  opts = opts or {}

  local notes = {}
  local mine = panes.list(session.key)

  if opts.from then
    notes[#notes + 1] =
      string.format('This prompt was drafted for session %s and moved here; you cannot see that session.', opts.from)
  end

  local window = Window.find(opts.win)
  local tag = window and window:get_var(panes.VAR)

  if type(tag) == 'table' and tag.owner == session.key then
    notes[#notes + 1] = string.format('They are in the "%s" pane you opened.', tag.name)
  end

  if #mine > 0 then
    local shown = {}

    for _, pane in ipairs(mine) do
      shown[#shown + 1] = pane.name .. ' ' .. place(pane.window)
    end

    notes[#notes + 1] = 'Panes you opened: ' .. table.concat(shown, ', ') .. '.'
  end

  local painted = #guides.list(session.key)

  if painted > 0 then
    notes[#notes + 1] =
      string.format('This prompt clears the %d note%s from your last show.', painted, painted == 1 and '' or 's')
  end

  return notes
end

return scene
