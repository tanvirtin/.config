local eq = assert.are.same

local project = require('architecture.support.project')
local check = require('architecture.support.check')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function dynamic(module)
  local out = {}

  for _, require in ipairs(module.requires) do
    if not require.literal then out[#out + 1] = require end
  end

  return out
end

local function deferred(module)
  local out = {}

  for _, require in ipairs(module.requires) do
    if require.literal and require.lazy then out[#out + 1] = require end
  end

  return out
end

describe('agent task completion:', function()
  it('leaves completion callbacks to async and scheduling primitives', function()
    local found = {}
    local modules = vim.list_extend(vim.list_extend({}, project.scan('lua/agent')), project.agent_ui())

    for _, module in ipairs(modules) do
      if
        module.name ~= 'agent.Scheduler'
        and module.name ~= 'agent_ui.async'
        and not module.name:match('^agent%.testing%.')
      then
        for _, call in ipairs(source.calls(module.root, module.source)) do
          if call.callee:match(':on_complete$') then
            found[#found + 1] = string.format('%s:%d: await the task result', module.path, call.line)
          end
        end
      end
    end

    eq({}, found)
  end)
end)

local function collect_runtime_modules()
  local out = {}

  for _, module in ipairs(project.scan('lua')) do
    if not module.path:match('^lua/architecture/') and not module.path:match('^lua/plugins/') then
      out[#out + 1] = module
    end
  end

  return out
end

describe('module strictness:', function()
  it('allows a dynamic require only where the allowlist says, and no more', function()
    eq(
      {},
      check.modules(collect_runtime_modules(), function(module, report)
        for _, require in ipairs(dynamic(module)) do
          report(require.line, require.call .. '(...) needs a literal module name', module.name)
        end
      end, { allow = rules.DYNAMIC_ALLOWED, allowlist_name = 'DYNAMIC_ALLOWED' })
    )
  end)

  it('requires at module scope, deferring with lazy, so every edge is built once', function()
    eq(
      {},
      check.modules(collect_runtime_modules(), function(module, report)
        for _, require in ipairs(deferred(module)) do
          report(require.line, require.call .. ' ' .. require.name .. ' inside a function', module.name)
        end
      end, { allow = rules.REQUIRE_SCOPE_ALLOWED, allowlist_name = 'REQUIRE_SCOPE_ALLOWED' })
    )
  end)

  it('never aliases require or lazy, so every edge stays visible', function()
    eq(
      {},
      check.modules(collect_runtime_modules(), function(module, report)
        for _, alias in ipairs(source.aliases(module.root, module.source)) do
          report(alias.line, 'local ... = ' .. alias.name)
        end
      end)
    )
  end)

  it('requires each module once, so a second binding cannot drift', function()
    local found = {}

    for _, module in ipairs(collect_runtime_modules()) do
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
end)
