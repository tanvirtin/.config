local source = {}

local function first(node, field)
  local found = node:field(field)

  return found and found[1] or nil
end

source.first = first

function source.child(node, kind)
  for child in node:iter_children() do
    if child:type() == kind then return child end
  end

  return nil
end

local function assignment_sides(assignment)
  return source.child(assignment, 'variable_list'), source.child(assignment, 'expression_list')
end

function source.text(node, text)
  if not node then return nil end

  return vim.treesitter.get_node_text(node, text)
end

function source.tree(text)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, 'lua')

  if not ok then error('the lua treesitter parser is not available: ' .. tostring(parser)) end

  return parser:parse()[1]:root()
end

function source.walk(node, visit)
  local ancestors = {}

  local function step(current)
    visit(current, ancestors)
    ancestors[#ancestors + 1] = current

    for child in current:iter_children() do
      step(child)
    end

    ancestors[#ancestors] = nil
  end

  step(node)
end

function source.line(node)
  return (node:range()) + 1
end

function source.inside(ancestors, kind)
  for _, ancestor in ipairs(ancestors) do
    if ancestor:type() == kind then return true end
  end

  return false
end

function source.calls(root, text)
  local out = {}

  source.walk(root, function(node, ancestors)
    if node:type() ~= 'function_call' then return end

    local name = first(node, 'name')

    if not name then return end

    out[#out + 1] = {
      callee = source.text(name, text),
      name = name,
      node = node,
      arguments = first(node, 'arguments'),
      lazy = source.inside(ancestors, 'function_definition') or source.inside(ancestors, 'function_declaration'),
      line = source.line(node),
    }
  end)

  return out
end

function source.strings(call, text)
  local out = {}
  local arguments = call.arguments

  if not arguments then return out end

  for i = 0, arguments:named_child_count() - 1 do
    local child = arguments:named_child(i)

    if child:type() == 'string' then
      local content = first(child, 'content')

      out[#out + 1] = {
        node = child,
        content = content and source.text(content, text) or '',
        raw = source.text(child, text),
      }
    end
  end

  return out
end

function source.requires(root, text)
  local out = {}

  for _, call in ipairs(source.calls(root, text)) do
    if call.callee == 'require' or call.callee == 'lazy' then
      local argument = source.strings(call, text)[1]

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

function source.aliases(root, text)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local _, values = assignment_sides(assignment)

    if not values then return end

    for i = 0, values:named_child_count() - 1 do
      local value = values:named_child(i)

      if value:type() == 'identifier' then
        local name = source.text(value, text)

        if name == 'require' or name == 'lazy' then out[#out + 1] = { name = name, line = source.line(node) } end
      end
    end
  end)

  return out
end

local function base(node)
  local kind = node:type()

  if kind == 'identifier' then return node end

  if kind == 'dot_index_expression' or kind == 'bracket_index_expression' or kind == 'method_index_expression' then
    return base(first(node, 'table'))
  end

  return nil
end

local function outermost(node, ancestors)
  local parent = ancestors[#ancestors]

  if not parent then return true end

  local kind = parent:type()

  if kind ~= 'dot_index_expression' and kind ~= 'bracket_index_expression' and kind ~= 'method_index_expression' then
    return true
  end

  return first(parent, 'table') ~= node
end

local function vim_root(path)
  return path:match('^vim%.([%w_]+)') or path:match('^vim%[%s*[\'"]([%w_]+)[\'"]%s*%]') or path:match('^vim:([%w_]+)')
end

function source.vim_accesses(root, text)
  local out = {}

  source.walk(root, function(node, ancestors)
    local kind = node:type()

    if kind == 'identifier' and source.text(node, text) == 'vim' then
      local parent = ancestors[#ancestors]
      if
        parent
        and first(parent, 'table') ~= node
        and first(parent, 'field') ~= node
        and first(parent, 'name') ~= node
      then
        out[#out + 1] = { name = '<global>', path = 'vim', line = source.line(node) }
      end
      return
    end

    if kind ~= 'dot_index_expression' and kind ~= 'bracket_index_expression' and kind ~= 'method_index_expression' then
      return
    end

    if not outermost(node, ancestors) then return end

    local root_node = base(node)

    if not root_node or source.text(root_node, text) ~= 'vim' then return end

    local path = source.text(node, text)

    out[#out + 1] = {
      name = vim_root(path) or '<dynamic>',
      path = path,
      line = source.line(node),
    }
  end)

  return out
end

function source.class_calls(root, text)
  local out = {}

  for _, call in ipairs(source.calls(root, text)) do
    if call.callee == 'dataclass.define' then
      out[#out + 1] = call
    elseif call.name:type() == 'method_index_expression' then
      local method = first(call.name, 'method')

      if method and source.text(method, text) == 'extend' then out[#out + 1] = call end
    end
  end

  return out
end

function source.defines_class(root, text)
  if source.class_calls(root, text)[1] ~= nil then return true end

  for node in root:iter_children() do
    if node:type() == 'assignment_statement' then
      local variables, values = assignment_sides(node)
      local left = variables and variables:named_child(0)
      local right = values and values:named_child(0)

      if left and right and left:type() == 'dot_index_expression' and right:type() == 'identifier' then
        local owner = first(left, 'table')
        local field = first(left, 'field')

        if
          owner
          and field
          and source.text(field, text) == '__index'
          and source.text(owner, text) == source.text(right, text)
        then
          return true
        end
      end
    end
  end

  return false
end

function source.extended_classes(root, text)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local variables, values = assignment_sides(assignment)
    local value = values and values:named_child(0)

    if not value or value:type() ~= 'function_call' then return end

    local callee = first(value, 'name')

    if not callee or callee:type() ~= 'method_index_expression' then return end

    local method = first(callee, 'method')

    if not method or source.text(method, text) ~= 'extend' then return end

    local identifier = variables and variables:named_child(0)

    if not identifier then return end

    out[#out + 1] = { name = source.text(identifier, text), line = source.line(node) }
  end)

  return out
end

function source.functions(root, text)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'function_declaration' then return end

    local name = first(node, 'name')

    if not name then return end

    local kind = name:type()

    if kind ~= 'dot_index_expression' and kind ~= 'method_index_expression' then return end

    local field = first(name, kind == 'dot_index_expression' and 'field' or 'method')

    out[#out + 1] = {
      kind = kind,
      owner = source.text(first(name, 'table'), text),
      name = source.text(field, text),
      line = source.line(node),
    }
  end)

  return out
end

function source.local_functions(root, text)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'function_declaration' then return end

    local name = first(node, 'name')

    if name and name:type() == 'identifier' then out[source.text(name, text)] = source.line(node) end
  end)

  return out
end

local function module_local_function_names(root)
  local out = {}

  for _, declaration in ipairs(root:field('local_declaration')) do
    if declaration:type() == 'function_declaration' then
      out[#out + 1] = first(declaration, 'name')
    else
      local assignment = source.child(declaration, 'assignment_statement')

      if assignment then
        local variables, values = assignment_sides(assignment)

        for i = 0, values:named_child_count() - 1 do
          local value, name = values:named_child(i), variables:named_child(i)

          if name and value:type() == 'function_definition' then out[#out + 1] = name end
        end
      end
    end
  end

  return out
end

function source.module_local_functions(root, text)
  local out = {}

  for _, name in ipairs(module_local_function_names(root)) do
    out[#out + 1] = { name = source.text(name, text), line = source.line(name) }
  end

  return out
end

function source.find_unowned_module_functions(root, text)
  local out, local_names = {}, {}

  for _, name in ipairs(module_local_function_names(root)) do
    local_names[name:id()] = true
    out[#out + 1] = { name = source.text(name, text), line = source.line(name) }
  end

  for node in root:iter_children() do
    if node:type() == 'function_declaration' then
      local name = first(node, 'name')
      if name and name:type() == 'identifier' and not local_names[name:id()] then
        out[#out + 1] = { name = source.text(name, text), line = source.line(name) }
      end
    elseif node:type() == 'assignment_statement' then
      local variables, values = assignment_sides(node)
      if variables and values then
        for index = 0, values:named_child_count() - 1 do
          local name, value = variables:named_child(index), values:named_child(index)
          if name and name:type() == 'identifier' and value:type() == 'function_definition' then
            out[#out + 1] = { name = source.text(name, text), line = source.line(name) }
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

local function function_key(name)
  return (name:gsub(':', '.'))
end

local function module_definitions(root, text)
  local definitions = {}

  local function record(name)
    local key = function_key(source.text(name, text))
    local row, column = name:range()
    local previous = definitions[key]

    if not previous or row < previous.row or (row == previous.row and column < previous.column) then
      definitions[key] = { row = row, column = column }
    end
  end

  for _, name in ipairs(module_local_function_names(root)) do
    record(name)
  end

  for node in root:iter_children() do
    if node:type() == 'function_declaration' then
      local name = first(node, 'name')
      if name then record(name) end
    elseif node:type() == 'assignment_statement' then
      local variables, values = assignment_sides(node)
      if variables and values then
        for i = 0, values:named_child_count() - 1 do
          local name, value = variables:named_child(i), values:named_child(i)
          if name and value:type() == 'function_definition' then record(name) end
        end
      end
    end
  end

  return definitions
end

local function enclosing_function_name(node)
  if node:type() == 'function_declaration' then return first(node, 'name') end
  if node:type() ~= 'function_definition' then return nil end

  local values = node:parent()
  local assignment = values and values:parent()
  if not assignment or assignment:type() ~= 'assignment_statement' then return nil end

  local variables = source.child(assignment, 'variable_list')
  if not variables then return nil end

  for i = 0, values:named_child_count() - 1 do
    if values:named_child(i) == node then return variables:named_child(i) end
  end
end

function source.find_nested_helpers(root, text)
  local helpers = {}

  source.walk(root, function(node, ancestors)
    local name = enclosing_function_name(node)
    if not name then return end
    if source.inside(ancestors, 'function_declaration') or source.inside(ancestors, 'function_definition') then
      helpers[#helpers + 1] = { name = source.text(name, text), line = source.line(node) }
    end
  end)

  return helpers
end

function source.named_functions(root, text)
  local definitions = {}

  source.walk(root, function(node)
    local name = enclosing_function_name(node)
    if not name then return end

    local kind = name:type()
    local member = name

    if kind == 'method_index_expression' then
      member = first(name, 'method')
    elseif kind == 'dot_index_expression' then
      member = first(name, 'field')
    elseif kind == 'bracket_index_expression' then
      member = first(name, 'field')
      if not member or member:type() ~= 'string' then return end
    end
    if member and member:type() == 'string' then member = first(member, 'content') end
    local identifier = source.text(member, text)
    if not identifier or not identifier:match('^[%a_][%w_]*$') then return end

    definitions[#definitions + 1] = {
      name = identifier,
      qualified_name = source.text(name, text),
      line = source.line(name),
    }
  end)

  return definitions
end

local function function_scope(ancestors, text)
  local caller

  for i = #ancestors, 1, -1 do
    local ancestor = ancestors[i]
    local name = enclosing_function_name(ancestor)

    if name then
      caller = caller or function_key(source.text(name, text))
      local parameters = first(ancestor, 'parameters')
      local explicit_self = parameters and source.text(parameters:named_child(0), text) == 'self'

      if name:type() == 'method_index_expression' or (name:type() == 'dot_index_expression' and explicit_self) then
        return caller, source.text(first(name, 'table'), text)
      end
    end
  end

  return caller or '<module>'
end

function source.forward_calls(root, text)
  local definitions = module_definitions(root, text)
  local out = {}

  if not next(definitions) then return out end

  source.walk(root, function(node, ancestors)
    if node:type() ~= 'function_call' then return end

    local name = first(node, 'name')
    if not name then return end
    local callee = function_key(source.text(name, text))
    local caller, owner = function_scope(ancestors, text)

    if owner and callee:sub(1, 5) == 'self.' then callee = owner .. callee:sub(5) end
    local declared = definitions[callee]
    local row, column = node:range()

    if declared and (declared.row > row or (declared.row == row and declared.column > column)) then
      out[#out + 1] = { caller = caller, callee = callee, line = row + 1, declared = declared.row + 1 }
    end
  end)

  return out
end

function source.first_argument(call, text)
  local first_argument = call.arguments and call.arguments:named_child(0)

  return first_argument and source.text(first_argument, text)
end

function source.exported_names(root, text)
  local names = {}

  for _, statement in ipairs(source.top_returns(root)) do
    for value in statement:iter_children() do
      if value:type() == 'expression_list' then value = value:named_child(0) end

      if value and value:type() == 'identifier' then names[source.text(value, text)] = true end
    end
  end

  return names
end

function source.private_accesses(root, text)
  local out = {}

  source.walk(root, function(node, ancestors)
    local kind = node:type()

    if kind ~= 'method_index_expression' and kind ~= 'dot_index_expression' then return end

    local parent = node:parent()

    if parent and parent:type() == 'function_declaration' and first(parent, 'name') == node then return end

    local field = first(node, kind == 'method_index_expression' and 'method' or 'field')
    local name = field and source.text(field, text)

    if not name or not name:match('^_[%a]') then return end

    local constructor = false

    for _, ancestor in ipairs(ancestors) do
      local declared = ancestor:type() == 'function_declaration' and first(ancestor, 'name')

      if declared and source.text(declared, text):match(':constructor$') then constructor = true end
    end

    out[#out + 1] = {
      owner = source.text(first(node, 'table'), text),
      name = name,
      line = source.line(node),
      constructor = constructor,
    }
  end)

  return out
end

function source.top_returns(root)
  local out = {}

  for i = 0, root:named_child_count() - 1 do
    local child = root:named_child(i)

    if child:type() == 'return_statement' then out[#out + 1] = child end
  end

  return out
end

function source.find_returned_name(root, text)
  local returns = source.top_returns(root)
  if #returns ~= 1 then return nil end

  local values = source.child(returns[1], 'expression_list')
  if not values or values:named_child_count() ~= 1 then return nil end

  local value = values:named_child(0)
  if value:type() == 'identifier' then return source.text(value, text) end

  return nil
end

function source.assigned_strings(root, text, target)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'assignment_statement' then return end

    local variables, values = assignment_sides(node)

    if not variables or not values or source.text(variables, text) ~= target then return end

    local table_node = values:named_child(0)

    if not table_node or table_node:type() ~= 'table_constructor' then return end

    for i = 0, table_node:named_child_count() - 1 do
      local child = table_node:named_child(i)

      if child:type() == 'field' then child = first(child, 'value') end

      if child and child:type() == 'string' then
        local content = first(child, 'content')

        if content then out[#out + 1] = source.text(content, text) end
      end
    end
  end)

  return out
end

function source.returns_class(root, text)
  local definitions = {}

  for _, call in ipairs(source.class_calls(root, text)) do
    definitions[call.node] = true
  end

  local classes = {}

  source.walk(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local variables, values = assignment_sides(assignment)
    local value = values and values:named_child(0)

    if not variables or not value or not definitions[value] then return end

    for i = 0, variables:named_child_count() - 1 do
      local identifier = variables:named_child(i)

      if identifier and identifier:type() == 'identifier' then classes[source.text(identifier, text)] = true end
    end
  end)

  local returned = false

  source.walk(root, function(node, ancestors)
    if returned or node:type() ~= 'return_statement' or #ancestors ~= 1 then return end

    local values = source.child(node, 'expression_list')

    if not values then return end

    for i = 0, values:named_child_count() - 1 do
      local value = values:named_child(i)

      if value:type() == 'identifier' and classes[source.text(value, text)] then returned = true end
    end
  end)

  return returned
end

local function contains(outer, inner)
  local outer_start_row, outer_start_col, outer_end_row, outer_end_col = outer:range()
  local inner_start_row, inner_start_col, inner_end_row, inner_end_col = inner:range()

  if inner_start_row < outer_start_row or inner_end_row > outer_end_row then return false end
  if inner_start_row == outer_start_row and inner_start_col < outer_start_col then return false end
  if inner_end_row == outer_end_row and inner_end_col > outer_end_col then return false end

  return true
end

function source.require_declarations(root, text)
  local requires = source.requires(root, text)
  local lines = vim.split(text, '\n', { plain = true })
  local out = {}

  source.walk(root, function(node, ancestors)
    if node:type() ~= 'variable_declaration' or #ancestors ~= 1 then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local _, values = assignment_sides(assignment)
    local value = values and values:named_child(0)

    if not value then return end

    for _, entry in ipairs(requires) do
      if contains(value, entry.node) then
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

function source.words(root, text)
  local out = {}

  source.walk(root, function(node)
    local kind = node:type()

    if kind == 'string' then
      local content = first(node, 'content')

      out[#out + 1] =
        { kind = 'string', value = content and source.text(content, text) or '', line = source.line(node) }
    elseif kind == 'identifier' then
      out[#out + 1] = { kind = 'identifier', value = source.text(node, text), line = source.line(node) }
    end
  end)

  return out
end

return source
