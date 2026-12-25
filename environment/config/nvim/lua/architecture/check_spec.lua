local eq = assert.are.same

local check = require('architecture.support.check')

describe('architecture check runner:', function()
  it('returns sorted diagnostics with paths and lines', function()
    local modules = { { path = 'z.lua' }, { path = 'a.lua' } }

    local found = check.modules(modules, function(_, report)
      report(5, 'move the helper')
    end)

    eq({ 'a.lua:5: move the helper', 'z.lua:5: move the helper' }, found)
  end)

  it('consumes allowance by key and reports excess findings and stale entries together', function()
    local modules = { { path = 'a.lua' }, { path = 'b.lua' } }
    local options = {
      allow = { ['a.lua'] = true, ['b.lua:helper'] = 2, ['gone.lua'] = 1 },
      allowlist_name = 'HELPERS',
    }
    local function inspect(module, report)
      if module.path == 'a.lua' then
        report(1, 'already allowed')
        report(2, 'new occurrence')
      else
        report(3, 'already allowed', 'b.lua:helper')
      end
    end

    local expected = {
      'a.lua:2: new occurrence',
      'b.lua:helper: remove 1 unused entries from HELPERS',
      'gone.lua: remove 1 unused entries from HELPERS',
    }
    eq(expected, check.modules(modules, inspect, options))
    eq(expected, check.modules(modules, inspect, options))
    eq({ ['a.lua'] = true, ['b.lua:helper'] = 2, ['gone.lua'] = 1 }, options.allow)
  end)

  it('maps file paths to architectural roots', function()
    eq('lua/agent_ui', check.get_root('lua/agent_ui/session/Session.lua'))
    eq('lua/compact.lua', check.get_root('lua/compact.lua'))
    eq('init.lua', check.get_root('init.lua'))
    eq('bench', check.get_root('bench/agent_ui.lua'))
  end)

  it('enforces per-root budgets and ratchets reductions down without mutating input', function()
    local modules = {
      { path = 'lua/strict/mod.lua' },
      { path = 'lua/legacy/a.lua' },
      { path = 'lua/legacy/b.lua' },
      { path = 'lua/shrunk/x.lua' },
    }
    local budgets = {
      ['lua/legacy'] = 1,
      ['lua/shrunk'] = 3,
      ['lua/cleaned'] = 2,
    }
    local function inspect(module, report)
      if module.path == 'lua/strict/mod.lua' then
        report(4, 'disallowed')
      elseif module.path:match('^lua/legacy/') then
        report(7, 'legacy issue')
      elseif module.path == 'lua/shrunk/x.lua' then
        report(9, 'only one left')
      end
    end

    local found = check.check_budgets(modules, inspect, { budgets = budgets, budget_name = 'TEST' })

    eq({
      'lua/cleaned: remove budget entry from TEST (now at 0)',
      'lua/legacy/a.lua:7: legacy issue',
      'lua/legacy/b.lua:7: legacy issue',
      'lua/legacy: 2 violations exceed budget 1 in TEST',
      'lua/shrunk: reduce budget in TEST from 3 to 1',
      'lua/strict/mod.lua:4: disallowed',
    }, found)
    eq({ ['lua/legacy'] = 1, ['lua/shrunk'] = 3, ['lua/cleaned'] = 2 }, budgets)
  end)
end)
