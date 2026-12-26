local ast = require('architecture.support.ast')

local identifiers = {}

function identifiers._find_base(node)
  local kind = node:type()

  if kind == 'identifier' then return node end

  if kind == 'dot_index_expression' or kind == 'bracket_index_expression' or kind == 'method_index_expression' then
    return identifiers._find_base(ast.get_first(node, 'table'))
  end

  return nil
end

function identifiers._is_outermost(node, ancestors)
  local parent = ancestors[#ancestors]

  if not parent then return true end

  local kind = parent:type()

  if kind ~= 'dot_index_expression' and kind ~= 'bracket_index_expression' and kind ~= 'method_index_expression' then
    return true
  end

  return ast.get_first(parent, 'table') ~= node
end

function identifiers._extract_vim_root(path)
  return path:match('^vim%.([%w_]+)') or path:match('^vim%[%s*[\'"]([%w_]+)[\'"]%s*%]') or path:match('^vim:([%w_]+)')
end

function identifiers.collect_vim_accesses(root, text)
  local out = {}

  ast.walk_nodes(root, function(node, ancestors)
    local kind = node:type()

    if kind == 'identifier' and ast.get_text(node, text) == 'vim' then
      local parent = ancestors[#ancestors]
      if
        parent
        and ast.get_first(parent, 'table') ~= node
        and ast.get_first(parent, 'field') ~= node
        and ast.get_first(parent, 'name') ~= node
      then
        out[#out + 1] = { name = '<global>', path = 'vim', line = ast.get_line(node) }
      end
      return
    end

    if kind ~= 'dot_index_expression' and kind ~= 'bracket_index_expression' and kind ~= 'method_index_expression' then
      return
    end

    if not identifiers._is_outermost(node, ancestors) then return end

    local root_node = identifiers._find_base(node)

    if not root_node or ast.get_text(root_node, text) ~= 'vim' then return end

    local path = ast.get_text(node, text)

    out[#out + 1] = {
      name = identifiers._extract_vim_root(path) or '<dynamic>',
      path = path,
      line = ast.get_line(node),
    }
  end)

  return out
end

function identifiers.collect_private_accesses(root, text)
  local out = {}

  ast.walk_nodes(root, function(node, ancestors)
    local kind = node:type()

    if kind ~= 'method_index_expression' and kind ~= 'dot_index_expression' then return end

    local parent = node:parent()

    if parent and parent:type() == 'function_declaration' and ast.get_first(parent, 'name') == node then return end

    local field = ast.get_first(node, kind == 'method_index_expression' and 'method' or 'field')
    local name = field and ast.get_text(field, text)

    if not name or not name:match('^_[%a]') then return end

    local constructor = false

    for _, ancestor in ipairs(ancestors) do
      local declared = ancestor:type() == 'function_declaration' and ast.get_first(ancestor, 'name')

      if declared and ast.get_text(declared, text):match(':constructor$') then constructor = true end
    end

    out[#out + 1] = {
      owner = ast.get_text(ast.get_first(node, 'table'), text),
      name = name,
      line = ast.get_line(node),
      constructor = constructor,
    }
  end)

  return out
end

function identifiers.collect_assigned_strings(root, text, target)
  local out = {}

  ast.walk_nodes(root, function(node)
    if node:type() ~= 'assignment_statement' then return end

    local sides = ast.get_assignment_sides(node)
    local variables, values = sides.variables, sides.expressions

    if not variables or not values or ast.get_text(variables, text) ~= target then return end

    local table_node = values:named_child(0)

    if not table_node or table_node:type() ~= 'table_constructor' then return end

    for i = 0, table_node:named_child_count() - 1 do
      local child = table_node:named_child(i)

      if child:type() == 'field' then child = ast.get_first(child, 'value') end

      if child and child:type() == 'string' then
        local content = ast.get_first(child, 'content')

        if content then out[#out + 1] = ast.get_text(content, text) end
      end
    end
  end)

  return out
end

function identifiers.collect_words(root, text)
  local out = {}

  ast.walk_nodes(root, function(node)
    local kind = node:type()

    if kind == 'string' then
      local content = ast.get_first(node, 'content')

      out[#out + 1] =
        { kind = 'string', value = content and ast.get_text(content, text) or '', line = ast.get_line(node) }
    elseif kind == 'identifier' then
      out[#out + 1] = { kind = 'identifier', value = ast.get_text(node, text), line = ast.get_line(node) }
    end
  end)

  return out
end

return identifiers
