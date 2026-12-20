local diagnostics = require('core.editor.diagnostics')

local provider = {}

function provider.capture(window)
  local buffer = window:get_buffer()
  local row = window:get_cursor()[1]
  local problems = diagnostics.get(buffer.bufnr, { lnum = row - 1 })
  if #problems == 0 then return end

  local lines = { 'Diagnostics at line ' .. row .. ':', buffer:get_lines(row - 1, row)[1] }
  for _, problem in ipairs(problems) do
    lines[#lines + 1] = problem.message
  end

  return { { label = '@diagnostics', text = table.concat(lines, '\n') } }
end

return provider
