local agent = require('agent_ui.agent')
local async = require('agent_ui.async')
local content = require('agent_ui.types.content')
local capabilities = require('agent_ui.types.capabilities')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('agent_ui.servers.acp.jsonrpc')

local eq = assert.are.same

local METHODS = {
  'capabilities',
  'new_session',
  'load_session',
  'fork_session',
  'list_sessions',
  'close_session',
  'delete_session',
  'prompt',
  'steer',
  'cancel',
  'set_option',
  'use_model',
  'attach',
  'detach',
  'close',
}

local function missing(candidate)
  local out = {}

  for _, name in ipairs(METHODS) do
    if type(candidate) ~= 'table' or type(candidate[name]) ~= 'function' then out[#out + 1] = name end
  end

  return out
end

local function run(fn)
  return async.run(fn):wait()
end

local SERVERS = {
  {
    name = 'fake',
    connect = function()
      return require('agent_ui.servers.fake').connect(nil, '/w')
    end,
  },
  {
    name = 'acp',
    connect = function()
      local fake = fake_agent.new({
        initialize = function(message)
          return {
            jsonrpc.result(message.id, {
              protocolVersion = 1,
              agentCapabilities = { loadSession = true, sessionCapabilities = { list = {} } },
              _meta = { steering = { supported = true } },
            }),
          }
        end,
        ['_session/steering'] = function(message)
          return { jsonrpc.result(message.id, { outcome = 'injected' }) }
        end,
        ['session/load'] = function(message)
          return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'no stored session missing') }
        end,
      })

      fake.stored = { { sessionId = 'old', cwd = '/w', title = 'yesterday' } }

      return run(function()
        return require('agent_ui.servers.acp').connect(agent.Agent('t', { command = 'agent' }), '/w', {
          spawn = function()
            return fake
          end,
        })
      end)
    end,
  },
}

for _, server in ipairs(SERVERS) do
  describe('agent_ui.connection, ' .. server.name .. ' server:', function()
    local conn

    before_each(function()
      conn = server.connect()
    end)

    it('implements every method of the interface', function()
      eq({}, missing(conn))
      eq(false, conn.closed)
    end)

    it('describes what it can do as a capability record', function()
      local record = conn:capabilities()

      eq(#capabilities.NAMES, vim.tbl_count(record))

      for _, name in ipairs(capabilities.NAMES) do
        eq('boolean', type(record[name]))
      end
    end)

    it('opens a session and answers a prompt with events, then a stop reason', function()
      local seen = {}

      local reason = run(function()
        local opened = conn:new_session({ cwd = '/w' })

        eq('string', type(opened.id))
        conn:attach(opened.id, {
          event = function(event)
            seen[#seen + 1] = event.kind
          end,
        })

        return conn:prompt(opened.id, content.prompt('hi'))
      end)

      eq('end_turn', reason)
      eq('message', seen[#seen])
    end)

    it('lists stored sessions by id', function()
      local listed = run(function()
        conn:new_session({ cwd = '/w' })

        return conn:list_sessions('/w')
      end)

      assert.is_true(#listed > 0)

      for _, stored in ipairs(listed) do
        eq('string', type(stored.id))
      end
    end)

    it('reports a failure as a value, never by raising', function()
      local loaded, err = run(function()
        return conn:load_session('missing', { cwd = '/w' })
      end)

      eq(nil, loaded)
      assert.is_truthy(tostring(err):find('missing', 1, true))
    end)

    it('says whether a running turn took a steer, when it can steer', function()
      eq(true, conn:capabilities().steer)

      local taken = run(function()
        local opened = conn:new_session({ cwd = '/w' })

        return conn:steer(opened.id, content.prompt('turn left'))
      end)

      eq(true, taken)
    end)
  end)
end
