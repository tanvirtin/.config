local ast = require('architecture.support.ast')
local imports = require('architecture.support.imports')

local functions = {}

function functions._format_function_key(name)
  return (name:gsub(':', '.'))
end

function functions._collect_module_local_function_names(root)
  local out = {}

  for _, declaration in ipairs(root:field('local_declaration')) do
    if declaration:type() == 'function_declaration' then
      out[#out + 1] = ast.get_first(declaration, 'name')
    else
      local assignment = ast.find_child(declaration, 'assignment_statement')

      if assignment then
        local sides = ast.get_assignment_sides(assignment)
        local variables, values = sides.variables, sides.expressions

        for i = 0, values:named_child_count() - 1 do
          local value, name = values:named_child(i), variables:named_child(i)

          if name and value:type() == 'function_definition' then out[#out + 1] = name end
        end
      end
    end
  end

  return out
end

function functions._find_enclosing_function_name(node)
  if node:type() == 'function_declaration' then return ast.get_first(node, 'name') end
  if node:type() ~= 'function_definition' then return nil end

  local values = node:parent()
  local assignment = values and values:parent()
  if not assignment or assignment:type() ~= 'assignment_statement' then return nil end

  local variables = ast.find_child(assignment, 'variable_list')
  if not variables then return nil end

  for i = 0, values:named_child_count() - 1 do
    if values:named_child(i) == node then return variables:named_child(i) end
  end
end

function functions._store_definition(definitions, name, text)
  local key = functions._format_function_key(ast.get_text(name, text))
  local row, column = name:range()
  local previous = definitions[key]

  if not previous or row < previous.row or (row == previous.row and column < previous.column) then
    definitions[key] = { row = row, column = column }
  end
end

function functions._collect_module_definitions(root, text)
  local definitions = {}

  for _, name in ipairs(functions._collect_module_local_function_names(root)) do
    functions._store_definition(definitions, name, text)
  end

  for node in root:iter_children() do
    if node:type() == 'function_declaration' then
      local name = ast.get_first(node, 'name')
      if name then functions._store_definition(definitions, name, text) end
    elseif node:type() == 'assignment_statement' then
      local sides = ast.get_assignment_sides(node)
      local variables, values = sides.variables, sides.expressions
      if variables and values then
        for i = 0, values:named_child_count() - 1 do
          local name, value = variables:named_child(i), values:named_child(i)
          if name and value:type() == 'function_definition' then
            functions._store_definition(definitions, name, text)
          end
        end
      end
    end
  end

  return definitions
end

function functions._find_function_scope(ancestors, text)
  local caller

  for i = #ancestors, 1, -1 do
    local ancestor = ancestors[i]
    local name = functions._find_enclosing_function_name(ancestor)

    if name then
      caller = caller or functions._format_function_key(ast.get_text(name, text))
      local parameters = ast.get_first(ancestor, 'parameters')
      local explicit_self = parameters and ast.get_text(parameters:named_child(0), text) == 'self'

      if name:type() == 'method_index_expression' or (name:type() == 'dot_index_expression' and explicit_self) then
        return { caller = caller, name = ast.get_text(ast.get_first(name, 'table'), text) }
      end
    end
  end

  return { caller = caller or '<module>' }
end

function functions.collect_class_calls(root, text)
  local out = {}

  for _, call in ipairs(imports.collect_calls(root, text)) do
    if call.callee == 'dataclass.define' then
      out[#out + 1] = call
    elseif call.name:type() == 'method_index_expression' then
      local method = ast.get_first(call.name, 'method')

      if method and ast.get_text(method, text) == 'extend' then out[#out + 1] = call end
    end
  end

  return out
end

function functions.has_class_definition(root, text)
  if functions.collect_class_calls(root, text)[1] ~= nil then return true end

  for node in root:iter_children() do
    if node:type() == 'assignment_statement' then
      local sides = ast.get_assignment_sides(node)
      local variables, values = sides.variables, sides.expressions
      local left = variables and variables:named_child(0)
      local right = values and values:named_child(0)

      if left and right and left:type() == 'dot_index_expression' and right:type() == 'identifier' then
        local owner = ast.get_first(left, 'table')
        local field = ast.get_first(left, 'field')

        if
          owner
          and field
          and ast.get_text(field, text) == '__index'
          and ast.get_text(owner, text) == ast.get_text(right, text)
        then
          return true
        end
      end
    end
  end

  return false
end

function functions.collect_extended_classes(root, text)
  local out = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = ast.find_child(node, 'assignment_statement')

    if not assignment then return end

    local sides = ast.get_assignment_sides(assignment)
    local variables, values = sides.variables, sides.expressions
    local value = values and values:named_child(0)

    if not value or value:type() ~= 'function_call' then return end

    local callee = ast.get_first(value, 'name')

    if not callee or callee:type() ~= 'method_index_expression' then return end

    local method = ast.get_first(callee, 'method')

    if not method or ast.get_text(method, text) ~= 'extend' then return end

    local identifier = variables and variables:named_child(0)

    if not identifier then return end

    out[#out + 1] = { name = ast.get_text(identifier, text), line = ast.get_line(node) }
  end)

  return out
end

function functions.is_class_return(root, text)
  local definitions = {}

  for _, call in ipairs(functions.collect_class_calls(root, text)) do
    definitions[call.node] = true
  end

  local classes = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = ast.find_child(node, 'assignment_statement')

    if not assignment then return end

    local sides = ast.get_assignment_sides(assignment)
    local variables, values = sides.variables, sides.expressions
    local value = values and values:named_child(0)

    if not variables or not value or not definitions[value] then return end

    for i = 0, variables:named_child_count() - 1 do
      local identifier = variables:named_child(i)

      if identifier and identifier:type() == 'identifier' then classes[ast.get_text(identifier, text)] = true end
    end
  end)

  local returned = false

  ast.walk_nodes(root, function(node, ancestors)
    if returned or node:type() ~= 'return_statement' or #ancestors ~= 1 then return end

    local values = ast.find_child(node, 'expression_list')

    if not values then return end

    for i = 0, values:named_child_count() - 1 do
      local value = values:named_child(i)

      if value:type() == 'identifier' and classes[ast.get_text(value, text)] then returned = true end
    end
  end)

  return returned
end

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

function functions.collect_local_functions(root, text)
  local out = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'function_declaration' then return end

    local name = ast.get_first(node, 'name')

    if name and name:type() == 'identifier' then out[ast.get_text(name, text)] = ast.get_line(node) end
  end)

  return out
end

function functions.collect_module_local_functions(root, text)
  local out = {}

  for _, name in ipairs(functions._collect_module_local_function_names(root)) do
    out[#out + 1] = { name = ast.get_text(name, text), line = ast.get_line(name) }
  end

  return out
end

function functions.find_unowned_module_functions(root, text)
  local out, local_names = {}, {}

  for _, name in ipairs(functions._collect_module_local_function_names(root)) do
    local_names[name:id()] = true
    out[#out + 1] = { name = ast.get_text(name, text), line = ast.get_line(name) }
  end

  for node in root:iter_children() do
    if node:type() == 'function_declaration' then
      local name = ast.get_first(node, 'name')
      if name and name:type() == 'identifier' and not local_names[name:id()] then
        out[#out + 1] = { name = ast.get_text(name, text), line = ast.get_line(name) }
      end
    elseif node:type() == 'assignment_statement' then
      local sides = ast.get_assignment_sides(node)
      local variables, values = sides.variables, sides.expressions
      if variables and values then
        for index = 0, values:named_child_count() - 1 do
          local name, value = variables:named_child(index), values:named_child(index)
          if name and name:type() == 'identifier' and value:type() == 'function_definition' then
            out[#out + 1] = { name = ast.get_text(name, text), line = ast.get_line(name) }
          end
        end
      end
    end
  end

  table.sort(out, function(a, b)
    return a.line < b.line
  end)
  return out
end

function functions.find_nested_helpers(root, text)
  local helpers = {}

  ast.walk_nodes(root, function(node, ancestors)
    local name = functions._find_enclosing_function_name(node)
    if not name then return end
    if ast.is_inside(ancestors, 'function_declaration') or ast.is_inside(ancestors, 'function_definition') then
      helpers[#helpers + 1] = { name = ast.get_text(name, text), line = ast.get_line(node) }
    end
  end)

  return helpers
end

function functions.collect_named_functions(root, text)
  local definitions = {}

  ast.walk_nodes(root, function(node)
    local name = functions._find_enclosing_function_name(node)
    if not name then return end

    local kind = name:type()
    local member = name

    if kind == 'method_index_expression' then
      member = ast.get_first(name, 'method')
    elseif kind == 'dot_index_expression' then
      member = ast.get_first(name, 'field')
    elseif kind == 'bracket_index_expression' then
      member = ast.get_first(name, 'field')
      if not member or member:type() ~= 'string' then return end
    end
    if member and member:type() == 'string' then member = ast.get_first(member, 'content') end
    local identifier = ast.get_text(member, text)
    if not identifier or not identifier:match('^[%a_][%w_]*$') then return end

    definitions[#definitions + 1] = {
      name = identifier,
      qualified_name = ast.get_text(name, text),
      line = ast.get_line(name),
    }
  end)

  return definitions
end

function functions.collect_forward_calls(root, text)
  local definitions = functions._collect_module_definitions(root, text)
  local out = {}

  if not next(definitions) then return out end

  ast.walk_nodes(root, function(node, ancestors)
    if node:type() ~= 'function_call' then return end

    local name = ast.get_first(node, 'name')
    if not name then return end
    local callee = functions._format_function_key(ast.get_text(name, text))
    local scope = functions._find_function_scope(ancestors, text)
    local caller, owner = scope and scope.caller, scope and scope.name

    if owner and callee:sub(1, 5) == 'self.' then callee = owner .. callee:sub(5) end
    local declared = definitions[callee]
    local row, column = node:range()

    if declared and (declared.row > row or (declared.row == row and declared.column > column)) then
      out[#out + 1] = { caller = caller, callee = callee, line = row + 1, declared = declared.row + 1 }
    end
  end)

  return out
end

function functions.collect_exported_names(root, text)
  local names = {}

  for _, statement in ipairs(ast.find_top_returns(root)) do
    for value in statement:iter_children() do
      if value:type() == 'expression_list' then value = value:named_child(0) end

      if value and value:type() == 'identifier' then names[ast.get_text(value, text)] = true end
    end
  end

  return names
end

return functions
