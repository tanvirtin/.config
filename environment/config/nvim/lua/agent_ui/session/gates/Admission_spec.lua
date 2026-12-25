local Admission = require('agent_ui.session.gates.Admission')

local eq = assert.are.same

local function fake_session(name, state, queued, since)
  local session = { name = name, drained = false }

  function session:running()
    return state == 'running'
  end

  function session:idle()
    return state == 'idle'
  end

  session.prompts = {
    size = function()
      return queued or 0
    end,
    since = function()
      return since or math.huge
    end,
    drain = function()
      session.drained = true
      state = 'running'
    end,
  }

  return session
end

local function fake_store(sessions)
  return {
    each = function(fn)
      for _, session in ipairs(sessions) do
        fn(session)
      end
    end,
    on = function()
      return function() end
    end,
    EVENT = { event = 'event', close = 'close' },
  }
end

local function admission(sessions, limit)
  return Admission({
    store = fake_store(sessions),
    limit = function()
      return limit
    end,
  })
end

describe('agent_ui.session.Admission:', function()
  it('admits unrelated endpoints and lends only the blocked inference slot on a permission ask', function()
    local busy = fake_session('local', 'running')
    local next_local = fake_session('local', 'idle', 1, 1)
    local other = fake_session('other', 'idle', 1, 2)
    local store = fake_store({ busy, next_local, other })
    local listeners = {}
    local function subscribe(name, fn)
      listeners[name] = fn
      return function()
        listeners[name] = nil
      end
    end
    store.on = subscribe
    local admission_pool = Admission({
      store = store,
      limit = function()
        return 3
      end,
      pool_of = function(session)
        return session.name
      end,
      pool_limit = function()
        return 1
      end,
    }):register_events()
    admission_pool:release()
    eq(false, next_local.drained)
    eq(true, other.drained)
    local function get_waiting()
      return { { kind = 'permission' } }
    end
    busy.waiting = get_waiting
    listeners.event(busy, { kind = 'waiting' })
    assert.is_true(vim.wait(500, function()
      return next_local.drained
    end))
    eq(3, admission_pool:running())
    admission_pool:cleanup()
    eq({}, listeners)
  end)

  it('counts the sessions with a turn running', function()
    local a = admission({ fake_session('a', 'running'), fake_session('b', 'idle'), fake_session('c', 'running') }, 4)

    eq(2, a:running())
  end)

  it('lends the slot of a lead that only waits to its own members, until its hold lapses', function()
    local Timer = require('core.Timer')
    local lead = fake_session('lead', 'running')
    local member = fake_session('member', 'idle', 1, 1)
    local grandchild = fake_session('grandchild', 'idle', 1, 2)
    local stranger = fake_session('stranger', 'idle', 1, 0)
    local a = admission({ lead, member, grandchild, stranger }, 1)

    lead.key, member.key, grandchild.key = 'h1', 'h2', 'h3'
    member.parent, grandchild.parent = 'h1', 'h2'
    lead.awaiting_until = Timer.now() + 1000

    eq(1, a:running())
    eq(0, a:running(member))
    eq(1, a:running(stranger))

    a:release()

    eq(false, stranger.drained)
    eq(true, member.drained)
    eq(false, grandchild.drained)

    lead.awaiting_until = Timer.now() - 1

    eq(2, a:running(member))
  end)

  it('lets a running session carry on, and admits others only below the limit', function()
    local busy = fake_session('busy', 'running')
    local idle = fake_session('idle', 'idle')
    local a = admission({ busy }, 1)

    eq(true, a:allows(busy))
    eq(false, a:allows(idle))
    eq(true, admission({ busy }, 2):allows(idle))
  end)

  it('reads the limit when asked, so a changed setting applies', function()
    local limit = 1
    local busy = fake_session('busy', 'running')
    local a = Admission({
      store = fake_store({ busy }),
      limit = function()
        return limit
      end,
    })
    local idle = fake_session('idle', 'idle')

    eq(false, a:allows(idle))
    limit = 3
    eq(true, a:allows(idle))
  end)

  it('lists idle sessions with queued prompts, the longest waiting first', function()
    local late = fake_session('late', 'idle', 1, 20)
    local early = fake_session('early', 'idle', 2, 10)
    local nothing = fake_session('nothing', 'idle', 0)
    local a = admission({ late, nothing, early, fake_session('busy', 'running', 1, 5) }, 4)

    eq(
      { 'early', 'late' },
      vim.tbl_map(function(session)
        return session.name
      end, a:waiting())
    )
  end)

  it('releases waiting sessions one by one until the limit is reached', function()
    local first = fake_session('first', 'idle', 1, 1)
    local second = fake_session('second', 'idle', 1, 2)
    local third = fake_session('third', 'idle', 1, 3)

    admission({ third, first, second }, 2):release()

    eq({ true, true, false }, { first.drained, second.drained, third.drained })
  end)

  it('supports ref-counted lease handles that lend a lead slot until every lease is released', function()
    local lead = fake_session('lead', 'running')
    local member = fake_session('member', 'idle', 1, 1)
    local a = admission({ lead, member }, 1)

    lead.key, member.key, member.parent = 'h1', 'h2', 'h1'
    eq(1, a:running(member))

    local release_one = a:reserve_lease(lead)
    local release_two = a:reserve_lease(lead)
    eq(0, a:running(member))

    release_one()
    release_one()
    eq(0, a:running(member))

    release_two()
    eq(1, a:running(member))
  end)
end)
