local quickfix = require('core.editor.quickfix')

local provider = {}

function provider.capture(window)
  if window:get_buffer():get_option('buftype') ~= 'quickfix' then return end

  local row = window:get_cursor()[1]
  local entry = quickfix.get_entry(window.win_id, row)
  if not entry then return end

  return {
    {
      label = '@quickfix:' .. row,
      text = string.format('Quickfix entry %s:%d:%d %s', entry.path, entry.line, entry.col, entry.text),
    },
  }
end

return provider
