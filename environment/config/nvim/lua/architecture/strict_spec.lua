local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function dynamic(module)
  local out = {}

  for _, require in ipairs(module.requires) do
    if not require.literal then out[#out + 1] = require end
  end

  return out
end

-- Literal edges built inside a function body, rather than bound once at module
-- scope.
local function deferred(module)
  local out = {}

  for _, require in ipairs(module.requires) do
    if require.literal and require.lazy then out[#out + 1] = require end
  end

  return out
end

describe('harness strictness:', function()
  it('allows a dynamic require only where the allowlist says, and no more', function()
    local over = {}

    for _, module in ipairs(project.harness()) do
      local count = #dynamic(module)
      local allowed = rules.DYNAMIC_ALLOWED[module.name] or 0

      if count > allowed then
        for _, require in ipairs(dynamic(module)) do
          over[#over + 1] =
            string.format('%s:%d: %s(...) (allowed %d)', module.path, require.line, require.call, allowed)
        end
      end
    end

    eq({}, over)
  end)

  it('keeps the dynamic require allowlist tight, so every removal is locked in', function()
    local loose = {}

    for _, module in ipairs(project.harness()) do
      local allowed = rules.DYNAMIC_ALLOWED[module.name]
      local count = #dynamic(module)

      if allowed and count < allowed then
        loose[#loose + 1] = string.format('%s: allowed %d, now %d', module.name, allowed, count)
      end
    end

    eq({}, loose)
  end)

  it('requires at module scope, deferring with lazy, so every edge is built once', function()
    local over = {}
    local names = project.names(project.harness())

    for name in pairs(rules.REQUIRE_SCOPE_ALLOWED) do
      if not names[name] then over[#over + 1] = name .. ': module no longer exists' end
    end

    for _, module in ipairs(project.harness()) do
      local allowed = rules.REQUIRE_SCOPE_ALLOWED[module.name] or 0
      local count = #deferred(module)

      if count > allowed then
        for _, require in ipairs(deferred(module)) do
          over[#over + 1] =
            string.format('%s:%d: %s %s inside a function', module.path, require.line, require.call, require.name)
        end
      end
    end

    table.sort(over)
    eq({}, over)
  end)

  it('keeps the module-scope budget tight, so every cleanup is locked in', function()
    local loose = {}

    for _, module in ipairs(project.harness()) do
      local allowed = rules.REQUIRE_SCOPE_ALLOWED[module.name]
      local count = #deferred(module)

      if allowed and count < allowed then
        loose[#loose + 1] = string.format('%s: allowed %d, now %d', module.name, allowed, count)
      end
    end

    eq({}, loose)
  end)

  it('never aliases require or lazy, so every edge stays visible', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      for _, alias in ipairs(source.aliases(module.root, module.source)) do
        found[#found + 1] = string.format('%s:%d: local ... = %s', module.path, alias.line, alias.name)
      end
    end

    eq({}, found)
  end)

  it('requires each module once, so a second binding cannot drift', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      local seen = {}

      for _, require in ipairs(module.requires) do
        if require.literal then
          if seen[require.name] then
            found[#found + 1] = string.format(
              '%s:%d: requires %s again (first at %d)',
              module.path,
              require.line,
              require.name,
              seen[require.name]
            )
          else
            seen[require.name] = require.line
          end
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('names each require after the module it pulls in', function()
    local found = {}

    for _, module in ipairs(project.harness()) do
      for _, binding in ipairs(source.bindings(module.root, module.source)) do
        local tail = binding.module:match('([%w_]+)$')
        local local_name = binding.local_name:lower():gsub('_', '')

        if tail and not local_name:find(tail:lower():gsub('_', ''), 1, true) then
          found[#found + 1] = string.format(
            '%s:%d: %s = %s %s',
            module.path,
            binding.line,
            binding.local_name,
            binding.call,
            binding.module
          )
        end
      end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
