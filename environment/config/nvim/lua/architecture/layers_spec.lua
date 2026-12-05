local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')

local function rank(name)
  local best, length = nil, -1

  for _, layer in ipairs(rules.LAYERS) do
    local prefix = layer[1]

    if rules.prefix(name, prefix) and #prefix > length then
      best, length = layer[2], #prefix
    end
  end

  return best
end

local function placed(name)
  if name == 'harness' then return true end

  for _, layer in ipairs(rules.LAYERS) do
    local prefix = layer[1]

    if prefix ~= 'harness' and rules.prefix(name, prefix) then return true end
  end

  return false
end

-- A literal require of a harness module. An eager edge is a `require` at module
-- scope: `lazy(...)` and requires inside functions only run when called, so they
-- cannot create a load-time cycle.
local function dependencies(module, eager_only)
  local out = {}

  for _, require in ipairs(module.requires) do
    local eager = require.call == 'require' and not require.lazy

    if require.literal and rules.prefix(require.name, 'harness') and (not eager_only or eager) then
      out[#out + 1] = require.name
    end
  end

  return out
end

local function upward(module)
  local out = {}
  local own = rank(module.name)

  if not own then return out end

  for _, target in ipairs(dependencies(module)) do
    local theirs = rank(target)

    if theirs and theirs > own then out[#out + 1] = module.name .. ' -> ' .. target end
  end

  return out
end

describe('harness layers:', function()
  it('only requires its own layer or lower ones', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      for _, edge in ipairs(upward(module)) do
        if not rules.UPWARD_ALLOWED[edge] then found[#found + 1] = edge end
      end
    end

    eq({}, found)
  end)

  it('lists only upward requires that still exist', function()
    local present = {}

    for _, module in ipairs(project.harness()) do
      for _, edge in ipairs(upward(module)) do
        present[edge] = true
      end
    end

    local stale = {}

    for edge in pairs(rules.UPWARD_ALLOWED) do
      if not present[edge] then stale[#stale + 1] = edge end
    end

    table.sort(stale)
    eq({}, stale)
  end)

  it('has no eager require cycles', function()
    local graph, names = {}, {}

    for _, module in ipairs(project.harness()) do
      names[module.name] = true
      graph[module.name] = {}
    end

    for _, module in ipairs(project.harness()) do
      for _, target in ipairs(dependencies(module, true)) do
        if names[target] then graph[module.name][#graph[module.name] + 1] = target end
      end
    end

    local visiting, done, found = {}, {}, {}

    local function visit(name, path)
      if done[name] then return end

      if visiting[name] then
        found[#found + 1] = table.concat(path, ' -> ') .. ' -> ' .. name
        return
      end

      visiting[name] = true
      path[#path + 1] = name

      for _, target in ipairs(graph[name]) do
        visit(target, path)
      end

      path[#path] = nil
      visiting[name] = nil
      done[name] = true
    end

    for name in pairs(graph) do
      visit(name, {})
    end

    eq({}, found)
  end)

  it('keeps harness.types dependent on types and core alone', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      if rules.prefix(module.name, 'harness.types') then
        for _, require in ipairs(module.requires) do
          if
            require.literal
            and rules.prefix(require.name, 'harness')
            and not rules.prefix(require.name, 'harness.types')
          then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)

  it('places every harness module in a layer', function()
    local unranked = {}

    for _, module in ipairs(project.harness()) do
      if not placed(module.name) then unranked[#unranked + 1] = module.name end
    end

    eq({}, unranked)
  end)
end)
