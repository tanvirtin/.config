local pact_render = require('ui.pact.render')
local help_table = require('ui.pact.gen.help_table')

local help = {}

help.HEADER = { '| Key | Does |', '| --- | --- |' }

function help._format_keys(lhs)
  return type(lhs) == 'table' and table.concat(lhs, ' ') or lhs
end

function help._escape_cell(text)
  return (text:gsub('|', '\\|'))
end

function help.rows(bindings)
  local rows = {}

  for _, binding in ipairs(bindings) do
    local lhs, desc = help._format_keys(binding[1]), binding[3]

    if lhs and desc then rows[#rows + 1] = { lhs = lhs, desc = desc } end
  end

  table.sort(rows, function(a, b)
    return a.lhs < b.lhs
  end)

  return rows
end

function help.markdown(bindings)
  local items = {}

  for index, row in ipairs(help.rows(bindings)) do
    items[#items + 1] = {
      id = tostring(index),
      lhs = help._escape_cell(row.lhs),
      desc = help._escape_cell(row.desc),
    }
  end

  local projected, err = pact_render.build_view(help_table.HelpTable, {
    initial_ports = { help_port = { model = { id = 'help-table', rows = items } } },
  })
  if err then error(err) end

  return table.concat(projected.plan.lines, '\n')
end

return help
