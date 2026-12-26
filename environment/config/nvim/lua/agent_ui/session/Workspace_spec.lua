local object = require('core.utils.object')
local Workspace = require('agent_ui.session.Workspace')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local events = require('agent_ui.types.events')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('acp.jsonrpc')
local paused_turn = require('acp.paused_turn')

local eq = assert.are.same

local function run(fn)
  return async.run(fn):wait()
end

local claude = agent.Agent(
  'claude',
  { command = 'claude-agent-acp', system = 'be brief', model = 'claude-sonnet-5-5', fork_at_message = true }
)

local function workspace(script, opts)
  local spawned = {}
  local ws = Workspace(
    '/w',
    object.extend({
      spawn = function(a, dir)
        local fake = fake_agent.new(script)
        spawned[#spawned + 1] = { agent = a.name, dir = dir, fake = fake }
        return fake
      end,
      servers = function(_, key)
        return {
          { name = 'nvim', command = 'nvim', args = {}, env = { { name = 'AGENT_SESSION', value = key } } },
        }
      end,
    }, opts or {})
  )

  return { workspace = ws, spawned = spawned }
end

local function history_kinds(session)
  return vim.tbl_map(function(event)
    return event.kind
  end, session.history)
end

local function wait_for(condition)
  vim.wait(3000, condition)
end

describe('agent_ui.session.Workspace:', function()
  for _, method in ipairs({ 'session/new', 'session/load' }) do
    it('releases the dedicated process after a failed ' .. method, function()
      local fixture = workspace({
        [method] = function(message)
          return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'failed') }
        end,
      })
      local ws, spawned = fixture.workspace, fixture.spawned
      local dedicated = agent.Agent('opencode', { command = 'opencode', per_session = true })
      local result = run(function()
        if method == 'session/new' then return { ws:new_session(dedicated, { key = 'h1' }) } end
        return { ws:load_session(dedicated, 'stored', { key = 'h1' }) }
      end)

      assert.is_nil(result[1])
      assert.is_truthy(result[2])
      assert.is_true(spawned[1].fake.closed)
      eq({}, ws._connections)
      eq({}, ws._slots)
      eq({}, ws.sessions)
    end)
  end

  it('detaches a failed load without closing a shared connection', function()
    local fixture = workspace({
      ['session/load'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'failed') }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned
    local live = run(function()
      return ws:new_session(claude, { key = 'h1' })
    end)

    run(function()
      ws:load_session(claude, 'stored', { key = 'h2' })
    end)

    eq(nil, live.connection._channels.stored.listener)
    assert.is_truthy(live.connection._channels[live.id].listener)
    eq(nil, spawned[1].fake.closed)
    eq(live, ws.sessions.h1)
    ws:close()
  end)

  it('runs every session of an agent on one process', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    local both = run(function()
      return { ws:new_session(claude, { key = 'h1' }), ws:new_session(claude, { key = 'h2' }) }
    end)
    local one, two = both[1], both[2]

    local fake = spawned[1].fake

    eq(1, #spawned)
    eq('/w', spawned[1].dir)
    eq(1, fake:count('initialize'))
    eq(2, fake:count('session/new'))
    eq({ 's1', 's2' }, { one.id, two.id })
    eq(one.connection, two.connection)
    eq(ws.sessions.h2, two)
  end)

  it('runs each session of a per-session agent on its own process, so it sees only its own editor server', function()
    local opencode = agent.Agent('opencode', { command = 'opencode', args = { 'acp' }, per_session = true })
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    local both = run(function()
      return { ws:new_session(opencode, { key = 'h2' }), ws:new_session(opencode, { key = 'h3' }) }
    end)

    eq(2, #spawned)
    eq(1, spawned[1].fake:count('session/new'))
    eq(1, spawned[2].fake:count('session/new'))
    assert.are_not.equal(both[1].connection, both[2].connection)

    local closed = false
    local close = both[1].connection.close

    both[1].connection.close = function(self)
      closed = true
      return close(self)
    end

    ws:forget('h2')

    eq(true, closed)
    eq(nil, ws._connections['opencode:h2'])
    assert.is_truthy(ws._connections['opencode:h3'])
  end)

  it('gives each session its directory, servers and the agent\'s system prompt', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:new_session(claude, { key = 'h7' })
    end)

    local new = spawned[1].fake:sent_method('session/new')

    eq('/w', new.params.cwd)
    eq('h7', new.params.mcpServers[1].env[1].value)
    eq('be brief', new.params.systemPrompt.content[1].text)
  end)

  it('puts every session, new or loaded, on the agent\'s model', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:new_session(claude, { key = 'h1' })
      ws:load_session(claude, 'old', { key = 'h2' })
    end)

    local sets = vim.tbl_filter(function(message)
      return message.method == 'session/set_config_option'
    end, spawned[1].fake.sent)

    eq(2, #sets)
    eq({ sessionId = 's1', configId = 'model', value = 'claude-sonnet-5-5' }, sets[1].params)
    eq('old', sets[2].params.sessionId)
  end)

  it('falls back to session/set_model, and starts anyway with a warning when the agent refuses the model', function()
    local models = {}
    local ws = workspace({
      ['session/set_config_option'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
      end,
      ['session/set_model'] = function(message)
        models[#models + 1] = message.params.modelId
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
      end,
    }).workspace
    local warned = {}
    local notify = vim.notify

    vim.notify = function(message)
      warned[#warned + 1] = message
    end

    local ok, session = pcall(run, function()
      return ws:new_session(claude, { key = 'h1' })
    end)

    vim.wait(500, function()
      return #warned > 0
    end)
    vim.notify = notify

    eq(true, ok)
    eq({ 'claude-sonnet-5-5' }, models)
    assert.is_truthy(session)
    assert.is_truthy(table.concat(warned, '\n'):find('could not use model claude-sonnet-5-5', 1, true))
  end)

  it('fails to start and closes the opened session when the requested model cannot be set', function()
    local fixture = workspace({
      ['session/set_config_option'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
      end,
      ['session/set_model'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned

    local session, err = run(function()
      return ws:new_session(claude, { key = 'h1', model = 'haiku' })
    end)

    eq(nil, session)
    eq('could not use model haiku: unknown model', err)
    eq(nil, ws.sessions.h1)
    eq({ sessionId = 's1' }, spawned[1].fake:sent_method('session/close').params)
    eq(nil, spawned[1].fake.closed)
  end)

  it('fails to start and closes the per-session process when the requested model cannot be set', function()
    local opencode = agent.Agent('opencode', { command = 'opencode', args = { 'acp' }, per_session = true })
    local fixture = workspace({
      ['session/set_config_option'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
      end,
      ['session/set_model'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned

    local session, err = run(function()
      return ws:new_session(opencode, { key = 'h2', model = 'haiku' })
    end)

    eq(nil, session)
    eq('could not use model haiku: unknown model', err)
    eq(nil, ws.sessions.h2)
    eq(nil, ws._connections['opencode:h2'])
    eq(true, spawned[1].fake.closed)
    eq({ sessionId = 's1' }, spawned[1].fake:sent_method('session/close').params)
  end)

  it('starts a new process after the last one exited', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:new_session(claude, { key = 'h1' })
    end)
    spawned[1].fake:exit(0)
    run(function()
      ws:new_session(claude, { key = 'h2' })
    end)

    eq(2, #spawned)
  end)

  it('tries again after a failed start', function()
    local fail = true
    local fixture = workspace({
      initialize = function(message)
        if fail then return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'no auth') } end
        return { jsonrpc.result(message.id, { protocolVersion = 1 }) }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned

    local session, err = run(function()
      return ws:new_session(claude, { key = 'h1' })
    end)

    eq(nil, session)
    assert.is_truthy(tostring(err):find('no auth', 1, true))

    fail = false
    run(function()
      ws:new_session(claude, { key = 'h2' })
    end)

    eq(2, #spawned)
  end)

  it('lists live sessions first, then stored ones it does not already show', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:new_session(claude, { key = 'h1' })
    end)
    spawned[1].fake.stored = {
      { sessionId = 's1', cwd = '/w', title = 'live one' },
      { sessionId = 'old', cwd = '/w', title = 'yesterday', updatedAt = '2026-10-16T10:00:00Z' },
    }

    local items = run(function()
      return ws:list(claude)
    end)

    eq(2, #items)
    eq('s1', items[1].id)
    eq(ws.sessions.h1, items[1].session)
    eq({ id = 'old', title = 'yesterday', updated_at = '2026-10-16T10:00:00Z' }, items[2])
    eq('/w', spawned[1].fake:sent_method('session/list').params.cwd)
  end)

  it('keeps the modes and options an agent reports when a session starts', function()
    local ws = workspace({
      ['session/new'] = function(message)
        return {
          jsonrpc.result(message.id, {
            sessionId = 's1',
            modes = { currentModeId = 'default', availableModes = { { id = 'default', name = 'Manual' } } },
            configOptions = { { id = 'effort', category = 'thought_level', currentValue = 'high', options = {} } },
          }),
        }
      end,
    }).workspace

    local session = run(function()
      return ws:new_session(claude, { key = 'h1' })
    end)

    eq('Manual', session:mode().name)
    eq('high', session:option('effort').current)
  end)

  it('loads a stored session, replaying its history', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:connection(claude)
    end)
    spawned[1].fake.histories.old = {
      { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'rename x' } },
      { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'done' } },
    }

    local session = run(function()
      return ws:load_session(claude, 'old', { key = 'h3', title = 'yesterday' })
    end)

    eq('old', session.id)
    eq('yesterday', session.title)
    eq({ { kind = 'user', text = 'rename x' }, { kind = 'message', text = 'done' } }, session.history)
    eq(session, ws:find('old'))
  end)

  it('continues a loaded turn through the normal approval and completion UI', function()
    local approval = async.Future.new()
    local prompt_id
    local fixture = workspace({
      initialize = function(message)
        return {
          jsonrpc.result(message.id, {
            protocolVersion = 1,
            agentCapabilities = { loadSession = true, _meta = { [paused_turn.CAPABILITY] = true } },
          }),
        }
      end,
      ['session/load'] = function(message)
        return {
          fake_agent.update(
            'old',
            { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'original' } }
          ),
          jsonrpc.result(message.id, { _meta = { [paused_turn.HAS_PAUSED_TURN] = true } }),
        }
      end,
      [paused_turn.METHOD] = function(message)
        prompt_id = message.id
        return { fake_agent.permission('old', 'Probe') }
      end,
      reply = function(message)
        if message.id ~= 'perm-1' then return end
        return { fake_agent.chunk('old', 'finished'), jsonrpc.result(prompt_id, { stopReason = 'end_turn' }) }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned

    local session = run(function()
      return ws:load_session(claude, 'old', {
        key = 'h3',
        approve = function()
          return approval
        end,
      })
    end)
    local fake = spawned[1].fake
    assert.is_true(session:running())
    assert.is_true(fake:sent_method('session/load').params._meta[paused_turn.CLIENT_CONTINUES])
    eq(0, fake:count('session/prompt'))
    eq({ sessionId = 'old' }, fake:sent_method(paused_turn.METHOD).params)
    eq({ 'user' }, history_kinds(session))

    approval:set_result('allow_once')
    async.drain()
    wait_for(function()
      return session:idle()
    end)
    assert.is_true(session:idle())
    eq('allow', fake:selected())
    eq({ 'user', 'permission', 'message', 'stop' }, history_kinds(session))
  end)

  it('forks a session at a reply and opens the fork with the history up to it', function()
    local fixture = workspace({
      initialize = function(message)
        return {
          jsonrpc.result(message.id, {
            protocolVersion = 1,
            agentCapabilities = { loadSession = true, sessionCapabilities = { fork = {} } },
          }),
        }
      end,
    })
    local ws, spawned = fixture.workspace, fixture.spawned

    run(function()
      ws:connection(claude)
    end)

    local fake = spawned[1].fake

    fake.histories.old = {
      { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'one' } },
      { sessionUpdate = 'agent_message_chunk', messageId = 'm1', content = { type = 'text', text = 'first' } },
      { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'two' } },
      { sessionUpdate = 'agent_message_chunk', messageId = 'm2', content = { type = 'text', text = 'second' } },
    }

    local source = run(function()
      return ws:load_session(claude, 'old', { key = 'h1' })
    end)
    local forked = run(function()
      return ws:fork(source, 'm1', { key = 'h2' })
    end)

    eq({ source = 'old', message_id = 'm1' }, fake.forked)
    eq({ { kind = 'user', text = 'one' }, { kind = 'message', text = 'first', message_id = 'm1' } }, forked.history)
    eq(4, #source.history)
  end)

  describe('reload', function()
    local function loaded()
      local fixture = workspace()
      local ws, spawned = fixture.workspace, fixture.spawned

      run(function()
        ws:connection(claude)
      end)

      local fake = spawned[1].fake

      fake.histories.old = {
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'rename x' } },
        { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'done' } },
      }

      local session = run(function()
        return ws:load_session(claude, 'old', { key = 'h3' })
      end)

      return { workspace = ws, session = session, fake = fake }
    end

    it('replays what another program added, swapping the history in at once', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake
      local seen = {}

      session:subscribe(function(event)
        seen[#seen + 1] = event.kind
      end)
      table.insert(
        fake.histories.old,
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'and y' } }
      )
      table.insert(
        fake.histories.old,
        { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'renamed y' } }
      )

      local changed = run(function()
        return ws:reload(session)
      end)

      eq(true, changed)
      eq({ 'appended' }, seen)
      eq({
        { kind = 'user', text = 'rename x' },
        { kind = 'message', text = 'done' },
        { kind = 'user', text = 'and y' },
        { kind = 'message', text = 'renamed y' },
      }, session.history)
      eq(2, fake:count('session/load'))
    end)

    it('keeps what only this editor knows, such as turn endings, when another program adds a turn', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake

      session:emit({ kind = 'stop', reason = 'end_turn' })
      session:emit({ kind = 'permission', tool = 'Bash', allowed = false })
      table.insert(
        fake.histories.old,
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'more' } }
      )

      eq(
        true,
        run(function()
          return ws:reload(session)
        end)
      )
      eq(
        { 'user', 'message', 'stop', 'permission', 'user' },
        vim.tbl_map(function(event)
          return event.kind
        end, session.history)
      )
    end)

    it('fills in a turn from another program as it is written, prompt first and reply later', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake

      table.insert(
        fake.histories.old,
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'next' } }
      )
      eq(
        true,
        run(function()
          return ws:reload(session)
        end)
      )

      table.insert(
        fake.histories.old,
        { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'reply' } }
      )
      eq(
        true,
        run(function()
          return ws:reload(session)
        end)
      )
      eq({ kind = 'message', text = 'reply' }, session.history[#session.history])
      eq(4, #session.history)

      eq(
        false,
        run(function()
          return ws:reload(session)
        end)
      )
    end)

    it('never rewrites a turn this editor ran itself', function()
      local workspace_result = loaded()
      local ws, session = workspace_result.workspace, workspace_result.session

      session:emit({ kind = 'prompt', text = 'mine' })
      session:emit({ kind = 'message', text = 'my reply' })
      session:emit({ kind = 'stop', reason = 'end_turn' })

      local before = object.deep_copy(session.history)

      run(function()
        return ws:reload(session)
      end)

      eq(before, session.history)
    end)

    it('swaps in the replay when it no longer matches what this editor shows', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake
      local seen = {}

      session:subscribe(function(event)
        seen[#seen + 1] = event.kind
      end)
      fake.histories.old = {
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'something else' } },
      }

      eq(
        true,
        run(function()
          return ws:reload(session)
        end)
      )
      eq({ { kind = 'user', text = 'something else' } }, session.history)
      eq({ 'reset' }, seen)
    end)

    it('matches its own prompts against the replay, ignoring the editor context sent with them', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake

      session:emit({ kind = 'prompt', text = 'mine' })
      table.insert(fake.histories.old, {
        sessionUpdate = 'user_message_chunk',
        content = { type = 'text', text = '<editor-context>at a.lua</editor-context>\n\nmine' },
      })

      eq(
        false,
        run(function()
          return ws:reload(session)
        end)
      )
      eq('prompt', session.history[#session.history].kind)
    end)

    it('reports no change when nothing was added, keeping when things first arrived', function()
      local workspace_result = loaded()
      local ws, session = workspace_result.workspace, workspace_result.session
      local times = object.deep_copy(session.times)

      vim.wait(20)

      eq(
        false,
        run(function()
          return ws:reload(session)
        end)
      )
      eq(times, session.times)
    end)

    it('does not reload over a running turn, and sends what was queued during a reload once it is done', function()
      local workspace_result = loaded()
      local ws, session, fake = workspace_result.workspace, workspace_result.session, workspace_result.fake

      session.state = 'running'
      eq(
        false,
        run(function()
          return ws:reload(session)
        end)
      )
      session.state = 'idle'

      session:begin_replay()
      session:enqueue('queued while loading')
      eq(0, fake:count('session/prompt'))
      session:end_replay(true)
      vim.wait(200, function()
        return fake:count('session/prompt') == 1
      end)

      eq(1, fake:count('session/prompt'))
    end)
  end)

  it('detaches subagents when a session is deleted', function()
    local ws = workspace().workspace
    local session = run(function()
      return ws:new_session(claude, { key = 'h1' })
    end)
    local detached = false

    session.subagents.detach_all = function()
      detached = true
    end

    run(function()
      return ws:delete(claude, session.id)
    end)

    eq(true, detached)
    eq('closed', session.state)
    eq(nil, ws.sessions.h1)
  end)

  it('closes the dedicated connection and clears the slot when deleting a per-session agent session', function()
    local opencode = agent.Agent('opencode', { command = 'opencode', args = { 'acp' }, per_session = true })
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned
    local session = run(function()
      return ws:new_session(opencode, { key = 'h1' })
    end)

    run(function()
      return ws:delete(opencode, session.id)
    end)

    eq('closed', session.state)
    eq(true, session.connection.closed)
    eq(true, spawned[1].fake.closed)
    eq(nil, ws._slots[session.key])
    eq(nil, ws._connections['opencode:h1'])
    eq(nil, ws.sessions.h1)
    ws:close()
  end)

  it('closes every session and process', function()
    local fixture = workspace()
    local ws, spawned = fixture.workspace, fixture.spawned
    local session = run(function()
      return ws:new_session(claude, { key = 'h1' })
    end)

    ws:close()

    eq(true, spawned[1].fake.closed)
    eq('closed', session.state)
    eq({}, ws.sessions)
  end)

  describe('restarting an agent that exited', function()
    local function started(ws, key)
      return run(function()
        return ws:new_session(claude, { key = key or 'h1' })
      end)
    end

    it('discards a partial replay if the replacement exits and retries on a fresh connection', function()
      local attempts = 0
      local fixture = workspace({
        ['session/resume'] = function(message)
          attempts = attempts + 1
          if attempts == 1 then return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'refused') } end
          return { jsonrpc.result(message.id, {}) }
        end,
        ['session/load'] = function(message)
          return { fake_agent.chunk(message.params.sessionId, 'partial replay') }
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)
      session:emit(events.prompt('original'))
      spawned[1].fake:exit(1)
      wait_for(function()
        return spawned[2] and spawned[2].fake:sent_method('session/load')
      end)
      assert.is_true(session.log:replaying())
      session:submit('after retry')
      spawned[2].fake:exit(1)
      wait_for(function()
        return spawned[3] and session:idle()
      end)
      assert(spawned[3], vim.inspect(session.history))
      eq(false, session.log:replaying())
      eq('original', session.history[1].text)
      eq(1, spawned[3].fake:count('session/prompt'))
      for _, event in ipairs(session.history) do
        assert.are_not.equal('partial replay', event.text)
      end
      ws:close()
    end)

    it('does not reopen a closed session on a late resume rejection', function()
      local fixture = workspace({
        ['session/resume'] = function()
          return {}
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)
      spawned[1].fake:exit(1)
      wait_for(function()
        return spawned[2] and spawned[2].fake:sent_method('session/resume')
      end)
      local replacement = spawned[2].fake
      local id = replacement:sent_method('session/resume').id
      session:close()
      ws:forget(session.key)
      replacement:push(jsonrpc.error(id, jsonrpc.INTERNAL_ERROR, 'late refusal'))
      async.drain()
      eq('closed', session.state)
      eq(nil, ws.sessions[session.key])
      eq(0, replacement:count('session/load'))
      ws:close()
    end)

    it('queues during resume and loads once after a rejected resume', function()
      local fixture = workspace({
        ['session/resume'] = function()
          return {}
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)
      spawned[1].fake:exit(1)
      wait_for(function()
        return spawned[2] and spawned[2].fake:sent_method('session/resume')
      end)
      local replacement = spawned[2].fake
      local request = replacement:sent_method('session/resume')
      eq('queued', session:submit('keep me').how)
      eq(0, replacement:count('session/prompt'))
      replacement:push(jsonrpc.error(request.id, jsonrpc.INTERNAL_ERROR, 'resume refused'))
      wait_for(function()
        return session:idle() and replacement:count('session/prompt') == 1
      end)
      eq(1, replacement:count('session/load'))
      eq(1, replacement:count('session/prompt'))
      eq('keep me', replacement:sent_method('session/prompt').params.prompt[1].text)
      ws:close()
    end)

    it('returns queued text if resume and history loading both fail', function()
      local fixture = workspace({
        ['session/resume'] = function()
          return {}
        end,
        ['session/load'] = function(message)
          return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'load refused') }
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)
      local returned = {}
      session:subscribe(function(event)
        if event.kind == events.NOTICE.returned then returned[#returned + 1] = event.texts end
      end)
      spawned[1].fake:exit(1)
      wait_for(function()
        return spawned[2] and spawned[2].fake:sent_method('session/resume')
      end)
      local replacement = spawned[2].fake
      session:enqueue('draft')
      replacement:push(jsonrpc.error(replacement:sent_method('session/resume').id, jsonrpc.INTERNAL_ERROR, 'refused'))
      wait_for(function()
        return session.state == 'closed'
      end)
      eq({ { 'draft' } }, returned)
      eq(0, replacement:count('session/prompt'))
      ws:close()
    end)

    it('restarts the agent and resumes the same session after it exits while idle', function()
      local fixture = workspace(nil, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)
      local notices = {}

      session:subscribe(function(event)
        if event.kind == events.NOTICE.restarting or event.kind == events.NOTICE.restarted then
          notices[#notices + 1] = event
        end
      end)

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'idle' and #spawned == 2
      end)

      eq(2, #spawned)
      eq('idle', session.state)
      eq(session, ws.sessions.h1)
      eq(1, spawned[2].fake:count('session/resume'))
      eq(0, spawned[2].fake:count('session/load'))

      local result = session:prompt('after'):wait()

      eq('end_turn', result.stop_reason)
      eq(
        { 'restarting', 'restarted' },
        vim.tbl_map(function(event)
          return event.kind
        end, notices)
      )
      assert.is_truthy(notices[1].text:find('restarting', 1, true))
      assert.is_truthy(notices[2].text:find('resumed', 1, true))

      local notes = vim.tbl_filter(function(event)
        return event.kind == events.KIND.note
      end, session.history)

      eq(
        { 'restarting', 'restarted' },
        vim.tbl_map(function(event)
          return event.label
        end, notes)
      )
      eq(
        { notices[1].text, notices[2].text },
        vim.tbl_map(function(event)
          return event.text
        end, notes)
      )
    end)

    it('shows the failed turn, then recovers when the agent exits mid-turn', function()
      local held = 0

      local fixture = workspace({
        ['session/prompt'] = function(message)
          held = held + 1

          if held == 1 then return {} end

          return { fake_agent.chunk('s1', 'after'), jsonrpc.result(message.id, { stopReason = 'end_turn' }) }
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)

      session:prompt('go')
      wait_for(function()
        return held == 1
      end)

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'idle' and #spawned == 2
      end)

      eq(
        { 'prompt', 'error', 'stop' },
        vim.tbl_filter(function(kind)
          return kind ~= 'note'
        end, history_kinds(session))
      )
      eq(
        'error',
        vim.tbl_filter(function(event)
          return event.kind == 'stop'
        end, session.history)[1].reason
      )
      eq('idle', session.state)
      eq('end_turn', session:prompt('after'):wait().stop_reason)
    end)

    it('recovers a per-session agent on its own slot', function()
      local opencode = agent.Agent('opencode', { command = 'opencode', args = { 'acp' }, per_session = true })
      local fixture = workspace(nil, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local one = run(function()
        return ws:new_session(opencode, { key = 'h2' })
      end)
      local two = run(function()
        return ws:new_session(opencode, { key = 'h3' })
      end)

      local original = two.connection

      eq(2, #spawned)

      spawned[1].fake:exit(1)
      wait_for(function()
        return one.state == 'idle' and #spawned == 3
      end)

      eq(3, #spawned)
      eq('opencode', spawned[3].agent)
      eq('opencode:h2', ws._slots.h2)
      eq('opencode:h3', ws._slots.h3)
      eq(1, spawned[3].fake:count('session/resume'))
      eq(original, two.connection)
      assert.are_not.equal(original, one.connection)
      eq(nil, spawned[2].fake.closed)
    end)

    it('replays through session/load when the agent cannot resume, without duplicating history', function()
      local updates = {
        { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'one' } },
        { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'first' } },
      }
      local load_only = agent.Agent('loadonly', { command = 'loadonly' })

      local fixture = workspace({
        initialize = function(message)
          return {
            jsonrpc.result(message.id, {
              protocolVersion = 1,
              agentCapabilities = {
                loadSession = true,
                sessionCapabilities = { list = {}, close = {}, delete = {}, systemPrompt = {} },
              },
            }),
          }
        end,
        ['session/load'] = function(message)
          local replies = {}

          for _, update in ipairs(updates) do
            replies[#replies + 1] = fake_agent.update(message.params.sessionId, update)
          end

          replies[#replies + 1] = jsonrpc.result(message.id, {})

          return replies
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = run(function()
        return ws:load_session(load_only, 'old', { key = 'h1' })
      end)

      eq({ 'user', 'message' }, history_kinds(session))

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'idle' and #spawned == 2
      end)

      eq(1, spawned[2].fake:count('session/load'))
      eq(0, spawned[2].fake:count('session/resume'))
      eq({
        { kind = 'user', text = 'one' },
        { kind = 'message', text = 'first' },
        { kind = 'note', label = 'restarting', text = 'agent exited with code 1; restarting' },
        { kind = 'note', label = 'restarted', text = 'agent restarted; session reloaded' },
      }, session.history)
    end)

    it('stays closed after a fourth exit within the window', function()
      local fixture = workspace(nil, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)

      for i = 1, 3 do
        spawned[#spawned].fake:exit(1)
        wait_for(function()
          return session.state == 'idle' and #spawned == i + 1
        end)

        eq('idle', session.state)
      end

      spawned[#spawned].fake:exit(1)
      wait_for(function()
        return session.state == 'closed'
      end)

      eq(4, #spawned)
      eq('closed', session.state)

      local errors = vim.tbl_filter(function(event)
        return event.kind == 'error'
      end, session.history)

      assert.is_truthy(errors[#errors].message:find('restart limit', 1, true))
    end)

    it('stays closed with a note when the agent cannot start again', function()
      local attempts = 0

      local fixture = workspace({
        initialize = function(message)
          attempts = attempts + 1

          if attempts > 1 then return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'no auth') } end

          return { jsonrpc.result(message.id, { protocolVersion = 1 }) }
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'closed'
      end)

      eq(2, #spawned)
      eq('closed', session.state)

      local errors = vim.tbl_filter(function(event)
        return event.kind == 'error'
      end, session.history)

      assert.is_truthy(errors[#errors].message:find('no auth', 1, true))
    end)

    it('does not restart a session the user closed', function()
      local fixture = workspace(nil, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = started(ws)

      session:close()
      spawned[1].fake:exit(1)
      vim.wait(100)

      eq(1, #spawned)
      eq('closed', session.state)
    end)

    it('cancels an in-flight permission ask when the agent exits', function()
      local pending = async.Future.new()
      local fixture = workspace({
        ['session/prompt'] = function()
          return { fake_agent.permission('s1', 'Edit') }
        end,
      }, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = run(function()
        return ws:new_session(claude, {
          key = 'h1',
          approve = function()
            return pending
          end,
        })
      end)

      session:prompt('edit')
      wait_for(function()
        return next(session.permissions.pending) ~= nil
      end)

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'idle' and #spawned == 2
      end)

      eq({}, session:waiting())
      eq(nil, next(session.permissions.pending))
      eq(1, #vim.tbl_filter(function(event)
        return event.kind == 'permission' and event.cancelled
      end, session.history))
    end)

    it('tells the parent about the exit and the recovery', function()
      local told = {}
      local fixture = workspace(nil, { restart_ms = 0 })
      local ws, spawned = fixture.workspace, fixture.spawned
      local session = run(function()
        return ws:new_session(claude, {
          key = 'h2',
          parent = 'h1',
          notify_parent = function(text)
            told[#told + 1] = text
          end,
        })
      end)

      spawned[1].fake:exit(1)
      wait_for(function()
        return session.state == 'idle' and #spawned == 2
      end)

      eq(2, #told)
      assert.is_truthy(told[1]:find('restarting', 1, true))
      assert.is_truthy(told[2]:find('resumed', 1, true))
    end)
  end)
end)
