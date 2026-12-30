local ast = require('architecture.support.ast')

local functions = {}

function functions.collect_methods(root, text)
  local out = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'function_declaration' then return end

    local name = ast.get_first(node, 'name')

    if not name then return end

    local kind = name:type()

    if kind ~= 'dot_index_expression' and kind ~= 'method_index_expression' then return end

    local field = ast.get_first(name, kind == 'dot_index_expression' and 'field' or 'method')

    out[#out + 1] = {
      kind = kind,
      owner = ast.get_text(ast.get_first(name, 'table'), text),
      name = ast.get_text(field, text),
      line = ast.get_line(node),
    }
  end)

  return out
end

return functions
