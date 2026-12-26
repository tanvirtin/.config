local ast = require('architecture.support.ast')

local imports = {}

function imports.collect_calls(root, text)
  local out = {}

  ast.walk_nodes(root, function(node, ancestors)
    if node:type() ~= 'function_call' then return end

    local name = ast.get_first(node, 'name')

    if not name then return end

    out[#out + 1] = {
      callee = ast.get_text(name, text),
      name = name,
      node = node,
      arguments = ast.get_first(node, 'arguments'),
      lazy = ast.is_inside(ancestors, 'function_definition') or ast.is_inside(ancestors, 'function_declaration'),
      line = ast.get_line(node),
    }
  end)

  return out
end

function imports.collect_string_arguments(call, text)
  local out = {}
  local arguments = call.arguments

  if not arguments then return out end

  for i = 0, arguments:named_child_count() - 1 do
    local child = arguments:named_child(i)

    if child:type() == 'string' then
      local content = ast.get_first(child, 'content')

      out[#out + 1] = {
        node = child,
        content = content and ast.get_text(content, text) or '',
        raw = ast.get_text(child, text),
      }
    end
  end

  return out
end

function imports.get_first_argument(call, text)
  local first_argument = call.arguments and call.arguments:named_child(0)

  return first_argument and ast.get_text(first_argument, text)
end

function imports.collect_requires(root, text)
  local out = {}

  for _, call in ipairs(imports.collect_calls(root, text)) do
    if call.callee == 'require' or call.callee == 'lazy' then
      local argument = imports.collect_string_arguments(call, text)[1]

      out[#out + 1] = {
        call = call.callee,
        name = argument and argument.content or nil,
        literal = argument ~= nil,
        lazy = call.lazy,
        line = call.line,
        node = call.node,
      }
    end
  end

  return out
end

function imports.collect_require_aliases(root, text)
  local out = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = ast.find_child(node, 'assignment_statement')

    if not assignment then return end

    local sides = ast.get_assignment_sides(assignment)
    local values = sides.expressions

    if not values then return end

    for i = 0, values:named_child_count() - 1 do
      local value = values:named_child(i)

      if value:type() == 'identifier' then
        local name = ast.get_text(value, text)

        if name == 'require' or name == 'lazy' then out[#out + 1] = { name = name, line = ast.get_line(node) } end
      end
    end
  end)

  return out
end

function imports.collect_require_declarations(root, text)
  local requires = imports.collect_requires(root, text)
  local lines = vim.split(text, '\n', { plain = true })
  local out = {}

  ast.walk_nodes(root, function(node, ancestors)
    if node:type() ~= 'variable_declaration' or #ancestors ~= 1 then return end

    local assignment = ast.find_child(node, 'assignment_statement')

    if not assignment then return end

    local sides = ast.get_assignment_sides(assignment)
    local values = sides.expressions
    local value = values and values:named_child(0)

    if not value then return end

    for _, entry in ipairs(requires) do
      if ast.has_node(value, entry.node) then
        local start_row = (node:range())

        out[#out + 1] = {
          line = start_row + 1,
          end_line = select(3, node:range()) + 1,
          length = #(lines[start_row + 1] or ''),
          name = entry.name,
        }

        return
      end
    end
  end)

  table.sort(out, function(a, b)
    return a.line < b.line
  end)

  local blocks, block = {}, nil

  for _, declaration in ipairs(out) do
    if block and declaration.line == block[#block].end_line + 1 then
      block[#block + 1] = declaration
    else
      block = { declaration }
      blocks[#blocks + 1] = block
    end
  end

  return blocks
end

return imports
