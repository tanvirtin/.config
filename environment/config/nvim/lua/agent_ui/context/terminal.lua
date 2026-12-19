local fs = require('core.system.fs')

local terminal = {}

function terminal.capture(window)
  local buffer = window:get_buffer()
  if buffer:get_option('buftype') ~= 'terminal' then return end

  local cwd = buffer:get_name():match('^term://(.-)//%d+:') or fs.local_cwd()
  local items = { { label = '@terminal', text = 'Terminal launch directory: ' .. cwd } }
  local last = buffer:get_line_count()
  local output = table.concat(buffer:get_lines(math.max(0, last - 40), last), '\n'):gsub('%s+$', '')

  if output ~= '' then
    items[2] = { label = '@output', text = 'Recent terminal output:\n' .. output, disabled = true }
  end

  return items
end

return terminal
