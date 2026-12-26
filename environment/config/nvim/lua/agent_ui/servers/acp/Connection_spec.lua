local object = require('core.utils.object')
local Connection = require('agent_ui.servers.acp.Connection')
local async = require('agent_ui.async')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('acp.jsonrpc')
local permission = require('agent_ui.types.permission')
local elicitation = require('agent_ui.types.elicitation')

local eq = assert.are.same

local function run(fn)
  return async.run(fn):wait()
end

local function connected(script, dir)
  local agent = fake_agent.new(script)
  local conn = Connection(agent, dir)

  run(function()
    conn:initialize()
  end)

  return { connection = conn, agent = agent }
end

local function listener(log)
  return {
    event = function(event)
      log[#log + 1] = event.kind
    end,
  }
end

describe('agent_ui.servers.acp.Connection:', function()
  it('initializes and keeps the agent\'s capabilities', function()
    local conn = connected().connection

    eq(true, conn.agent_capabilities.loadSession)
    eq(true, conn:capabilities().load)
    eq(true, conn:capabilities().list)
    eq(false, conn:capabilities().fork)
    eq(true, conn:supports('list'))
    eq(false, conn:supports('fork'))
  end)

  it('routes each session\'s updates to its listener', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local one, two = {}, {}

    conn:attach('s1', listener(one))
    conn:attach('s2', listener(two))
    agent:push(fake_agent.chunk('s1', 'a'), fake_agent.chunk('s2', 'b'), fake_agent.chunk('s1', 'c'))

    eq({ 'message', 'message' }, one)
    eq({ 'message' }, two)
  end)

  it('keeps updates that arrive before a session is attached', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local seen = {}

    agent:push(fake_agent.update('s9', { sessionUpdate = 'available_commands_update' }))
    conn:attach('s9', listener(seen))

    eq({ 'commands' }, seen)
  end)

  it('stops keeping updates for a session it has let go of', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local seen = {}

    agent:push(fake_agent.chunk('s9', 'held'))
    conn:detach('s9')
    agent:push(fake_agent.chunk('s9', 'late'))

    eq({}, conn._channels['s9'].early_updates)

    conn:attach('s9', listener(seen))

    eq({}, seen)
  end)

  it('creates and prompts a session', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent

    local result = run(function()
      local id = conn:new_session({ cwd = '/w', mcp_servers = {}, system_prompt = 'be brief' }).id
      return conn:prompt(id, require('agent_ui.types.content').prompt('hi'))
    end)

    local new = agent:sent_method('session/new')

    eq('end_turn', result)
    eq('/w', new.params.cwd)
    eq({ mode = 'append', content = { { type = 'text', text = 'be brief' } } }, new.params.systemPrompt)
  end)

  it('loads a session, streaming its history to the listener first', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local seen = {}

    agent.histories.old = { { sessionUpdate = 'user_message_chunk', content = { type = 'text', text = 'q' } } }
    conn:attach('old', listener(seen))
    run(function()
      conn:load_session('old', { cwd = '/w' })
    end)

    eq({ 'user' }, seen)
    eq('old', agent:sent_method('session/load').params.sessionId)
  end)

  it('lists stored sessions across pages', function()
    local pages = 0
    local conn = connected({
      ['session/list'] = function(message)
        pages = pages + 1

        if message.params.cursor then return { jsonrpc.result(message.id, { sessions = { { sessionId = 'b' } } }) } end

        return { jsonrpc.result(message.id, { sessions = { { sessionId = 'a' } }, nextCursor = 'offset:1' }) }
      end,
    }).connection

    local sessions = run(function()
      return conn:list_sessions('/w')
    end)

    eq({ { id = 'a' }, { id = 'b' } }, sessions)
    eq(2, pages)
  end)

  it('lists each session ID once, including duplicates within and across pages', function()
    local first = { sessionId = 'a', title = 'Context' }
    local duplicate = { sessionId = 'a', title = 'Old context' }
    local other = { sessionId = 'b', title = 'Context' }
    local conn = connected({
      ['session/list'] = function(message)
        local page = message.params.cursor and { sessions = { duplicate, other } }
          or { sessions = { first, duplicate }, nextCursor = 'next' }

        return { jsonrpc.result(message.id, page) }
      end,
    }).connection

    local sessions = run(function()
      return conn:list_sessions('/w')
    end)

    eq({ { id = 'a', title = 'Context' }, { id = 'b', title = 'Context' } }, sessions)
  end)

  it('keeps listing past 200 sessions', function()
    local conn = connected({
      ['session/list'] = function(message)
        local page = {}
        local cursor = message.params.cursor

        for i = 1, 100 do
          page[#page + 1] = { sessionId = 's' .. ((cursor or 0) + i) }
        end

        if not cursor then return { jsonrpc.result(message.id, { sessions = page, nextCursor = 100 }) } end
        if cursor == 100 then return { jsonrpc.result(message.id, { sessions = page, nextCursor = 200 }) } end
        if cursor == 200 then return { jsonrpc.result(message.id, { sessions = page, nextCursor = 300 }) } end

        return { jsonrpc.result(message.id, { sessions = {} }) }
      end,
    }).connection

    local sessions = run(function()
      return conn:list_sessions('/w')
    end)

    eq(300, #sessions)
  end)

  it('stops paginating when a page is empty, even with a cursor', function()
    local pages = 0
    local conn = connected({
      ['session/list'] = function(message)
        pages = pages + 1
        return { jsonrpc.result(message.id, { sessions = {}, nextCursor = 'never' }) }
      end,
    }).connection

    local sessions = run(function()
      return conn:list_sessions('/w')
    end)

    eq({}, sessions)
    eq(1, pages)
  end)

  it('answers a permission request with what the listener decides, even later', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local answer = async.Future.new()

    local asked

    conn:attach('s1', {
      permission = function(request)
        asked = request
        return answer
      end,
    })
    agent:push(fake_agent.permission('s1', 'Bash'))

    eq(nil, agent:selected())
    eq('Bash', asked.tool)
    eq(
      { 'allow_once', 'allow_always', 'reject_once' },
      vim.tbl_map(function(choice)
        return choice.kind
      end, asked.choices)
    )

    answer:set_result('allow_once')
    async.drain()

    eq('allow', agent:selected())
  end)

  it('sends an answer that is already known at once', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent

    conn:attach('s1', {
      permission = function()
        return 'allow_once'
      end,
    })
    agent:push(fake_agent.permission('s1', 'Bash'))

    eq('allow', agent:selected())
  end)

  it('fills missing permission rawInput from the preceding tool_call and clears it on finish', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local asked

    conn:attach('s1', {
      permission = function(request)
        asked = request
        return 'allow_once'
      end,
    })
    agent:push(fake_agent.update('s1', {
      sessionUpdate = 'tool_call',
      toolCallId = 't1',
      kind = 'read',
      status = 'in_progress',
      title = 'MCP Tool buffer_read',
      rawInput = { ServerName = 'nvim_h2', ToolName = 'buffer_read', Arguments = { path = 'a.lua' } },
    }))
    agent:push(jsonrpc.request('perm-1', 'session/request_permission', {
      sessionId = 's1',
      toolCall = { toolCallId = 't1', title = 'Read a.lua' },
      options = { { optionId = 'allow', kind = 'allow_once', name = 'Allow' } },
    }))

    eq('mcp__nvim_h2__buffer_read', asked.tool)
    eq('read', asked.category)
    eq({ path = 'a.lua' }, asked.input)
    eq('allow', agent:selected())

    agent:push(fake_agent.update('s1', {
      sessionUpdate = 'tool_call_update',
      toolCallId = 't1',
      status = 'completed',
    }))
    eq({}, conn._channels['s1'].tool_calls)
  end)

  it('answers requests it does not implement with method-not-found', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent

    conn:attach('s1', { update = function() end, request = function() end })
    agent:push(jsonrpc.request('fs-1', 'fs/move_file', { sessionId = 's1', path = '/x' }))
    agent:push(jsonrpc.request('fs-2', 'terminal/hibernate', { sessionId = 'nobody' }))

    for _, id in ipairs({ 'fs-1', 'fs-2' }) do
      local reply = agent:find(function(message)
        return message.id == id
      end)

      eq(jsonrpc.METHOD_NOT_FOUND, reply.error.code)
    end
  end)

  it('fails a request the agent answers with an error', function()
    local conn = connected({
      ['session/new'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'not logged in') }
      end,
    }).connection

    local ok, err = run(function()
      return conn:new_session({ cwd = '/w' })
    end)

    eq(nil, ok)
    assert.is_truthy(tostring(err):find('not logged in', 1, true))
  end)

  it('fails a request the agent never answers', function()
    local conn = connected({
      ['session/new'] = function()
        return {}
      end,
    }).connection

    conn.REQUEST_TIMEOUT_MS = 50

    local ok, err = run(function()
      return conn:new_session({ cwd = '/w' })
    end)

    eq(nil, ok)
    assert.is_truthy(tostring(err):find('session/new', 1, true))
  end)

  it('lets a prompt run past the request timeout', function()
    local fixture = connected({
      ['session/prompt'] = function(message, agent)
        vim.defer_fn(function()
          agent:push(jsonrpc.result(message.id, { stopReason = 'end_turn' }))
        end, 60)

        return {}
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    conn.REQUEST_TIMEOUT_MS = 20

    local reason = run(function()
      return conn:prompt('s1', {})
    end)

    eq('end_turn', reason)
  end)

  it('settles detached prompts and ignores late replies without affecting another session', function()
    local replies = {}
    local fixture = connected({ ['session/prompt'] = fake_agent.defer(replies) })
    local conn, agent = fixture.connection, fixture.agent
    local first = conn:request('session/prompt', { sessionId = 's1' })
    local other = conn:request('session/prompt', { sessionId = 's2' })
    conn:cancel('s1')
    conn:detach('s1')
    eq(true, first.done)
    assert.is_truthy(first.err)
    assert.is_nil(conn._pending[replies[1]])
    agent:push(jsonrpc.result(replies[1], { stopReason = 'end_turn' }))
    assert.is_nil(first.result)
    assert.is_falsy(other.done)
    agent:push(jsonrpc.result(replies[2], { stopReason = 'end_turn' }))
    eq('end_turn', other.result.stopReason)
    eq({}, conn._pending)
  end)

  it('keeps the original cancellation deadline and clears it on a crash', function()
    local replies = {}
    local fixture = connected({ ['session/prompt'] = fake_agent.defer(replies) })
    local conn, agent = fixture.connection, fixture.agent
    local prompt = conn:request('session/prompt', { sessionId = 's1' })
    conn:cancel('s1')
    conn:cancel('s1')
    eq(1, agent:count('session/cancel'))
    agent:exit(1)
    assert.is_truthy(prompt.err)
    eq({}, conn._pending)
    agent:push(jsonrpc.result(replies[1], {}))
    assert.is_nil(prompt.result)
  end)

  it('ends a turn whose agent ignores the cancel', function()
    local fixture = connected({
      ['session/prompt'] = function()
        return {}
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    conn.CANCEL_GRACE_MS = 50

    local task = async.run(function()
      return conn:prompt('s1', {})
    end)

    vim.wait(100, function()
      return agent:sent_method('session/prompt') ~= nil
    end)
    conn:cancel('s1')

    local ok, err = task:wait()

    eq(nil, ok)
    assert.is_truthy(tostring(err):find('cancel', 1, true))
    assert.is_truthy(agent:sent_method('session/cancel'))
  end)

  it('introduces itself, and says how to sign in when the agent needs it', function()
    local fixture = connected({
      initialize = function(message)
        return {
          jsonrpc.result(message.id, {
            protocolVersion = 1,
            agentCapabilities = {},
            agentInfo = { name = 'claude', title = 'Claude' },
            authMethods = {
              { id = 'login', name = 'Log in with Claude', description = 'Run `claude /login` in the terminal' },
            },
          }),
        }
      end,
      ['session/new'] = function(message)
        return { jsonrpc.error(message.id, Connection.AUTH_REQUIRED, 'Authentication required') }
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    eq(Connection.CLIENT_INFO, agent.sent[1].params.clientInfo)

    local ok, err = run(function()
      return conn:new_session({ cwd = '/w' })
    end)

    eq(nil, ok)
    eq(
      'Claude needs you to sign in: Run `claude /login` in the terminal, then send again (Authentication required)',
      err
    )
  end)

  it('falls back to the agent\'s own sign-in hint when it lists no way to sign in', function()
    local conn = connected({
      initialize = function(message)
        return {
          jsonrpc.result(message.id, { protocolVersion = 1, agentCapabilities = {}, agentInfo = { title = 'Claude' } }),
        }
      end,
      ['session/prompt'] = function(message)
        return { jsonrpc.error(message.id, Connection.AUTH_REQUIRED, 'Authentication required') }
      end,
    }).connection

    conn.login = 'run `claude auth login` in a terminal'

    local _, err = run(function()
      return conn:prompt('s1', {})
    end)

    eq(
      'Claude needs you to sign in: run `claude auth login` in a terminal, then send again (Authentication required)',
      err
    )

    conn.login = nil

    _, err = run(function()
      return conn:prompt('s1', {})
    end)

    eq('Claude needs you to sign in: Authentication required', err)
  end)

  it('sends a system prompt only to an agent that takes one', function()
    local fixture = connected({
      initialize = function(message)
        return { jsonrpc.result(message.id, { protocolVersion = 1, agentCapabilities = {} }) }
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    run(function()
      conn:new_session({ cwd = '/w', system_prompt = 'be brief' })
    end)

    eq(nil, agent:sent_method('session/new').params.systemPrompt)
  end)

  it('forks a session, at a message when given one and the agent forks at messages, only when it can', function()
    local caps = { protocolVersion = 1, agentCapabilities = { sessionCapabilities = { fork = {} } } }
    local fixture = connected({
      initialize = function(message)
        return { jsonrpc.result(message.id, caps) }
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    run(function()
      conn:fork_session('s1', { cwd = '/w', message_id = 'm7' })
      conn.fork_at_message = true
      conn:fork_session('s1', { cwd = '/w', message_id = 'm7' })
      conn:fork_session('s1', { cwd = '/w' })
    end)

    local forks = vim.tbl_filter(function(message)
      return message.method == 'session/fork'
    end, agent.sent)

    eq(nil, forks[1].params._meta)
    eq({ version = 1, messageId = 'm7' }, forks[2].params._meta.jetbrains.air.fork)
    eq(nil, forks[3].params._meta)

    local plain = connected().connection
    local ok, err = run(function()
      return plain:fork_session('s1', { cwd = '/w' })
    end)

    eq({ nil, 'this agent cannot fork sessions' }, { ok, err })
  end)

  it('stops listing when the agent hands back a cursor it already gave', function()
    local calls = 0
    local conn = connected({
      ['session/list'] = function(message)
        calls = calls + 1
        return { jsonrpc.result(message.id, { sessions = { { sessionId = 's' .. calls } }, nextCursor = 'again' }) }
      end,
    }).connection

    local listed = run(function()
      return conn:list_sessions('/w')
    end)

    eq(2, calls)
    eq({ { id = 's1' }, { id = 's2' } }, listed)
  end)

  it('refuses to load a session the agent cannot load', function()
    local conn = connected({
      initialize = function(message)
        return { jsonrpc.result(message.id, { protocolVersion = 1, agentCapabilities = {} }) }
      end,
    }).connection

    local ok, err = run(function()
      return conn:load_session('s1', { cwd = '/w' })
    end)

    eq(nil, ok)
    eq('this agent cannot load stored sessions', err)
  end)

  it('settles a pending turn once even if the transport never confirms close', function()
    local fixture = connected({
      ['session/prompt'] = function()
        return {}
      end,
    })
    local conn, agent = fixture.connection, fixture.agent
    local log = {}
    local delegate = listener(log)
    delegate.close = function(reason)
      log[#log + 1] = reason
    end
    conn:attach('s1', delegate)
    local pending = conn:request('session/prompt', { sessionId = 's1' })
    eq(false, pending.done)
    conn:close()
    eq(true, pending.done)
    eq('agent connection closed', pending.err)
    eq(true, agent.closed)
    conn:close()
    agent:push(fake_agent.chunk('s1', 'late'))
    agent:exit(0)
    eq({ 'agent connection closed' }, log)
  end)

  it('fails pending requests and tells listeners when the agent exits', function()
    local fixture = connected({
      ['session/prompt'] = function()
        return {}
      end,
    })
    local conn, agent = fixture.connection, fixture.agent
    local reason

    conn:attach('s1', {
      update = function() end,
      close = function(why)
        reason = why
      end,
    })

    local task = async.run(function()
      return conn:prompt('s1', {})
    end)

    vim.wait(100, function()
      return agent:sent_method('session/prompt') ~= nil
    end)
    agent:exit(1)

    local ok, err = task:wait()

    eq(nil, ok)
    eq('agent exited with code 1', err)
    eq('agent exited with code 1', reason)
    eq(true, conn.closed)
  end)

  it('names the signal that ended an agent, not a made-up exit code', function()
    eq('agent was killed by signal 9', Connection.exit_reason({ code = 0, signal = 9 }))
    eq('agent exited with code 1', Connection.exit_reason({ code = 1, signal = 0 }))
    eq('agent exited', Connection.exit_reason(nil))
  end)

  it('closes a session only when the agent supports it', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent

    run(function()
      conn:close_session('s1')
    end)

    eq('s1', agent:sent_method('session/close').params.sessionId)

    conn.agent_capabilities = {}
    run(function()
      conn:close_session('s2')
    end)

    eq(1, agent:count('session/close'))
  end)

  describe('permission_outcome', function()
    local options = {
      { optionId = 'allow', kind = 'allow_once' },
      { optionId = 'always', kind = 'allow_always' },
      { optionId = 'reject', kind = 'reject_once' },
    }

    it('requires a unique exact kind when no option ID was selected', function()
      eq({ outcome = 'selected', optionId = 'always' }, Connection.permission_outcome(options, 'allow_always'))
      eq({ outcome = 'selected', optionId = 'allow' }, Connection.permission_outcome(options, true))
      eq({ outcome = 'cancelled' }, Connection.permission_outcome(options, 'reject_always'))
      eq({ outcome = 'cancelled' }, Connection.permission_outcome({ options[2] }, 'allow_once'))
    end)

    it('sends the exact option chosen among several of one kind', function()
      local plan = {
        { optionId = 'clearAuto', kind = 'allow_always' },
        { optionId = 'acceptEdits', kind = 'allow_always' },
        { optionId = 'default', kind = 'allow_once' },
      }

      eq({ outcome = 'cancelled' }, Connection.permission_outcome(plan, 'allow_always'))
      eq(
        { outcome = 'selected', optionId = 'acceptEdits' },
        Connection.permission_outcome(plan, permission.Decision({ kind = 'allow_always', option = 'acceptEdits' }))
      )
    end)

    it('cancels stale or mismatched option IDs', function()
      eq(
        { outcome = 'cancelled' },
        Connection.permission_outcome(options, permission.Decision({ kind = 'allow_always', option = 'gone' }))
      )
      eq(
        { outcome = 'cancelled' },
        Connection.permission_outcome(options, permission.Decision({ kind = 'reject_once', option = 'allow' }))
      )
    end)

    it('cancels when nothing fits', function()
      eq({ outcome = 'cancelled' }, Connection.permission_outcome(options, 'cancelled'))
      eq({ outcome = 'cancelled' }, Connection.permission_outcome({}, 'allow_once'))
      eq({ outcome = 'cancelled' }, Connection.permission_outcome(options, nil))
    end)
  end)

  describe('elicitation', function()
    local function asked_with(answer)
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent
      local asked = {}

      conn:attach('s1', {
        elicitation = function(request)
          asked[#asked + 1] = request
          return answer
        end,
      })

      return { connection = conn, agent = agent, asked = asked }
    end

    it('tells the agent it can show forms and urls', function()
      local fixture = connected()
      local agent = fixture.agent
      local capabilities = agent:sent_method('initialize').params.clientCapabilities

      eq({ 'table', 'table' }, { type(capabilities.elicitation.form), type(capabilities.elicitation.url) })
    end)

    it('hands a form to the session and sends back what the user answered, even later', function()
      local later = async.Future.new()
      local connection_result = asked_with(later)
      local agent, asked = connection_result.agent, connection_result.asked

      agent:push(fake_agent.elicitation('s1'))

      eq('Which database?', asked[1].message)
      eq('question_0_custom', asked[1].fields[1].other)
      assert.is_nil(agent:reply_to('ask-1'))

      later:set_result(elicitation.accept({ question_0 = 'Redis' }))
      async.drain()

      eq({ action = 'accept', content = { question_0 = 'Redis' } }, agent:reply_to('ask-1').result)
    end)

    it('sends an answer that is already known at once, and a decline for anything unreadable', function()
      local connection_result = asked_with(elicitation.cancel())
      local agent = connection_result.agent

      agent:push(fake_agent.elicitation('s1'))
      eq({ action = 'cancel' }, agent:reply_to('ask-1').result)

      local rejected_fixture = asked_with('nonsense')
      local other = rejected_fixture.agent

      other:push(fake_agent.elicitation('s1'))
      eq({ action = 'decline' }, other:reply_to('ask-1').result)
    end)

    it('declines a form it cannot show without asking anyone', function()
      local connection_result = asked_with(elicitation.accept({}))
      local agent, asked = connection_result.agent, connection_result.asked

      agent:push(fake_agent.elicitation('s1', {
        mode = 'form',
        message = 'x',
        requestedSchema = { properties = { blob = { type = 'object' } }, required = { 'blob' } },
      }))

      eq(0, #asked)
      eq({ action = 'decline' }, agent:reply_to('ask-1').result)
    end)

    it('keeps a question for a session that is not attached yet, and asks once it is', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent
      local asked

      agent:push(fake_agent.url_elicitation('s9'))
      assert.is_nil(agent:reply_to('ask-1'))

      conn:attach('s9', {
        elicitation = function(request)
          asked = request
          return elicitation.accept()
        end,
      })

      eq('https://example.com/oauth', asked.url)
      eq({ action = 'accept' }, { action = agent:reply_to('ask-1').result.action })
    end)

    it('declines questions for a session it has let go of, held or new', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent

      agent:push(fake_agent.elicitation('s9', nil, 'held'))
      conn:detach('s9')
      agent:push(fake_agent.elicitation('s9', nil, 'late'))

      eq({ action = 'decline' }, agent:reply_to('held').result)
      eq({ action = 'decline' }, agent:reply_to('late').result)
    end)

    it('finds the session of a question scoped to one of its requests', function()
      local fixture = connected({
        ['session/prompt'] = function(message)
          return {
            fake_agent.elicitation(nil, object.extend(fake_agent.QUESTION, { requestId = message.id })),
          }
        end,
      })
      local conn, agent = fixture.connection, fixture.agent
      local asked

      conn:attach('s1', {
        elicitation = function(request)
          asked = request
          return elicitation.decline()
        end,
      })
      async.run(function()
        conn:prompt('s1', require('agent_ui.types.content').prompt('hi'))
      end)
      async.drain()

      eq('Which database?', asked.message)
      eq({ action = 'decline' }, agent:reply_to('ask-1').result)
    end)

    it('tells the session when the agent says a url question is done', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent
      local completed

      conn:attach('s1', {
        elicitation = function()
          return elicitation.accept()
        end,
        elicitation_complete = function(id)
          completed = id
        end,
      })
      agent:push(fake_agent.url_elicitation('s1'))
      agent:push(jsonrpc.notification('elicitation/complete', { elicitationId = 'mcp-oauth-1' }))
      agent:push(jsonrpc.notification('elicitation/complete', { elicitationId = 'unknown' }))

      eq('mcp-oauth-1', completed)
    end)

    it('cancels an open question when the agent cancels its request', function()
      local later = async.Future.new()
      local connection_result = asked_with(later)
      local agent = connection_result.agent

      function later.cancel()
        later:set_result(elicitation.cancel())
      end

      agent:push(fake_agent.elicitation('s1'))
      agent:push(jsonrpc.notification('$/cancel_request', { requestId = 'ask-1' }))
      async.drain()

      eq({ action = 'cancel' }, agent:reply_to('ask-1').result)
    end)

    it('cancels a held question when the agent cancels it before the session attaches', function()
      local fixture = connected()
      local agent = fixture.agent

      agent:push(fake_agent.elicitation('s9'))
      agent:push(jsonrpc.notification('$/cancel_request', { requestId = 'ask-1' }))

      eq({ action = 'cancel' }, agent:reply_to('ask-1').result)
    end)
  end)

  describe('client requests:', function()
    local function scratch()
      local dir = vim.fn.tempname()

      vim.fn.mkdir(dir, 'p')

      return dir
    end

    local function request(agent, id, method, params)
      agent:push(jsonrpc.request(id, method, params))

      return agent:reply_to(id)
    end

    local function attached(conn)
      local seen = {}

      conn:attach('s', {
        event = function(event)
          seen[#seen + 1] = event
        end,
      })

      return seen
    end

    local function terminal_records(seen, id)
      local out = {}

      for _, event in ipairs(seen) do
        if event.id == id then
          for _, record in ipairs(event.terminals or {}) do
            out[#out + 1] = record
          end
        end
      end

      return out
    end

    local function replay(records)
      local text, exit = '', nil

      for _, record in ipairs(records) do
        if record.output ~= nil then text = record.output end
        if record.chunk then text = text .. record.chunk end
        if record.exit then exit = record.exit end
      end

      return { text = text, exit = exit }
    end

    it('advertises the filesystem and terminal it implements', function()
      local fixture = connected()
      local agent = fixture.agent
      local capabilities = agent:sent_method('initialize').params.clientCapabilities

      eq(true, capabilities.fs.readTextFile)
      eq(true, capabilities.fs.writeTextFile)
      eq(true, capabilities.terminal)
    end)

    it('refuses a relative path', function()
      local fixture = connected()
      local agent = fixture.agent

      eq(
        jsonrpc.INTERNAL_ERROR,
        request(agent, 'read', 'fs/read_text_file', { sessionId = 's', path = 'relative.txt' }).error.code
      )
    end)

    it('refuses to write outside the directory it serves', function()
      local dir = scratch()
      local other = scratch()
      local path = other .. '/notes.txt'
      local fixture = connected(nil, dir)
      local agent = fixture.agent

      local reply = request(agent, 'write', 'fs/write_text_file', {
        sessionId = 's',
        path = path,
        content = 'hello',
      })

      eq(jsonrpc.INTERNAL_ERROR, reply.error.code)
      eq('outside the project: ' .. path, reply.error.message)
      eq(nil, vim.uv.fs_stat(path))

      vim.fn.delete(dir, 'rf')
      vim.fn.delete(other, 'rf')
    end)

    it('reads a slice of a file the agent asks for', function()
      local fixture = connected()
      local agent = fixture.agent
      local dir = scratch()
      local path = dir .. '/notes.txt'

      vim.fn.writefile({ 'one', 'two', 'three' }, path)

      local reply = request(agent, 'read', 'fs/read_text_file', { sessionId = 's', path = path, line = 2, limit = 1 })

      eq({ content = 'two' }, reply.result)

      vim.fn.delete(dir, 'rf')
    end)

    it('reads what the user sees, including unsaved changes', function()
      local fixture = connected()
      local agent = fixture.agent
      local dir = scratch()
      local path = dir .. '/notes.txt'

      vim.fn.writefile({ 'on disk' }, path)

      local bufnr = vim.fn.bufadd(path)

      vim.fn.bufload(bufnr)
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'in the buffer' })

      local reply = request(agent, 'read', 'fs/read_text_file', { sessionId = 's', path = path })

      eq('in the buffer\n', reply.result.content)

      vim.api.nvim_buf_delete(bufnr, { force = true })
      vim.fn.delete(dir, 'rf')
    end)

    it('writes through an open buffer and saves it', function()
      local fixture = connected()
      local agent = fixture.agent
      local dir = scratch()
      local path = dir .. '/notes.txt'

      vim.fn.writefile({ 'before' }, path)

      local bufnr = vim.fn.bufadd(path)

      vim.fn.bufload(bufnr)

      request(agent, 'write', 'fs/write_text_file', { sessionId = 's', path = path, content = 'after\n' })

      eq({ 'after' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      eq({ 'after' }, vim.fn.readfile(path))

      vim.api.nvim_buf_delete(bufnr, { force = true })
      vim.fn.delete(dir, 'rf')
    end)

    it('creates a file when nothing is open and the directory exists', function()
      local fixture = connected()
      local agent = fixture.agent
      local dir = scratch()
      local path = dir .. '/new.txt'

      request(agent, 'write', 'fs/write_text_file', { sessionId = 's', path = path, content = 'hello' })

      eq('hello', table.concat(vim.fn.readfile(path), '\n'))

      vim.fn.delete(dir, 'rf')
    end)

    it('runs a command in a terminal and returns its output', function()
      local fixture = connected()
      local agent = fixture.agent

      local created = request(agent, 'new', 'terminal/create', {
        sessionId = 's',
        command = 'sh',
        args = { '-c', 'printf hello' },
      })

      local id = created.result.terminalId

      assert.is_truthy(id)

      agent:push(jsonrpc.request('wait', 'terminal/wait_for_exit', { sessionId = 's', terminalId = id }))
      assert.is_true(vim.wait(5000, function()
        return agent:reply_to('wait') ~= nil
      end, 10))

      eq(0, agent:reply_to('wait').result.exitCode)
      eq(
        { output = 'hello', truncated = false, exitStatus = { exitCode = 0 } },
        request(agent, 'out', 'terminal/output', { sessionId = 's', terminalId = id }).result
      )

      request(agent, 'release', 'terminal/release', { sessionId = 's', terminalId = id })
    end)

    it('keeps only the tail of a terminal\'s output when it is capped', function()
      local fixture = connected()
      local agent = fixture.agent

      local id = request(agent, 'new', 'terminal/create', {
        sessionId = 's',
        command = 'sh',
        args = { '-c', 'printf abcdef' },
        outputByteLimit = 4,
      }).result.terminalId

      agent:push(jsonrpc.request('wait', 'terminal/wait_for_exit', { sessionId = 's', terminalId = id }))
      assert.is_true(vim.wait(5000, function()
        return agent:reply_to('wait') ~= nil
      end, 10))

      eq(
        { output = 'cdef', truncated = true, exitStatus = { exitCode = 0 } },
        request(agent, 'out', 'terminal/output', { sessionId = 's', terminalId = id }).result
      )

      request(agent, 'release', 'terminal/release', { sessionId = 's', terminalId = id })
    end)

    it('shows a standard terminal live when its tool call comes before the output', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent
      local seen = attached(conn)

      local id = request(agent, 'new', 'terminal/create', {
        sessionId = 's',
        command = 'sh',
        args = { '-c', 'sleep 0.2; printf hello' },
        cwd = '/tmp',
      }).result.terminalId

      agent:push(fake_agent.update('s', {
        sessionUpdate = 'tool_call_update',
        toolCallId = 't1',
        status = 'in_progress',
        kind = 'execute',
        content = { { type = 'terminal', terminalId = id } },
      }))

      assert.is_true(vim.wait(5000, function()
        local text_result = replay(terminal_records(seen, 't1'))
        local exit = text_result.exit
        return exit ~= nil
      end, 10))

      local text_result = replay(terminal_records(seen, 't1'))
      local text, exit = text_result.text, text_result.exit
      local created = terminal_records(seen, 't1')[1]

      eq('hello', text)
      eq({ code = 0 }, exit)
      eq('sh -c sleep 0.2; printf hello', created.command)
      eq('/tmp', created.cwd)
      eq({}, terminal_records(seen, id))

      request(agent, 'release', 'terminal/release', { sessionId = 's', terminalId = id })
    end)

    it('catches a standard terminal up when its tool call comes after the output', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent
      local seen = attached(conn)

      local id = request(agent, 'new', 'terminal/create', {
        sessionId = 's',
        command = 'sh',
        args = { '-c', 'printf hello' },
        cwd = '/tmp',
      }).result.terminalId

      vim.wait(300)

      eq({}, terminal_records(seen, id))

      agent:push(fake_agent.update('s', {
        sessionUpdate = 'tool_call_update',
        toolCallId = 't1',
        status = 'completed',
        kind = 'execute',
        content = { { type = 'terminal', terminalId = id } },
      }))

      assert.is_true(vim.wait(1000, function()
        return #terminal_records(seen, 't1') > 0
      end, 10))

      local text_result = replay(terminal_records(seen, 't1'))
      local caught, caught_exit = text_result.text, text_result.exit

      eq(1, #terminal_records(seen, 't1'))
      eq('hello', caught)
      eq({ code = 0 }, caught_exit)

      request(agent, 'release', 'terminal/release', { sessionId = 's', terminalId = id })
    end)

    it('carries the agent\'s own metadata into a new session', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent

      run(function()
        conn:new_session({ cwd = '/w', mcp_servers = {}, meta = { permissionMode = 'plan' } })
      end)

      eq({ permissionMode = 'plan' }, agent:sent_method('session/new').params._meta)
    end)

    it('resumes a session without replaying it', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent

      local opened = run(function()
        return conn:resume_session('s7', { cwd = '/w', mcp_servers = {} })
      end)

      eq('s7', opened.id)
      eq('session/resume', agent:sent_method('session/resume').method)
    end)

    it('authenticates with a method the agent advertised', function()
      local fixture = connected()
      local conn, agent = fixture.connection, fixture.agent

      run(function()
        conn:authenticate('claude')
      end)

      eq('claude', agent.authenticated)
    end)
  end)

  it('tells the agent it can follow sub-agent sessions', function()
    local fake = require('agent_ui.servers.acp.fake_agent').new()
    local connection = Connection(fake)

    require('agent_ui.async')
      .run(function()
        connection:initialize()
      end)
      :wait()

    eq('table', type(fake:sent_method('initialize').params.clientCapabilities.subagents))
  end)

  it('returns the error when the agent refuses the requested model through both methods', function()
    local models = {}
    local conn = connected({
      ['session/set_config_option'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'Invalid value for config option model') }
      end,
      ['session/set_model'] = function(message)
        models[#models + 1] = message.params.modelId
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'unknown model') }
      end,
    }).connection

    local options, err = run(function()
      local opened = conn:new_session({ cwd = '/w' })

      return conn:use_model(opened.id, 'haiku')
    end)

    eq(nil, options)
    eq('could not use model haiku: unknown model', err)
    eq({ 'haiku' }, models)
  end)

  it('switches models using the config option advertised with category = model', function()
    local seen_config_id
    local conn = connected({
      ['session/new'] = function(message)
        return {
          jsonrpc.result(message.id, {
            sessionId = 's-custom',
            configOptions = {
              {
                id = 'llm_model',
                category = 'model',
                type = 'select',
                name = 'Model',
                currentValue = 'sonnet',
                options = { { value = 'sonnet', name = 'Sonnet' }, { value = 'haiku', name = 'Haiku' } },
              },
            },
          }),
        }
      end,
      ['session/set_config_option'] = function(message)
        seen_config_id = message.params.configId
        return {
          jsonrpc.result(message.id, {
            configOptions = {
              {
                id = 'llm_model',
                category = 'model',
                type = 'select',
                name = 'Model',
                currentValue = message.params.value,
                options = { { value = 'sonnet', name = 'Sonnet' }, { value = 'haiku', name = 'Haiku' } },
              },
            },
          }),
        }
      end,
    }).connection

    local options, err = run(function()
      local opened = conn:new_session({ cwd = '/w' })
      return conn:use_model(opened.id, 'haiku')
    end)

    eq(nil, err)
    eq('llm_model', seen_config_id)
    eq('haiku', options[1].current)
  end)

  it('cancels and replies to in-flight incoming requests on detach and evicts closed session channels', function()
    local fixture = connected()
    local conn, agent = fixture.connection, fixture.agent
    local perm_future = async.Future.new()
    local elicit_future = async.Future.new()
    local cancelled = 0
    perm_future.cancel = function()
      cancelled = cancelled + 1
    end

    conn:attach('s1', {
      permission = function()
        return perm_future
      end,
      elicitation = function()
        return elicit_future
      end,
    })
    agent:push(fake_agent.permission('s1', 'Bash', 'perm-detach'))
    agent:push(fake_agent.elicitation('s1', nil, 'elicit-detach'))

    conn:detach('s1')

    eq(1, cancelled)
    eq({ outcome = { outcome = 'cancelled' } }, agent:reply_to('perm-detach').result)
    eq({ action = 'decline' }, agent:reply_to('elicit-detach').result)

    run(function()
      conn:close_session('s1')
    end)
    eq(nil, conn._channels['s1'])
  end)

  it('preserves legacy modes transparently across config_option_update and dispatches via session/set_mode', function()
    local mode_calls = {}
    local fixture = connected({
      ['session/new'] = function(message)
        return {
          jsonrpc.result(message.id, {
            sessionId = 's-legacy',
            configOptions = {
              {
                id = 'model',
                category = 'model',
                type = 'select',
                currentValue = 'a',
                options = { { value = 'a', name = 'A' } },
              },
            },
            modes = {
              currentModeId = 'default',
              availableModes = {
                { id = 'default', name = 'Default' },
                { id = 'auto', name = 'Auto' },
              },
            },
          }),
        }
      end,
      ['session/set_mode'] = function(message)
        mode_calls[#mode_calls + 1] = message.params.modeId
        return { jsonrpc.result(message.id, {}) }
      end,
    })
    local conn, agent = fixture.connection, fixture.agent

    local opened = run(function()
      return conn:new_session({ cwd = '/w' })
    end)
    eq('mode', opened.options[2].id)
    eq('default', opened.options[2].current)

    local seen_config
    conn:attach('s-legacy', {
      event = function(event)
        if event.kind == 'config' then seen_config = event.options end
      end,
    })
    agent:push(fake_agent.update('s-legacy', {
      sessionUpdate = 'config_option_update',
      configOptions = {
        {
          id = 'model',
          category = 'model',
          type = 'select',
          currentValue = 'b',
          options = { { value = 'b', name = 'B' } },
        },
      },
    }))
    eq(2, #seen_config)
    eq('mode', seen_config[2].id)
    eq('default', seen_config[2].current)

    run(function()
      conn:set_option('s-legacy', 'mode', 'auto')
    end)
    eq({ 'auto' }, mode_calls)
  end)
end)
