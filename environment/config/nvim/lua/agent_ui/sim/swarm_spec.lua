local object = require('core.utils.object')
local async = require('agent_ui.async')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local hub = require('agent_ui.session.hub')
local jsonrpc = require('acp.jsonrpc')
local mail = require('agent_ui.types.mail')
local tools = require('nvim_mcp.tools')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local MODES = {
  { name = 'native steering', steering = true },
  { name = 'native steering the agent refuses', steering = true, refuse = true },
  { name = 'tool steering', steering = false },
}

local function wait(predicate)
  vim.wait(1000, predicate, 5)
end

local function settle()
  vim.wait(100, function()
    return false
  end, 10)
end

local function last_text(message)
  local blocks = message.params.prompt

  return blocks[#blocks].text
end

local function sent(world, method)
  return vim.tbl_filter(function(message)
    return message.method == method
  end, world.agent.sent)
end

local function prompts_to(world, session)
  return vim.tbl_filter(function(message)
    return message.params.sessionId == session.id
  end, sent(world, 'session/prompt'))
end

local function world_for(mode)
  local world = { held = {}, steers = {} }

  world.agent = fake_agent.new({
    initialize = function(message)
      return {
        jsonrpc.result(message.id, {
          protocolVersion = 1,
          agentCapabilities = {
            loadSession = true,
            sessionCapabilities = { list = {}, close = {}, resume = {}, delete = {}, systemPrompt = {} },
          },
          _meta = mode.steering and { steering = { supported = true } } or nil,
        }),
      }
    end,
    ['session/prompt'] = function(message)
      world.held[message.params.sessionId] = message

      return {}
    end,
    ['_session/steering'] = function(message)
      world.steers[#world.steers + 1] = message

      return { jsonrpc.result(message.id, { outcome = mode.refuse and 'promptRequired' or 'injected' }) }
    end,
  })

  return world
end

local function finish(world, session)
  local message = world.held[session.id]

  assert(message, 'no turn is held for ' .. session.key)

  world.held[session.id] = nil
  world.agent:push(jsonrpc.result(message.id, { stopReason = 'end_turn' }))
  async.drain()
  wait(function()
    return not session:running()
  end)
end

local function send(session, text, opts)
  local sent_ok = hub.send(session, text, nil, opts)

  async.drain()

  return sent_ok
end

local function call(name, args, caller)
  return tostring(tools.run(name, args or {}, caller))
end

describe('agent_ui.sim swarm:', function()
  local world

  local function use(mode)
    world = world_for(mode)
    hub.config.spawn = function()
      return world.agent
    end
  end

  local function start()
    return hub.start({ dir = '/w' }):wait()
  end

  before_each(function()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
    hub.config.agent = 'claude'
    require('agent_ui.fleet.tools').register()
    require('agent_ui.ui.actions')
  end)

  after_each(function()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
  end)

  describe('steering a running turn', function()
    for _, mode in ipairs(MODES) do
      describe(mode.name .. ':', function()
        before_each(function()
          use(mode)
        end)

        it('sends a steer to the running turn, and the turn carries it', function()
          local me = start()

          send(me, 'go')
          wait(function()
            return #prompts_to(world, me) == 1
          end)

          eq('steered', send(me, 'nudge', { steer = true }).how)

          if mode.steering then
            wait(function()
              return #world.steers == 1
            end)
            eq('nudge', last_text(world.steers[1]))
          else
            assert.is_truthy(call('editor_state', {}, me.key):find('<steer>', 1, true))
            eq(0, #world.steers)
          end

          finish(world, me)
          settle()

          if mode.refuse then
            wait(function()
              return #prompts_to(world, me) == 2
            end)
            eq('nudge', last_text(prompts_to(world, me)[2]))
            finish(world, me)
          else
            eq(1, #prompts_to(world, me))
          end

          settle()
          eq(0, #me:queued())
        end)
      end)
    end

    describe('tool steering, when no tool call comes before the turn ends:', function()
      before_each(function()
        use(MODES[3])
      end)

      it('sends the steer as the next prompt', function()
        local me = start()

        send(me, 'go')
        wait(function()
          return #prompts_to(world, me) == 1
        end)
        send(me, 'nudge', { steer = true })
        finish(world, me)

        wait(function()
          return #prompts_to(world, me) == 2
        end)
        eq('nudge', last_text(prompts_to(world, me)[2]))
      end)
    end)

    describe('tool steering, when the turn is cancelled:', function()
      before_each(function()
        use(MODES[3])
      end)

      it('returns the steer with the queue', function()
        local me = start()

        send(me, 'go')
        wait(function()
          return #prompts_to(world, me) == 1
        end)
        send(me, 'nudge', { steer = true })

        local returned = me:cancel()

        assert.is_truthy(vim.tbl_contains(returned, 'nudge'))
        settle()
        eq(1, #prompts_to(world, me))
      end)
    end)
  end)

  describe('mail between sessions', function()
    for _, mode in ipairs(MODES) do
      describe(mode.name .. ':', function()
        before_each(function()
          use(mode)
        end)

        it('starts a turn on an idle session with the mail', function()
          local me = start()
          local other = start()

          eq(
            { session = other.key, sent = 'started' },
            tools.run('session_message', { session = other.key, text = 'take the picker' }, me.key)
          )
          wait(function()
            return #prompts_to(world, other) == 1
          end)

          local message_parts = mail.parse(last_text(prompts_to(world, other)[1]))
          local from, body = message_parts and message_parts.from, message_parts and message_parts.body

          eq({ me.key, 'take the picker' }, { from, body })
        end)

        it('steers a busy session with the mail, which it takes at its next step', function()
          local me = start()
          local busy = start()

          send(busy, 'work')
          wait(function()
            return #prompts_to(world, busy) == 1
          end)

          eq(
            { session = busy.key, sent = 'steered' },
            tools.run('session_message', { session = busy.key, text = 'I have it' }, me.key)
          )

          if mode.steering then
            wait(function()
              return #world.steers == 1
            end)
            local message_parts = mail.parse(last_text(world.steers[1]))
            local from, body = message_parts and message_parts.from, message_parts and message_parts.body

            eq({ me.key, 'I have it' }, { from, body })
          else
            assert.is_truthy(call('editor_state', {}, busy.key):find(mail.wrap(me.key, 'I have it'), 1, true))
          end

          finish(world, busy)
          settle()

          if mode.refuse then
            wait(function()
              return #prompts_to(world, busy) == 2
            end)
            local from = (mail.parse(last_text(prompts_to(world, busy)[2])) or {}).from

            eq(me.key, from)
          else
            eq(1, #prompts_to(world, busy))
          end
        end)

        it('brings a reply back to the sender as mail', function()
          local me = start()
          local other = start()

          tools.run('session_message', { session = other.key, text = 'ping' }, me.key)
          wait(function()
            return #prompts_to(world, other) == 1
          end)
          finish(world, other)

          eq(
            { session = me.key, sent = 'started' },
            tools.run('session_message', { session = me.key, text = 'pong' }, other.key)
          )
          wait(function()
            return #prompts_to(world, me) == 1
          end)

          local message_parts = mail.parse(last_text(prompts_to(world, me)[1]))
          local from, body = message_parts and message_parts.from, message_parts and message_parts.body

          eq({ other.key, 'pong' }, { from, body })
        end)
      end)
    end
  end)
end)
