local SessionHub = require('agent_ui.session.SessionHub')

local eq = assert.are.same

local function store()
  local sessions = {}

  return {
    each = function(callback)
      for _, session in pairs(sessions) do
        callback(session)
      end
    end,
    on = function()
      return function() end
    end,
    EVENT = { event = 'event', close = 'close' },
    add = function(session)
      sessions[session.key] = session
      return session
    end,
    get = function(key)
      return sessions[key]
    end,
    remove = function(key)
      local session = sessions[key]
      sessions[key] = nil
      return session
    end,
    list = function()
      local out = {}
      for _, session in pairs(sessions) do
        out[#out + 1] = session
      end
      return out
    end,
    clear = function()
      for key in pairs(sessions) do
        sessions[key] = nil
      end
    end,
  }
end

describe('agent_ui.session.SessionHub:', function()
  it('keeps its settings, keys and workspaces to itself', function()
    local a, b = SessionHub(store()), SessionHub(store())

    a:configure({ max_depth = 1, max_running = 9 })

    eq({ 1, 9 }, { a.config.max_depth, a.config.max_running })
    eq({ 2, 4 }, { b.config.max_depth, b.config.max_running })
    eq({ 'h1', 'h2', 'h1' }, { a:_new_key(), a:_new_key(), b:_new_key() })
    assert.are_not.equal(a:workspace('/x'), b:workspace('/x'))
    assert.are.equal(a:workspace('/x'), a:workspace('/x'))
  end)

  it('starts from the defaults without sharing them', function()
    local a = SessionHub(store())

    a.config.max_depth = 7

    eq(2, SessionHub(store()).config.max_depth)
    eq(2, SessionHub.DEFAULTS.max_depth)
  end)

  it('reads the running limit from its own settings', function()
    local hub = SessionHub(store())
    local idle = {
      running = function()
        return false
      end,
    }

    eq(true, hub:admit(idle))
    hub:configure({ max_running = 0 })
    eq(false, hub:admit(idle))
  end)

  it('closes children and grandchildren before their lead, leaving unrelated sessions alone', function()
    local closed = {}
    local backing = store()
    local hub = SessionHub(backing)

    local function make_session(key, parent)
      local session = { key = key, parent = parent, dir = '/w' }

      function session:close()
        closed[#closed + 1] = self.key
      end

      return session
    end

    local lead = make_session('h1')
    local child = make_session('h2', 'h1')
    local grandchild = make_session('h3', 'h2')
    local unrelated = make_session('h4')

    backing.add(lead)
    backing.add(child)
    backing.add(grandchild)
    backing.add(unrelated)

    hub:close('h1')

    eq({ 'h3', 'h2', 'h1' }, closed)
    eq({ unrelated }, backing.list())
  end)
end)
