local object = require('core.utils.object')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local hub = require('agent_ui.session.hub')
local jsonrpc = require('acp.jsonrpc')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)
local spawned

local function use_fakes(script)
  spawned = {}
  hub.config.spawn = function(a, dir)
    local fake = fake_agent.new(script)
    spawned[#spawned + 1] = { agent = a.name, dir = dir, fake = fake }
    return fake
  end
end

describe('agent_ui.session.hub:', function()
  before_each(function()
    async.drain()
    hub.shutdown()
    agent.load('/nonexistent')
    hub.config = object.deep_copy(defaults)
    use_fakes()
  end)

  after_each(function()
    async.drain()
    hub.shutdown()
    agent.load('/nonexistent')
    hub.config = object.deep_copy(defaults)
  end)

  it('hands each session this editor as the nvim MCP server, naming the session', function()
    local session = hub.start({ dir = '/w' }):wait()
    local server = spawned[1].fake:sent_method('session/new').params.mcpServers[1]

    eq('nvim_' .. session.key, server.name)
    eq(vim.v.progpath, server.command)
    assert.is_truthy(server.args[5]:find('nvim_mcp/run.lua', 1, true))
    eq({ { name = 'AGENT_SESSION', value = session.key } }, server.env)
  end)

  it('gives every session its own editor server, so a shared agent cannot mix up callers', function()
    local first = hub.start({ dir = '/w' }):wait()
    local second = hub.start({ dir = '/w' }):wait()
    local names = {}

    for _, entry in ipairs(spawned) do
      for _, message in ipairs(entry.fake.sent) do
        if message.method == 'session/new' then names[#names + 1] = message.params.mcpServers[1].name end
      end
    end

    eq({ 'nvim_' .. first.key, 'nvim_' .. second.key }, names)
  end)

  it('keeps one workspace per directory', function()
    local a = hub.start({ dir = '/a' }):wait()
    local b = hub.start({ dir = '/b' }):wait()
    local a2 = hub.start({ dir = '/a' }):wait()

    eq(2, #spawned)
    eq({ a, a2 }, hub.sessions('/a'))
    eq({ b }, hub.sessions('/b'))
    eq({ a, b, a2 }, hub.sessions())
  end)

  it('scopes to the current tab\'s directory by default', function()
    local session = hub.start():wait()

    eq(vim.fs.normalize(vim.fn.getcwd(-1, 0)), session.dir)
  end)

  it('lets sessions start sessions, up to max_depth', function()
    hub.config.max_depth = 1

    local root = hub.start({ dir = '/w' }):wait()
    local child = hub.start({ parent = root.key }):wait()

    eq(1, child.depth)
    eq(root.key, child.parent)
    eq('/w', child.dir)

    local nested, err = hub.start({ parent = child.key }):wait()

    eq(nil, nested)
    assert.is_truthy(tostring(err):find('nest 1 deep', 1, true))
  end)

  it('refuses a turn beyond max_running', function()
    use_fakes({
      ['session/prompt'] = function()
        return {}
      end,
    })
    hub.config.max_running = 1

    local one = hub.start({ dir = '/w' }):wait()
    local two = hub.start({ dir = '/w' }):wait()

    hub.prompt(one, 'long')

    local task, err = hub.prompt(two, 'hi')

    eq(nil, task)
    assert.is_truthy(tostring(err):find('max_running', 1, true))
    eq(1, hub.running())
  end)

  it('holds a message sent beyond max_running, and starts it when a turn ends, oldest first', function()
    local prompts = {}

    use_fakes({
      ['session/prompt'] = function(message)
        prompts[#prompts + 1] = { id = message.id, text = message.params.prompt[#message.params.prompt].text }
        return {}
      end,
    })
    hub.config.max_running = 1

    local one = hub.start({ dir = '/w' }):wait()
    local two = hub.start({ dir = '/w' }):wait()
    local three = hub.start({ dir = '/w' }):wait()

    eq('started', hub.send(one, 'first').how)
    eq('queued', hub.send(two, 'second').how)
    eq('queued', hub.send(three, 'third').how)

    vim.wait(500, function()
      return #prompts == 1
    end)

    eq({ 'second' }, two:queued())
    eq(1, hub.running())
    eq(1, #prompts)

    spawned[1].fake:push(jsonrpc.result(prompts[1].id, { stopReason = 'end_turn' }))
    vim.wait(500, function()
      return #prompts == 2
    end)

    eq('second', prompts[2].text)
    eq({}, two:queued())
    eq({ 'third' }, three:queued())
    eq(1, hub.running())

    spawned[1].fake:push(jsonrpc.result(prompts[2].id, { stopReason = 'end_turn' }))
    vim.wait(500, function()
      return #prompts == 3
    end)

    eq('third', prompts[3].text)
  end)

  it('starts a held message when a running session closes', function()
    local prompts = 0

    use_fakes({
      ['session/prompt'] = function()
        prompts = prompts + 1
        return {}
      end,
    })
    hub.config.max_running = 1

    local one = hub.start({ dir = '/w' }):wait()
    local two = hub.start({ dir = '/w' }):wait()

    hub.send(one, 'first')
    hub.send(two, 'second')
    hub.close(one.key)
    vim.wait(500, function()
      return prompts == 2
    end)

    eq(2, prompts)
    eq(true, two:running())
  end)

  it('gives a live session the title the agent stored for it when listing', function()
    local session = hub.start({ dir = '/w' }):wait()

    spawned[1].fake.stored = { { sessionId = session.id, title = 'Counting from 1 to 400' } }

    local listed = hub.list('/w'):wait()

    eq('Counting from 1 to 400', session.title)
    eq('Counting from 1 to 400', listed[1].title)
    eq(1, #listed)
  end)

  it('fires User AgentEvent for every event', function()
    local seen = {}
    local id = vim.api.nvim_create_autocmd('User', {
      pattern = 'AgentEvent',
      callback = function(args)
        seen[#seen + 1] = args.data.kind
      end,
    })

    local session = hub.start({ dir = '/w' }):wait()

    hub.prompt(session, 'hi'):wait()
    vim.api.nvim_del_autocmd(id)

    eq({ 'prompt', 'message', 'stop' }, seen)
  end)

  it('follows the agent\'s policy for exec tools unless configured', function()
    use_fakes({
      ['session/prompt'] = function(message, fake)
        fake.prompt_id = message.id
        return { fake_agent.permission('s1', 'mcp__nvim__lua') }
      end,
      reply = function(message, fake)
        if message.id ~= 'perm-1' then return {} end
        return { jsonrpc.result(fake.prompt_id, { stopReason = 'end_turn' }) }
      end,
    })

    local session = hub.start({ dir = '/w' }):wait()
    hub.prompt(session, 'hi'):wait()
    eq('reject', spawned[1].fake:selected())

    hub.config.auto_allow = true

    local permissive = hub.start({ dir = '/other' }):wait()
    hub.prompt(permissive, 'hi'):wait()
    eq('allow', spawned[2].fake:selected())
  end)

  it('only classifies member shell commands as read-only when explicitly enabled', function()
    local lead = hub.start({ dir = '/w' }):wait()
    local member = hub.start({ parent = lead.key }):wait()
    local request = { tool = 'shell', input = { command = 'pwd' } }

    eq('reject_once', member.approve(request).kind)
    hub.config.allow_read_only_shell = true
    local opted = hub.start({ parent = lead.key }):wait()
    eq('allow_once', opted.approve(request).kind)
    eq('reject_once', lead.approve(request).kind)
  end)

  it('requires explicit auto approval and an unbroken exec grant to run member code without asking', function()
    use_fakes({
      ['session/prompt'] = function(message, fake)
        fake.prompt_id = message.id
        return { fake_agent.permission('s1', 'mcp__nvim__lua') }
      end,
      reply = function(message, fake)
        if message.id ~= 'perm-1' then return {} end
        return { jsonrpc.result(fake.prompt_id, { stopReason = 'end_turn' }) }
      end,
    })

    local lead = hub.start({ dir = '/w' }):wait()
    local strict = hub.start({ parent = lead.key, allow_exec = true }):wait()
    hub.prompt(strict, 'hi'):wait()
    eq('reject', spawned[2].fake:selected())

    hub.config.auto_allow = true
    local held = hub.start({ parent = lead.key }):wait()
    local granted = hub.start({ parent = lead.key, allow_exec = true }):wait()
    local nested = hub.start({ parent = held.key, allow_exec = true }):wait()

    for _, member in ipairs({ held, granted, nested }) do
      hub.prompt(member, 'hi'):wait()
    end

    eq({ false, true, false }, { held.allow_exec, granted.allow_exec, nested.allow_exec })
    eq(
      { 'reject', 'allow', 'reject' },
      { spawned[3].fake:selected(), spawned[4].fake:selected(), spawned[5].fake:selected() }
    )
  end)

  it('reports an unknown agent', function()
    eq({ nil, 'unknown agent: nope' }, { hub.start({ agent = 'nope' }):wait() })
  end)

  it('lists and loads a directory\'s stored sessions', function()
    local live = hub.start({ dir = '/w' }):wait()
    local fake = spawned[1].fake

    fake.stored = { { sessionId = 'old', cwd = '/w', title = 'yesterday' } }
    fake.histories.old = { { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'hi' } } }

    local items = hub.list('/w'):wait()

    eq({ live.id, 'old' }, { items[1].id, items[2].id })

    local loaded = hub.load({ dir = '/w', id = 'old', title = 'yesterday' }):wait()

    eq('yesterday', loaded.title)
    eq(loaded, hub.session(loaded.key))
    eq(loaded, hub.load({ dir = '/w', id = 'old' }):wait())
  end)

  it('shares a cold load until history arrives and allows retry after failure', function()
    local held, init = {}, {}
    use_fakes({ initialize = fake_agent.defer(init), ['session/load'] = fake_agent.defer(held) })
    local opts = { dir = '/w', id = 'old' }
    local first = hub.load(opts)
    local second = hub.load(opts)
    async.drain()
    local fake = spawned[1].fake
    fake:push(jsonrpc.result(init[1], { protocolVersion = 1, agentCapabilities = { loadSession = true } }))
    async.drain()
    eq(1, #held)
    local late = hub.load(opts)
    async.drain()
    assert.is_falsy(late.done)
    fake:push(jsonrpc.error(held[1], jsonrpc.INTERNAL_ERROR, 'load refused'))
    async.drain()
    assert.is_truthy(first.err)
    eq(first.err, second.err)
    eq(first.err, late.err)

    local retry = hub.load(opts)
    local concurrent = hub.load(opts)
    async.drain()
    eq(2, #held)
    fake:push(fake_agent.chunk('old', 'once'), jsonrpc.result(held[2], {}))
    local session = retry:wait()
    assert.is_true(session == concurrent:wait())
    eq(1, #session.history)
    eq(session, hub.load(opts):wait())
    eq(2, fake:count('session/load'))
  end)

  it('keeps matching session ids separate across agents', function()
    local first = hub.load({ dir = '/w', id = 'old' }):wait()
    local other = hub.load({ dir = '/w', id = 'old', agent = 'opencode' }):wait()
    assert.are_not.equal(first, other)
    eq('opencode', other.agent.name)
  end)

  it('hands over a stored session before its history arrives, holding prompts until it has', function()
    hub.start({ dir = '/w' }):wait()

    local fake = spawned[1].fake
    local seen

    fake.histories.old = { { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'hi' } } }

    local loaded = hub
      .load({
        dir = '/w',
        id = 'old',
        on_session = function(session)
          seen = { state = session.state, events = #session.history, live = hub.session(session.key) == session }
          eq('queued', hub.send(session, 'next').how)
        end,
      })
      :wait()

    eq({ state = 'loading', events = 0, live = true }, seen)
    eq('idle', loaded.state)
    eq('hi', loaded.history[1].text)

    vim.wait(100, function()
      return fake:sent_method('session/prompt') ~= nil
    end)

    eq('old', fake:sent_method('session/prompt').params.sessionId)
  end)

  it('lists, loads and deletes through the configured default agent, one process per session', function()
    local stored = { { sessionId = 'old', cwd = '/w', title = 'yesterday' } }
    local histories = { old = { { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'hi' } } } }
    local spawn = hub.config.spawn

    hub.config.agent = 'opencode'
    hub.config.spawn = function(a, dir)
      local fake = spawn(a, dir)

      fake.stored, fake.histories = stored, histories

      return fake
    end

    local live = hub.start({ dir = '/w' }):wait()

    eq('opencode', spawned[1].agent)

    local items = hub.list('/w'):wait()

    eq({ live.id, 'old' }, { items[1].id, items[2].id })

    local loaded = hub.load({ dir = '/w', id = 'old', title = 'yesterday' }):wait()

    eq('yesterday', loaded.title)
    assert.are_not.equal(live.connection, loaded.connection)

    hub.delete({ dir = '/w', id = 'old' }):wait()

    local deleted

    for _, entry in ipairs(spawned) do
      deleted = deleted or entry.fake:sent_method('session/delete')
    end

    eq('old', deleted.params.sessionId)
    assert.is_nil(spawned[1].fake:sent_method('session/delete'))
  end)

  it('falls back to the exported default agent when none is configured', function()
    local previous = agent.default_name

    agent.default_name = 'opencode'

    hub.start({ dir = '/w' }):wait()

    agent.default_name = previous

    eq('opencode', spawned[1].agent)
  end)

  it('closes a session and forgets it', function()
    local session = hub.start({ dir = '/w' }):wait()

    hub.close(session.key)
    async.drain()

    eq(nil, hub.session(session.key))
    eq({}, hub.sessions())
    eq('closed', session.state)
  end)

  it('closing a lead closes its children and grandchildren, leaving unrelated sessions running', function()
    local lead = hub.start({ dir = '/w' }):wait()
    local child = hub.start({ parent = lead.key }):wait()
    local grandchild = hub.start({ parent = child.key }):wait()
    local unrelated = hub.start({ dir = '/w' }):wait()

    hub.close(lead.key)
    async.drain()

    eq('closed', grandchild.state)
    eq('closed', child.state)
    eq('closed', lead.state)
    eq(nil, hub.session(grandchild.key))
    eq(nil, hub.session(child.key))
    eq(nil, hub.session(lead.key))
    eq({ unrelated }, hub.sessions())
    eq('idle', unrelated.state)
  end)

  it('mails the parent when a child agent restarts', function()
    hub.config.agent = 'opencode'

    local root = hub.start({ dir = '/w' }):wait()
    local child = hub.start({ dir = '/w', parent = root.key }):wait()

    spawned[2].fake:exit(1)

    local function told()
      for _, event in ipairs(root.history) do
        if event.kind == 'prompt' and event.text:find('restarting', 1, true) then return event end
      end
    end

    vim.wait(3000, function()
      return told() ~= nil
    end)

    local mail = told()

    assert.is_truthy(mail, 'the parent never heard about the restart')
    assert.is_truthy(mail.text:find('<mail from="' .. child.key .. '">', 1, true))
    vim.wait(3000, function()
      return child.state == 'idle'
    end)
    eq('idle', child.state)
  end)
end)
