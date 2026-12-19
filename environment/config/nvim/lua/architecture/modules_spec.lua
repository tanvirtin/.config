local eq = assert.are.same

local check = require('architecture.support.check')
local rules = require('architecture.support.rules')
local project = require('architecture.support.project')
local source = require('architecture.support.source')

describe('modules:', function()
  it('keeps named helpers out of function bodies', function()
    local modules = { project.load('init.lua') }
    vim.list_extend(modules, project.scan('lua'))
    eq(
      {},
      check.modules(modules, function(module, report)
        if module.path:match('^lua/architecture/') then return end
        for _, helper in ipairs(source.find_nested_helpers(module.root, module.source)) do
          report(
            helper.line,
            'move ' .. helper.name .. ' onto the owning module or class',
            module.path .. ':' .. helper.name
          )
        end
      end, { allow = rules.NESTED_HELPERS, allowlist_name = 'NESTED_HELPERS' })
    )
  end)

  it('finds named and assigned helpers inside methods and callbacks but allows inline callbacks', function()
    local text = [[
function M:run()
  local function parse() end
  local fn = function() end
  queue(function()
    self.finish = function() end
  end)
end
local top = function() end
]]
    eq({
      { name = 'parse', line = 2 },
      { name = 'fn', line = 3 },
      { name = 'self.finish', line = 5 },
    }, source.find_nested_helpers(source.tree(text), text))
  end)

  it('keeps module-scope helpers on the module table and removes unused exceptions', function()
    local modules = project.scan('lua')
    local classes = project.names(project.class_modules(modules))

    eq(
      {},
      check.modules(modules, function(module, report)
        if classes[module.name] then return end

        local owner = source.find_returned_name(module.root, module.source) or 'the module'

        for _, helper in ipairs(source.find_unowned_module_functions(module.root, module.source)) do
          report(
            helper.line,
            helper.name .. ' should be a private function on the module table, such as ' .. owner .. '._' .. helper.name,
            module.path .. ':' .. helper.name
          )
        end
      end, { allow = rules.MODULE_HELPERS, allowlist_name = 'MODULE_HELPERS' })
    )
  end)

  it('finds detached functions and leaves owned functions and nested closures alone', function()
    local text = [[
local module = {}
local function parse() end
function format() end
render = function() end
module.encode = function() end
function module._decode()
  local function clean() end
  return clean
end
return module
]]
    eq({
      { name = 'parse', line = 2 },
      { name = 'format', line = 3 },
      { name = 'render', line = 4 },
    }, source.find_unowned_module_functions(source.tree(text), text))
  end)

  it('names the table a module returns', function()
    local function find_owner(text)
      return source.find_returned_name(source.tree(text), text)
    end

    eq('store', find_owner('local store = {}\nreturn store -- exported module'))
    eq('store', find_owner('local store = {}; return store'))
    eq(nil, find_owner('return { a = 1 }'))
    eq(nil, find_owner('return M.build()'))
    eq(nil, find_owner('return M, other'))
  end)
end)
