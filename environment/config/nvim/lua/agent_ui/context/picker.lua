local fs = require('core.system.fs')

local picker = {}

function picker.get_item(window)
  local ft = window:get_buffer():get_option('filetype')
  local telescope = package.loaded['telescope.actions.state']
  if ft == 'TelescopePrompt' and telescope then return telescope.get_selected_entry() end

  local snacks = package.loaded.snacks
  if snacks and (ft == 'snacks_picker_list' or ft == 'snacks_picker_input') then
    for _, active in ipairs(snacks.picker.get()) do
      if active.list.win.win == window.win_id or active.input.win.win == window.win_id then return active:current() end
    end
  end

  local surfaces = package.loaded.surfaces
  if not surfaces then return end
  for _, surface in ipairs(surfaces.all()) do
    if surface.has_window and surface:has_window(window.win_id) then return surface:selected() end
  end
end

function picker.capture(window)
  local item = picker.get_item(window)
  if not item then return end

  local path = item.path or item.filename or item.file
  local label = path and fs.basename(path) or item.label or item.text or item.ordinal
  if type(label) ~= 'string' then return end

  local line = item.line or item.lnum or (item.pos and item.pos[1])
  return {
    {
      label = '@' .. label,
      text = 'Selected picker result: ' .. (path or label) .. (line and ':' .. line or ''),
    },
  }
end

return picker
