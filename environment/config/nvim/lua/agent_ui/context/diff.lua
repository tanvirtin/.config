local vgit = require('agent_ui.vgit')

local diff = {}

function diff.capture(window)
  local buffer = window:get_buffer()
  local row = window:get_cursor()[1]

  for _, hunk in ipairs(vgit.get_hunks(buffer.bufnr)) do
    if row >= math.max(1, hunk.top) and row <= math.max(1, hunk.bot) then
      return { { label = '@hunk', text = 'Git hunk at line ' .. row .. ':\n' .. table.concat(hunk.diff, '\n') } }
    end
  end

  if buffer:get_option('filetype') ~= 'diff' then return end

  local first = math.max(1, row - 80)
  local lines = buffer:get_lines(first - 1, math.min(buffer:get_line_count(), row + 80))
  local start = row - first + 1
  while start > 0 and not lines[start]:match('^@@') do
    if lines[start]:match('^diff ') then return end
    start = start - 1
  end
  if start == 0 then return end

  local last = start
  while lines[last + 1] and not lines[last + 1]:match('^@@') and not lines[last + 1]:match('^diff ') do
    last = last + 1
  end

  return { { label = '@hunk', text = 'Diff hunk:\n' .. table.concat(lines, '\n', start, last) } }
end

return diff
