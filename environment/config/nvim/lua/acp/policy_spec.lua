local policy = require('acp.policy')

local eq = assert.are.same

describe('acp.policy:', function()
  it('clips mode presets against monotonic session ceilings', function()
    eq(policy.PRESETS.plan, policy.get_effective('auto', policy.PRESETS.plan))
    eq(policy.PRESETS.accept_edits, policy.get_effective('auto', policy.PRESETS.accept_edits))
    eq(policy.PRESETS.ask, policy.get_effective('ask', policy.PRESETS.accept_edits))
    eq(policy.PRESETS.plan, policy.clip(policy.PRESETS.accept_edits, policy.PRESETS.plan))
    assert.is_true(policy.is_read_only(policy.PRESETS.plan))
    assert.is_false(policy.is_read_only(policy.PRESETS.ask))
    assert.is_false(policy.can_use_mode('auto', policy.PRESETS.plan))
    assert.is_true(policy.can_use_mode('plan', policy.PRESETS.plan))
  end)

  it('resolves explicit agent mode maps before normalized aliases', function()
    local map = { custom_fast = 'auto', custom_safe = 'plan' }

    eq('auto', policy.resolve_mode('custom_fast', map))
    eq('plan', policy.resolve_mode({ id = 'custom_safe', name = 'Safe' }, map))
    eq('accept_edits', policy.resolve_mode({ id = 'accept-edits', name = 'Accept edits' }))
    eq('auto', policy.resolve_mode({ id = 'bypassPermissions', name = 'Bypass' }))
    eq('plan', policy.resolve_mode({ id = 'read-only', name = 'Read-only' }))
    eq('ask', policy.resolve_mode({ id = 'default', name = 'Default' }))
  end)

  it('evaluates risk, grants, destructive guardrails, and mode-switch prompts uniformly', function()
    local grants = {
      granted = function(_, key)
        return key == 'shell' or key == 'git_discard'
      end,
    }

    eq(
      { action = 'deny', can_grant_session = false },
      policy.evaluate(policy.PRESETS.plan, { risk = 'exec', grant_key = 'shell' }, { grants = grants })
    )
    eq(
      { action = 'ask', can_grant_session = false },
      policy.evaluate(
        policy.PRESETS.plan,
        { risk = 'exec', grant_key = 'ExitPlanMode', requires_choice = true },
        { grants = grants }
      )
    )
    eq(
      { action = 'allow', can_grant_session = false },
      policy.evaluate(policy.PRESETS.ask, { risk = 'exec', grant_key = 'shell' }, { grants = grants })
    )
    eq(
      { action = 'ask', can_grant_session = false },
      policy.evaluate(policy.PRESETS.auto, { risk = 'destructive', grant_key = 'git_discard' }, { grants = grants })
    )
    eq(
      { action = 'ask', can_grant_session = false },
      policy.evaluate(policy.PRESETS.auto, { risk = 'write', grant_key = 'buffer_edit' }, { can_auto_allow = false })
    )
    eq(
      { action = 'ask', can_grant_session = true },
      policy.evaluate(policy.PRESETS.ask, { risk = 'write', grant_key = 'buffer_edit' })
    )
    eq(
      { action = 'ask', can_grant_session = false },
      policy.evaluate(policy.PRESETS.ask, { risk = 'write', grant_key = '' })
    )
  end)

  it('formats an effective policy into a compact summary', function()
    eq('read: allow · write: allow · exec: ask · destructive: ask', policy.format(policy.PRESETS.accept_edits))
  end)
end)
