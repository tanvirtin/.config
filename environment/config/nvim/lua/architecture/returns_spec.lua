local ast = require('architecture.support.ast')
local project = require('architecture.support.project')

local query = vim.treesitter.query.parse(
  'lua',
  [[
  (return_statement (expression_list) @values)
  (assignment_statement (variable_list) @bindings (expression_list . (function_call) .))
]]
)

local function named_error(text)
  local name = text:match('([%w_]+)$')
  return name
    and (
      name == 'err'
      or name == 'error'
      or name == 'problem'
      or name == 'why'
      or name == 'failure'
      or name == 'message'
      or name == 'details'
      or name == 'errors'
      or name:match('_err$')
      or name:match('_error$')
    )
end

local function is_error(first, second, source)
  local text = ast.get_text(second, source)
  if text == 'nil' then return true end
  local kind = second:type()
  if kind == 'identifier' then return named_error(text) end
  if kind == 'dot_index_expression' and named_error(text) then return true end
  if first:type() ~= 'nil' and first:type() ~= 'false' then return false end
  if kind == 'dot_index_expression' then return text:match('%.[A-Z_]+$') or text:match('%.REASON%.%w+$') end
  if kind == 'function_call' then
    local name = ast.get_text(second:named_child(0), source)
    return name == 'string.format'
      or name == 'tostring'
      or name == 'table.concat'
      or name:match('^errors%.')
      or name:match('_details?$')
      or named_error(name)
  end
  return kind == 'string' or kind == 'table_constructor' or kind == 'binary_expression'
end

local function is_icon_provider_stub(module, node)
  if module.path ~= 'lua/core/editor/icons_spec.lua' or node:named_child_count() ~= 2 then return false end
  local fn = node:parent():parent():parent()
  local field = fn:parent()
  return field and field:type() == 'field' and ast.get_text(field:named_child(0), module.source) == 'get_icon'
end

local function check_values(node, source)
  local values = {}
  for child in node:iter_children() do
    if child:named() and child:type() ~= 'comment' then values[#values + 1] = child end
  end
  if #values > 2 then return 'group multiple results in a named table' end
  local first = values[1]
  if not first then return end
  if #values == 2 then
    if not is_error(first, values[2], source) then return 'reserve the second return for an error' end
    if first:type() == 'identifier' and named_error(ast.get_text(first, source)) then return 'put errors last' end
  elseif first:type() == 'vararg_expression' then
    return 'pack variadic results'
  elseif first:type() == 'function_call' then
    local name = ast.get_text(first:named_child(0), source)
    if
      name == 'unpack'
      or name == 'table.unpack'
      or name == 'pcall'
      or name == 'xpcall'
      or name:match(':gsub$')
      or name == 'string.gsub'
      or name == 'os.remove'
      or name == 'vim.uv.fs_realpath'
    then
      return 'normalize the external result before returning it'
    end
  end
end

local function inspect(module, found)
  for id, node in query:iter_captures(module.root, module.source) do
    local issue
    if query.captures[id] == 'values' then
      if not is_icon_provider_stub(module, node) then issue = check_values(node, module.source) end
    else
      for index = 0, node:named_child_count() - 2 do
        local name = ast.get_text(node:named_child(index), module.source)
        if name == 'err' or name == 'problem' or name:match('_err$') or name:match('_error$') then
          issue = 'put errors last'
        end
      end
    end
    if issue then found[#found + 1] = module.path .. ':' .. ast.get_line(node) .. ' ' .. issue end
  end
end

describe('Lua return values:', function()
  it('rejects extra values, misplaced errors and implicit substitution counts', function()
    for _, body in ipairs({
      'a, b, c',
      'value, metadata',
      'err, nil',
      'true, 1',
      'value, {}',
      'nil, metadata',
      'nil, self:_request_output_retry(details)',
      'nil, select_model(options)',
      's:gsub(\'a\', \'b\')',
      'pcall(f)',
      'unpack(t)',
      '...',
    }) do
      local source = 'return ' .. body
      local found = {}
      inspect({ path = 'example.lua', root = ast.parse_tree(source), source = source }, found)
      assert.are.equal(1, #found, source)
    end
  end)

  it('allows at most one result followed by an optional error', function()
    local found = {}
    for _, dir in ipairs({ 'lua', 'bench', 'scripts' }) do
      for _, module in ipairs(project.scan(dir, true)) do
        inspect(module, found)
      end
    end
    inspect(project.load('init.lua'), found)
    assert.are.same({}, found)
  end)
end)
