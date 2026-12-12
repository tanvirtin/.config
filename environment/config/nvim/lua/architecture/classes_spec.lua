local eq = assert.are.same

local rules = require('architecture.support.rules')
local project = require('architecture.support.project')
local source = require('architecture.support.source')

local function pascal(module)
  return vim.fs.basename(module.path):match('^%u') ~= nil
end

describe('classes:', function()
  it('keeps module-scope helpers on the class and removes unused exceptions', function()
    local allowed = vim.deepcopy(rules.CLASS_HELPERS)
    local found = {}

    for _, module in ipairs(project.class_modules(project.scan('lua'))) do
      for _, helper in ipairs(source.module_local_functions(module.root, module.source)) do
        local key = module.path .. ':' .. helper.name

        if allowed[key] then
          allowed[key] = nil
        else
          found[#found + 1] = string.format(
            '%s:%d: %s should be a private method or live in a utility module',
            module.path,
            helper.line,
            helper.name
          )
        end
      end
    end

    for key in pairs(allowed) do
      found[#found + 1] = key .. ': remove the unused CLASS_HELPERS exception'
    end

    table.sort(found)
    eq({}, found)
  end)

  it('recognizes module-scope local functions without counting methods or nested closures', function()
    local text = [[
local function parse() end
local limit, validate = 3, function() end
function Class:_run()
  local function cleanup() end
  return cleanup
end
function Class:_finish() end
]]

    eq(
      { { name = 'parse', line = 1 }, { name = 'validate', line = 2 } },
      source.module_local_functions(source.tree(text), text)
    )
  end)

  it('turns a local helper that takes self into a method of the class', function()
    local found = {}

    for _, module in ipairs(project.scan('lua')) do
      if pascal(module) and source.defines_class(module.root, module.source) then
        local helpers = source.local_functions(module.root, module.source)

        for _, call in ipairs(source.calls(module.root, module.source)) do
          if helpers[call.callee] and source.first_argument(call, module.source) == 'self' then
            found[#found + 1] =
              string.format('%s:%d: %s(self, ...) should be a method', module.path, call.line, call.callee)
          end
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('reaches a private member only through self or the table that owns it', function()
    local found = {}

    for _, module in ipairs(project.scan('lua')) do
      local own = source.exported_names(module.root, module.source)

      for _, access in ipairs(source.private_accesses(module.root, module.source)) do
        local building = access.constructor and access.owner == 'instance'

        if access.owner ~= 'self' and not own[access.owner] and not building and not rules.WIRE_FIELDS[access.name] then
          found[#found + 1] =
            string.format('%s:%d: %s.%s is private', module.path, access.line, access.owner, access.name)
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
