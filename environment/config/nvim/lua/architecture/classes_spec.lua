local eq = assert.are.same

local project = require('architecture.support.project')
local source = require('architecture.support.source')

local function pascal(module)
  return vim.fs.basename(module.path):match('^%u') ~= nil
end

describe('classes:', function()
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
end)
