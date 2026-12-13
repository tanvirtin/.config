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
end)
