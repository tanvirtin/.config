local fs = require('core.system.fs')

local file = { EMPTY = 'The user has no file open.' }

function file.describe(buffer, line, col, range)
  local name = buffer:get_name()
  if
    not range
    and name == ''
    and not buffer:is_modified()
    and buffer:get_line_count() <= 1
    and buffer:get_lines(0, 1)[1] == ''
  then
    return file.EMPTY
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
  return { { label = '@' .. label, text = location } }
end

return file
