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

        local owner = source.find_returned_name(module.source) or 'the module'

        for _, helper in ipairs(source.module_local_functions(module.root, module.source)) do
          report(
            helper.line,
            helper.name .. ' should be a private function on the module table, such as ' .. owner .. '._' .. helper.name,
            module.path .. ':' .. helper.name
          )
        end
      end, { allow = rules.MODULE_HELPERS, allowlist_name = 'MODULE_HELPERS' })
    )
  end)

  it('names the table a module returns', function()
    eq('store', source.find_returned_name('local store = {}\n\nreturn store\n'))
    eq(nil, source.find_returned_name('return {\n  a = 1,\n}\n'))
    eq(nil, source.find_returned_name('local M = {}\nreturn M.build()'))
  end)
end)
