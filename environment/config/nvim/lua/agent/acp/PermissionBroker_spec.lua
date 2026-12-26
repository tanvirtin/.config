local async = require('core.async')
local policy = require('acp.policy')
local PermissionBroker = require('agent.acp.PermissionBroker')

local eq = assert.are.same

describe('agent.acp.PermissionBroker:', function()
  it('sends a permission request and resolves selected decisions', function()
    local sent = {}
    local broker = PermissionBroker(function(msg)
      sent[#sent + 1] = msg
    end)

    local task = async.task(function()
      return broker:request('s1', 'call-1', { title = 'shell' }, { name = 'shell', risk = policy.RISK.exec })
    end)

    eq(true, broker:has_pending())
    eq('session/request_permission', sent[1].method)
    eq('call-1', sent[1].params.toolCall.toolCallId)

    broker:resolve_response(sent[1].id, { outcome = { outcome = 'selected', optionId = 'allow' } })

    local ok, decision = task:pwait(1000)
    eq(true, ok)
    eq('allow', decision)
    eq(false, broker:has_pending())
  end)

  it('reconciles in-flight prompts when a session changes mode', function()
    local sent = {}
    local broker = PermissionBroker(function(msg)
      sent[#sent + 1] = msg
    end)
    local tool = { name = 'buffer_edit', risk = policy.RISK.write }

    local task = async.task(function()
      return broker:request('s1', 'call-2', { title = 'buffer_edit' }, tool)
    end)

    broker:reconcile('s1', { mode = policy.MODE.plan, ceiling = policy.DEFAULT_CEILING })

    local ok, decision = task:pwait(1000)
    eq(true, ok)
    eq('denied', decision)
    eq('$/cancel_request', sent[2].method)
    eq(sent[1].id, sent[2].params.requestId)
    eq(false, broker:has_pending())
  end)

  it('treats malformed outcomes as invalid and non-table results as cancelled', function()
    local sent = {}
    local broker = PermissionBroker(function(msg)
      sent[#sent + 1] = msg
    end)

    local t1 = async.task(function()
      return broker:request('s1', 'c1', { title = 'a' }, { name = 'a', risk = policy.RISK.write })
    end)
    broker:resolve_response(sent[1].id, { outcome = { outcome = 'selected', optionId = 'bogus' } })
    local ok1, d1 = t1:pwait(1000)
    eq(true, ok1)
    eq('invalid', d1)

    local t2 = async.task(function()
      return broker:request('s1', 'c2', { title = 'b' }, { name = 'b', risk = policy.RISK.write })
    end)
    broker:resolve_response(sent[2].id, nil)
    local ok2, d2 = t2:pwait(1000)
    eq(true, ok2)
    eq('cancelled', d2)
  end)
end)
