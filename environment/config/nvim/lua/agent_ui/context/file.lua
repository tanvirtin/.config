local fs = require('core.system.fs')
local diff = require('agent_ui.context.diff')
local diagnostics = require('core.editor.diagnostics')

local file = {}

function file.describe(buffer, line, col, range)
  local name = buffer:get_name()
  if
    not range
    and name == ''
    and not buffer:is_modified()
    and buffer:get_line_count() <= 1
    and buffer:get_lines(0, 1)[1] == ''
  then
    return 'The user has no file open.'
  end

  return string.format(
    'The user is in %s (bufnr %d%s), line %d, col %d.',
    name ~= '' and fs.display(name) or '[No Name]',
    buffer.bufnr,
    buffer:is_modified() and ', unsaved changes' or '',
    line,
    col + 1
  )
end

function file.capture(window)
  local buffer = window:get_buffer()
  local cursor = window:get_cursor()
  local row, ft = cursor[1], buffer:get_option('filetype')
  local name = buffer:get_name()
  local label = name ~= '' and fs.basename(name) or (ft ~= '' and ft or 'buffer ' .. buffer.bufnr)
  local location = file.describe(buffer, row, cursor[2])
  if ft ~= '' then location = location .. ' Filetype: ' .. ft .. '.' end
  local items = { { label = '@' .. label, text = location } }
  if buffer:get_option('buftype') ~= '' then return items end

  local problems = diagnostics.get(buffer.bufnr, { lnum = row - 1 })
  if #problems > 0 then
    local lines = { 'Diagnostics at line ' .. row .. ':', buffer:get_lines(row - 1, row)[1] }
    for _, problem in ipairs(problems) do
      lines[#lines + 1] = problem.message
    end
    items[#items + 1] = { label = '@diagnostics', text = table.concat(lines, '\n') }
  end

  local ok, hunk = pcall(diff.capture, window)
  if ok and hunk then items[#items + 1] = hunk end
  return items
end

return file
