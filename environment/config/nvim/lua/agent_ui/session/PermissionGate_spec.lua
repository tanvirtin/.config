local PermissionGate = require('agent_ui.session.PermissionGate')
local async = require('agent_ui.async')
local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')
local permission = require('agent_ui.types.permission')
local PermissionState = require('agent_ui.session.PermissionState')

local eq = assert.are.same

local PARAMS = permission.Request({
  tool = 'Edit',
  id = 't1',
  title = 'Edit a.lua',
  choices = { { kind = 'allow_once', label = 'Yes' }, { kind = 'reject_once', label = 'No' } },
})

describe('agent_ui.session.PermissionGate:', function()
  it('asks approve and answers with the chosen option, recording the decision', function()
    local session = fake.session({
      approve = function()
        return 'allow_once'
      end,
    })
    local gate = PermissionGate(session)
    local answer = gate:request(PARAMS)

    eq('allow_once', answer.result.kind)
    eq({ kind = events.KIND.permission, tool = 'Edit', allowed = true, id = 't1' }, session.emitted[1])
    eq({ events.NOTICE.permissions }, session.notified)
    eq({}, gate:waiting())
  end)

  it('lists what it is waiting on until the answer comes', function()
    local later = async.Future.new()
    local session = fake.session({
      approve = function()
        return later
      end,
    })
    local gate = PermissionGate(session)
    local answer = gate:request(PARAMS)

    eq({ { kind = 'permission', tool = 'Edit', id = 't1', title = 'Edit a.lua' } }, gate:waiting())

    later:set_result('reject_once')
    async.drain()

    eq('reject_once', answer.result.kind)
    eq({}, gate:waiting())
    eq({ events.NOTICE.waiting, events.NOTICE.waiting, events.NOTICE.permissions }, session.notified)
  end)

  it('answers everything open with cancelled, dismissing each prompt', function()
    local dismissed = 0
    local session = fake.session({
      approve = function()
        local later = async.Future.new()
        later.dismiss = function()
          dismissed = dismissed + 1
        end
        return later
      end,
    })
    local gate = PermissionGate(session)
    local first, second = gate:request(PARAMS), gate:request(PARAMS)

    gate:cancel_all()

    eq('cancelled', first.result.kind)
    eq('cancelled', second.result.kind)
    eq(2, dismissed)
    eq({}, gate:waiting())
  end)

  it('dismisses open prompts silently without emitting or answering late resolutions', function()
    local dismissed = 0
    local later
    local session = fake.session({
      approve = function()
        later = async.Future.new()
        later.dismiss = function()
          dismissed = dismissed + 1
          later:set_result('cancelled')
        end
        return later
      end,
    })
    local gate = PermissionGate(session)
    local answer = gate:request(PARAMS)

    gate:dismiss_all()

    eq(1, dismissed)
    eq({}, gate:waiting())
    assert.is_false(answer.done)
    eq({}, session.emitted)
    eq({}, gate:decisions())
  end)

  it('logs each decision with the label of the option picked, and cancellations', function()
    local later = async.Future.new()
    local plan = permission.Request({
      tool = 'ExitPlanMode',
      title = 'Ready to code?',
      choices = {
        permission.Choice({ kind = 'allow_always', label = 'Yes, and use auto mode', option = 'auto' }),
        permission.Choice({ kind = 'allow_always', label = 'Yes, and bypass permissions', option = 'bypass' }),
      },
    })
    local answers = { permission.Decision({ kind = 'allow_always', option = 'bypass' }), later }
    local session = fake.session({
      approve = function()
        return table.remove(answers, 1)
      end,
    })
    local gate = PermissionGate(session)

    gate:request(plan)
    gate:request(PARAMS)
    gate:cancel_all()

    eq(
      {
        { 'ExitPlanMode', 'allow_always', 'Yes, and bypass permissions' },
        { 'Edit', 'cancelled', nil },
      },
      vim.tbl_map(function(entry)
        return { entry.tool, entry.kind, entry.label }
      end, gate:decisions())
    )
  end)

  it('hands the policy its grants, and revokes one, saying so', function()
    local seen
    local session = fake.session({
      approve = function(request)
        seen = request.grants
        request.grants:grant('mcp__nvim__lua')
        return 'allow_once'
      end,
    })
    local gate = PermissionGate(session)

    gate:request(PARAMS)

    eq(gate.state, seen)
    eq(
      { 'mcp__nvim__lua' },
      vim.tbl_map(function(grant)
        return grant.tool
      end, gate:grants())
    )

    session.notified = {}
    assert.is_true(gate:revoke('mcp__nvim__lua'))
    assert.is_false(gate:revoke('mcp__nvim__lua'))
    eq({}, gate:grants())
    eq({ events.NOTICE.permissions }, session.notified)
  end)

  it('records allow_always when a deferred session grant is approved', function()
    local session = fake.session({
      approve = function(request)
        request.defer_grant('mcp__nvim__lua')
        return 'allow_once'
      end,
    })
    local gate = PermissionGate(session)

    local decision = gate:request(PARAMS).result

    eq('allow_once', decision.kind)
    eq('allow_always', gate:decisions()[1].kind)
    eq(nil, gate:decisions()[1].label)
    assert.is_true(gate.state:granted('mcp__nvim__lua'))
  end)

  it('rejects when approve fails', function()
    local session = fake.session({
      approve = function()
        error('boom')
      end,
    })

    eq('reject_once', PermissionGate(session):request(PARAMS).result.kind)
  end)

  it('keeps the permission state it is given', function()
    local state = PermissionState()
    local gate = PermissionGate(fake.session(), state)

    eq(state, gate.state)
  end)

  it('shares grants with every gate built on the same permission state', function()
    local state = PermissionState()
    local first = PermissionGate(fake.session(), state)
    local second = PermissionGate(fake.session(), state)

    first.state:grant('mcp__nvim__lua')

    assert.is_true(second.state:granted('mcp__nvim__lua'))
  end)

  it('builds its own permission state when none is given, not sharing grants', function()
    local first = PermissionGate(fake.session())
    local second = PermissionGate(fake.session())

    first.state:grant('mcp__nvim__lua')

    assert.is_false(second.state:granted('mcp__nvim__lua'))
    assert.is_true(first.state ~= second.state)
  end)
end)
