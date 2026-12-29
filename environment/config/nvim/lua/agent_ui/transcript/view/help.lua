local vex = require('ui.vex')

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

  for _, row in ipairs(help.rows(bindings)) do
    items[#items + 1] = {
      lhs = help._escape_cell(row.lhs),
      desc = help._escape_cell(row.desc),
    }
  end

  local mod, err = vex.get_module('agent_ui.transcript.help_table')
  if err then error(err) end

  return mod.render_markdown(items)
end

return help
