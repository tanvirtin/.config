local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')

local function namespace(name)
  return name:match('^([%w_]+)')
end

local function rank(name)
  local root = namespace(name)

  return root and rules.NAMESPACE_LAYERS[root]
end

local function layers()
  local out = {}

  for _, root in ipairs(rules.NAMESPACE_ROOTS) do
    for _, module in ipairs(project.scan(root)) do
      out[#out + 1] = module
    end
  end

  return out
end

describe('shared namespaces:', function()
  it('requires only its own namespace or a lower one', function()
    local found = {}

    for _, module in ipairs(layers()) do
      local own = rank(module.name)

      for _, require in ipairs(module.requires) do
        local theirs = require.literal and rank(require.name)

        if own and theirs and theirs > own then
          found[#found + 1] = string.format('%s:%d: %s -> %s', module.path, require.line, module.name, require.name)
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('never requires the entry layers or agent_ui', function()
    local found = {}

    for _, module in ipairs(layers()) do
      for _, require in ipairs(module.requires) do
        if require.literal then
          for _, outside in ipairs(rules.NAMESPACE_OUTSIDE) do
            if rules.prefix(require.name, outside) then
              found[#found + 1] = string.format('%s:%d: %s', module.path, require.line, require.name)
            end
          end
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('has no eager require cycles', function()
    local found = project.cycles(layers(), function(module)
      local out = {}

      for _, require in ipairs(module.requires) do
        if require.literal and require.call == 'require' and not require.lazy then out[#out + 1] = require.name end
      end

      return out
    end)

    eq({}, found)
  end)
end)
