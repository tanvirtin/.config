local transcript = {}

function transcript.capture(window, view)
  local row = window:get_cursor()[1]
  local block = view.document and view.document:block_at(row - 1)
  if not block or not block.lines then return end

  local first = math.max(1, row - block.start - 15)
  local excerpt = table.concat(block.lines, '\n', first, math.min(first + 30, #block.lines))
  if excerpt == '' then return end

  return { label = '@message', text = 'Transcript excerpt at line ' .. row .. ':\n' .. excerpt }
end

return transcript
