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

function source.text(node, text)
  if not node then return nil end

  return vim.treesitter.get_node_text(node, text)
end

function source.tree(text)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, 'lua')

  if not ok then error('the lua treesitter parser is not available: ' .. tostring(parser)) end

  return parser:parse()[1]:root()
end

-- Walks every node, passing the chain of ancestors (nearest last), so a rule can
-- ask where a node sits without re-parsing or tracking parents by hand.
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

    local values = first(assignment, 'value')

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

-- Every place the code touches the vim global: vim.api..., vim['fn']..., vim:foo.
-- Only an index expression rooted at `vim` counts, so a table key named vim or the
-- word in a comment is not an access.
function source.vim_accesses(root, text)
  local out = {}

  source.walk(root, function(node, ancestors)
    local kind = node:type()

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
  return source.class_calls(root, text)[1] ~= nil
end

-- Classes built by extending another, named by the local they are bound to.
-- This is the vgit `Object:extend()` pattern, as opposed to dataclass schemas,
-- which several files define in one go.
function source.extended_classes(root, text)
  local out = {}

  source.walk(root, function(node)
    if node:type() ~= 'variable_declaration' then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local variables = first(assignment, 'name')
    local values = first(assignment, 'value')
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

-- Named methods and static functions, with their owner, so a rule can tell
-- `Class:method` from `Class.method` and who defines what.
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

function source.top_returns(root)
  local out = {}

  for i = 0, root:named_child_count() - 1 do
    local child = root:named_child(i)

    if child:type() == 'return_statement' then out[#out + 1] = child end
  end

  return out
end

-- Top-level `local name = require(...)` pairs. Used to check that a binding is
-- named after the module it holds.
function source.bindings(root, text)
  local out = {}

  source.walk(root, function(node, ancestors)
    if node:type() ~= 'variable_declaration' or #ancestors ~= 1 then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local variables = first(assignment, 'name')
    local values = first(assignment, 'value')

    if not variables or not values or variables:named_child_count() ~= values:named_child_count() then return end

    for i = 0, variables:named_child_count() - 1 do
      local variable, value = variables:named_child(i), values:named_child(i)

      if variable:type() == 'identifier' and value:type() == 'function_call' then
        local callee = first(value, 'name')
        local call = callee and source.text(callee, text)

        if call == 'require' or call == 'lazy' then
          local argument = source.strings({ arguments = first(value, 'arguments') }, text)[1]

          if argument then
            out[#out + 1] = {
              call = call,
              local_name = source.text(variable, text),
              module = argument.content,
              line = source.line(node),
            }
          end
        end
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

    local variables = first(assignment, 'name')
    local values = first(assignment, 'value')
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

-- Top-level declarations that pull in a module, as runs on adjacent lines. Used
-- by the rule that keeps the shortest require first.
function source.require_declarations(root, text)
  local requires = source.requires(root, text)
  local lines = vim.split(text, '\n', { plain = true })
  local out = {}

  source.walk(root, function(node, ancestors)
    if node:type() ~= 'variable_declaration' or #ancestors ~= 1 then return end

    local assignment = source.child(node, 'assignment_statement')

    if not assignment then return end

    local values = first(assignment, 'value')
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
