local ast = {}

function ast.parse_tree(text)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, 'lua')

  if not ok then error('the lua treesitter parser is not available: ' .. tostring(parser)) end

  return parser:parse()[1]:root()
end

function ast.get_first(node, field)
  local found = node:field(field)

  return found and found[1] or nil
end

function ast.find_child(node, kind)
  for child in node:iter_children() do
    if child:type() == kind then return child end
  end

  return nil
end

function ast.get_assignment_sides(assignment)
  return {
    variables = ast.find_child(assignment, 'variable_list'),
    expressions = ast.find_child(assignment, 'expression_list'),
  }
end

function ast.get_text(node, text)
  if not node then return nil end

  return vim.treesitter.get_node_text(node, text)
end

function ast.get_line(node)
  return (node:range()) + 1
end

function ast._step_node(current, ancestors, visit)
  visit(current, ancestors)
  ancestors[#ancestors + 1] = current

  for child in current:iter_children() do
    ast._step_node(child, ancestors, visit)
  end

  ancestors[#ancestors] = nil
end

function ast.walk_nodes(node, visit)
  ast._step_node(node, {}, visit)
end

function ast.is_inside(ancestors, kind)
  for _, ancestor in ipairs(ancestors) do
    if ancestor:type() == kind then return true end
  end

  return false
end

function ast.has_node(outer, inner)
  local outer_start_row, outer_start_col, outer_end_row, outer_end_col = outer:range()
  local inner_start_row, inner_start_col, inner_end_row, inner_end_col = inner:range()

  if inner_start_row < outer_start_row or inner_end_row > outer_end_row then return false end
  if inner_start_row == outer_start_row and inner_start_col < outer_start_col then return false end
  if inner_end_row == outer_end_row and inner_end_col > outer_end_col then return false end

  return true
end

function ast.find_top_returns(root)
  local out = {}

  for i = 0, root:named_child_count() - 1 do
    local child = root:named_child(i)

    if child:type() == 'return_statement' then out[#out + 1] = child end
  end

  return out
end

function ast.find_returned_name(root, text)
  local returns = ast.find_top_returns(root)
  if #returns ~= 1 then return nil end

  local values = ast.find_child(returns[1], 'expression_list')
  if not values or values:named_child_count() ~= 1 then return nil end

  local value = values:named_child(0)
  if value:type() == 'identifier' then return ast.get_text(value, text) end

  return nil
end

return ast
