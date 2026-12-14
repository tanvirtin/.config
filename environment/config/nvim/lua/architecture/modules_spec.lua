local eq = assert.are.same

local check = require('architecture.support.check')
local rules = require('architecture.support.rules')
local project = require('architecture.support.project')
local source = require('architecture.support.source')

describe('modules:', function()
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
