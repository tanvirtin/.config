local agent = require('agent_ui.agents')
local SessionHub = require('agent_ui.session.SessionHub')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('acp.jsonrpc')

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

  it('disposes a child whose parent closed while session/new was in flight', function()
    local hub = SessionHub(store())
    local held, child
    hub:configure({
      agent = 'native',
      spawn = function()
        if not child then
          child = fake_agent.new({
            ['session/new'] = function(message)
              held = message
              return {}
            end,
          })
          return fake_agent.new({})
        end
        return child
      end,
    })
    local parent = hub:start({ dir = '/w', read_only = true }):wait()
    local task = hub:start({ parent = parent.key })
    assert.is_true(vim.wait(500, function()
      return held ~= nil
    end))
    hub:close(parent.key)
    child:push(jsonrpc.result(held.id, { sessionId = 'late' }))
    local session, err = task:wait()
    eq(nil, session)
    assert.matches('closed', err)
    eq(true, child.closed)
    eq({}, hub:sessions())
    local stale, reason = hub:start({ parent = parent.key }):wait()
    eq(nil, stale)
    assert.matches('closed', reason)
    hub:shutdown()
  end)

  it('clears throwing connections and bounds unclaimed startup errors', function()
    local hub = SessionHub(store())
    hub:configure({
      agent = 'native',
      spawn = function()
        error('failed spawn')
      end,
    })
    local task = hub:start({ dir = '/w' })
    local session, err = task:wait()
    eq(nil, session)
    assert.matches('failed spawn', err)
    assert.matches('failed spawn', (hub:starting(task.key) or {}).state)
    eq({}, hub:workspace('/w')._connections)
    for i = 1, 257 do
      hub:start({ agent = 'missing', label = tostring(i) }):wait()
    end
    eq(nil, (hub:starting(task.key) or {}).state)
    local startup = hub:starting('h258', true)
    local failure, item = startup and startup.state, startup and startup.item
    assert.matches('unknown agent', failure)
    eq('257', item)
    eq(nil, (hub:starting('h258') or {}).state)
    hub:shutdown()
  end)

  it('counts a live model switch against the destination endpoint', function()
    local hub = SessionHub(store())
    hub:configure({
      agent = 'native',
      spawn = function()
        return fake_agent.new({})
      end,
    })
    local first = hub:start({ dir = '/w' }):wait()
    local second = hub:start({ dir = '/w' }):wait()
    local profile = agent.Agent('local-worker', {
      server = 'native',
      model = 'llama-cpp/base',
      meta = { base_url = 'http://localhost:7788/v1' },
      env = { OLLAMA_BASE_URL = 'http://localhost:9911/v1' },
    })
    first.agent, second.agent = profile, profile
    first:configure({ { id = 'model', current = 'ollama/foo', choices = { { value = 'ollama/foo' } } } })
    second:configure({ { id = 'model', current = 'base', choices = { { value = 'base' } } } })
    first:transition('running')
    eq(true, hub:admit(second))
    eq('http://localhost:7788/v1', second.endpoint_pool)
    second:configure({ { id = 'model', current = 'ollama/bar', choices = { { value = 'ollama/bar' } } } })
    eq(false, hub:admit(second))
    eq('http://localhost:9911/v1', second.endpoint_pool)
    first:transition('idle')
    hub:shutdown()
  end)

  it('shares capacity by native endpoint with an independent global limit', function()
    local hub = SessionHub(store())
    local native = agent.get('native')
    local original = native.meta
    native.meta = { provider = 'llama-cpp', base_url = 'http://localhost:7777/v1/' }
    hub:configure({
      agent = 'native',
      spawn = function()
        return fake_agent.new({})
      end,
    })
    local lead = hub:start({ dir = '/w' }):wait()
    local child = hub:start({ dir = '/w', parent = lead.key }):wait()
    native.meta = original
    eq('http://localhost:7777/v1', lead.endpoint_pool)
    eq(lead.endpoint_pool, child.endpoint_pool)
    lead:transition('running')
    eq(false, hub:admit(child))
    hub:configure({ local_max_running = 2 })
    eq(true, hub:admit(child))
    hub:configure({ max_running = 1 })
    eq(false, hub:admit(child))
    lead:transition('idle')
    hub:shutdown()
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

  it('fails to start and keeps nothing in the store when the requested model is rejected', function()
    local backing = store()
    local hub = SessionHub(backing)
    local spawned = {}

    hub:configure({
      agent = 'claude',
      spawn = function()
        local fake = fake_agent.new({
          ['session/set_config_option'] = function(message)
            return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
          end,
          ['session/set_model'] = function(message)
            return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
          end,
        })

        spawned[#spawned + 1] = fake

        return fake
      end,
    })

    local task = hub:start({ dir = '/w', model = 'missing' })
    local session, err = task:wait()

    eq(nil, session)
    eq('could not use model missing: unknown model', err)
    eq('could not use model missing: unknown model', (hub:starting(task.key) or {}).state)
    eq({}, backing.list())
    eq({ sessionId = 's1' }, spawned[1]:sent_method('session/close').params)
    eq(nil, spawned[1].closed)

    hub:shutdown()
  end)

  it('starts a session with a warning when the default model is rejected', function()
    local backing = store()
    local hub = SessionHub(backing)
    local claude = agent.get('claude')
    local previous_model = claude.model
    local spawned = {}
    local warned = {}
    local notify = vim.notify

    claude.model = 'test-model'

    hub:configure({
      agent = 'claude',
      spawn = function()
        local fake = fake_agent.new({
          ['session/set_config_option'] = function(message)
            return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
          end,
          ['session/set_model'] = function(message)
            return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
          end,
        })

        spawned[#spawned + 1] = fake

        return fake
      end,
    })

    vim.notify = function(message)
      warned[#warned + 1] = message
    end

    local task = hub:start({ dir = '/w' })
    local session = task:wait()

    vim.wait(500, function()
      return #warned > 0
    end)
    vim.notify = notify
    claude.model = previous_model

    assert.is_truthy(session)
    eq({ session }, backing.list())
    eq(nil, (hub:starting(task.key) or {}).state)
    assert.is_truthy(table.concat(warned, '\n'):find('could not use model test-model', 1, true))

    hub:shutdown()
  end)
end)
