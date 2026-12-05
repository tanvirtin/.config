local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

describe('harness module shape:', function()
  it('exports once, as the last statement, or not at all if it registers itself', function()
    local found = {}
    local names = project.names(project.harness())

    for name in pairs(rules.NO_EXPORT) do
      if not names[name] then found[#found + 1] = name .. ': registrar no longer exists' end
    end

    for _, module in ipairs(project.harness()) do
      local returns = source.top_returns(module.root)
      local registrar = rules.NO_EXPORT[module.name]

      if registrar and #returns > 0 then
        found[#found + 1] = string.format('%s: registrar now returns, drop the allowance', module.path)
      elseif not registrar and #returns == 0 then
        found[#found + 1] = string.format('%s: has no export', module.path)
      elseif #returns > 1 then
        found[#found + 1] = string.format('%s: has %d top-level returns', module.path, #returns)
      elseif #returns == 1 and module.root:named_child(module.root:named_child_count() - 1) ~= returns[1] then
        found[#found + 1] = string.format('%s: does not end with its return', module.path)
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('defines one class per file, with a colon constructor on that class', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      local classes = source.extended_classes(module.root, module.source)

      if #classes > 1 then found[#found + 1] = string.format('%s: defines %d classes', module.path, #classes) end

      for _, class in ipairs(classes) do
        local constructors = {}

        for _, method in ipairs(source.functions(module.root, module.source)) do
          if method.owner == class.name and method.name == 'constructor' then
            constructors[#constructors + 1] = method
          end
        end

        if #constructors == 0 then
          found[#found + 1] = string.format('%s: %s has no :constructor', module.path, class.name)
        end

        for _, constructor in ipairs(constructors) do
          if constructor.kind ~= 'method_index_expression' then
            found[#found + 1] = string.format(
              '%s:%d: %s.constructor is static, declare %s:constructor',
              module.path,
              constructor.line,
              class.name,
              class.name
            )
          end
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
