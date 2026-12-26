local object = require('core.utils.object')
local Connection = require('agent_ui.servers.acp.Connection')
local Admission = require('agent_ui.session.gates.Admission')
local Session = require('agent_ui.session.Session')
local acp_config = require('agent_ui.servers.acp.config')
local async = require('agent_ui.async')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('acp.jsonrpc')
local builtin = require('agent_ui.transcript.model.content.builtin')

local eq = assert.are.same

builtin()

local function session_with(script, approve)
  local agent = fake_agent.new(script)
  local conn = Connection(agent)
  local session = Session({ key = 'h1', id = 's1', dir = '/w', connection = conn, approve = approve }):attach()

  return { session = session, agent = agent }
end

local function kinds(history)
  return vim.tbl_map(function(event)
    return event.kind
  end, history)
end

local function asking(tool)
  local prompt_id

  return {
    ['session/prompt'] = function(message)
      prompt_id = message.id
      return { fake_agent.permission('s1', tool) }
    end,
    reply = function(message)
      if message.id ~= 'perm-1' then return {} end

      return { fake_agent.chunk('s1', 'done'), jsonrpc.result(prompt_id, { stopReason = 'end_turn' }) }
    end,
  }
end

describe('agent_ui.session.Session:', function()
  describe('an edit made through the editor tools', function()
    local events = require('agent_ui.types.events')
    local EditLog = require('agent_ui.edits.EditLog')
    local K = events.KIND

    local function running_with(tools)
      local session = session_with().session

      session:transition('running')
      session:emit(events.new({ kind = K.prompt, text = 'go' }))

      for _, tool in ipairs(tools) do
        session:emit(events.new(object.extend({ kind = K.tool_call }, tool)))
      end

      return session
    end

    local function edits(session)
      session:emit(events.new({ kind = K.tool_update, id = 't1', status = 'completed' }))

      return vim.tbl_map(function(tool)
        return vim.tbl_map(function(diff)
          return diff.path .. ' ' .. diff.old .. '>' .. diff.new
        end, tool.diffs)
      end, EditLog.tools(session.log.events))
    end

    it('joins the tool call that is running, so it can be reviewed and reverted', function()
      local session = running_with({ { id = 't1', name = 'execute', status = 'in_progress' } })

      eq(true, session:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' }))
      eq(true, session:record_edit({ path = '/w/b.rs', old = 'c', new = 'd' }))
      eq({ { '/w/a.rs a>b', '/w/b.rs c>d' } }, edits(session))
    end)

    it('is not counted twice when the tool call already carries it', function()
      local session = running_with({
        {
          id = 't1',
          name = 'buffer_edit',
          status = 'in_progress',
          diffs = { { path = 'a.rs', old = 'a', new = 'b' } },
        },
      })

      eq(false, session:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' }))
      eq({ { 'a.rs a>b' } }, edits(session))
    end)

    it('names a command that ran after an edit its buffer still has unsaved', function()
      local path = vim.fn.tempname() .. '.rs'
      local buf = vim.fn.bufadd(path)

      vim.fn.writefile({ 'a' }, path)
      vim.fn.bufload(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'b' })

      local session = running_with({
        { id = 't0', category = 'execute', input = { command = 'ls' }, status = 'completed' },
        { id = 't1', status = 'completed', diffs = { { path = path, old = 'a', new = 'b' } } },
        { id = 't2', category = 'execute', input = { command = 'cargo test' }, status = 'completed' },
      })

      eq({ { command = 'cargo test', paths = { vim.fs.normalize(path) } } }, session.audit:stale_runs())

      vim.api.nvim_buf_call(buf, function()
        vim.cmd('silent write')
      end)
      eq({}, session.audit:stale_runs())
      vim.api.nvim_buf_delete(buf, { force = true })
    end)

    it('is counted as unasked unless the user was asked about that tool call', function()
      local session = running_with({
        { id = 't1', status = 'in_progress', diffs = { { path = 'a.rs', old = 'a', new = 'b' } } },
        { id = 't2', status = 'in_progress', diffs = { { path = 'b.rs', old = 'c', new = 'd' } } },
      })

      session:emit(events.permission('edit', true, { id = 't2' }))

      eq({ 't1' }, session.audit:unasked_edits())
      session:_note_unasked()
      eq(true, session.auto_edits)
    end)

    it('is not marked unasked when every edit was asked about', function()
      local session = running_with({
        { id = 't1', status = 'completed', diffs = { { path = 'a.rs', old = 'a', new = 'b' } } },
      })

      session:emit(events.permission('edit', true, { id = 't1' }))
      session:_note_unasked()
      eq(nil, session.auto_edits)
    end)

    it('waits for its tool call when it arrives first, instead of being lost', function()
      local session = running_with({})

      eq(true, session:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' }))
      session:_on_event(events.new({ kind = K.tool_call, id = 't1', name = 'execute', status = 'in_progress' }))
      vim.wait(200, function()
        return #EditLog.tools(vim.list_extend(object.deep_copy(session.log.events), {
          events.new({ kind = K.tool_update, id = 't1', status = 'completed' }),
        })) > 0
      end)

      eq({ { '/w/a.rs a>b' } }, edits(session))
    end)

    it('is kept as its own entry when the turn ends without a tool call', function()
      local session = running_with({})

      session:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' })
      session.attribution:settle(true)

      local tools = EditLog.tools(session.log.events)

      eq(1, #tools)
      eq('/w/a.rs', tools[1].diffs[1].path)
    end)

    it('is left alone when idle, and held for the turn\'s last tool call after it finished', function()
      local idle = session_with().session

      eq(false, idle:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' }))

      local done = running_with({ { id = 't1', status = 'completed' } })

      eq(true, done:record_edit({ path = '/w/a.rs', old = 'a', new = 'b' }))
      eq({}, EditLog.tools(done.log.events))
      done.attribution:settle(true)
      eq('/w/a.rs', EditLog.tools(done.log.events)[1].diffs[1].path)
    end)
  end)

  it('moves through its lifecycle only along allowed transitions', function()
    local session = session_with().session

    eq('idle', session.state)
    session:begin_load()
    eq({ 'loading', true }, { session.state, session:loading() })
    session:end_load()
    session:begin_replay()
    eq('reloading', session.state)
    session:end_replay(true)
    eq({ 'idle', false }, { session.state, session:loading() })

    local ok, err = pcall(session.begin_replay, session:transition('running'))

    eq(false, ok)
    assert.is_truthy(tostring(err):find('cannot go from running to reloading', 1, true))

    session:transition('closed')
    eq(false, pcall(session.transition, session, 'idle'))
  end)

  it('gives an agent with no system prompt its instructions with the first prompt that lands, once', function()
    local fixture = session_with({
      ['session/prompt'] = fake_agent.replying('ok'),
    })
    local session, agent = fixture.session, fixture.agent

    session.agent = { system = 'be brief' }
    session:prompt('one'):wait()
    session:prompt('two'):wait()

    local prompts = vim.tbl_filter(function(message)
      return message.method == 'session/prompt'
    end, agent.sent)

    eq('<agent-instructions>be brief</agent-instructions>', prompts[1].params.prompt[1].text)
    eq('two', prompts[2].params.prompt[#prompts[2].params.prompt].text)
    eq(1, #prompts[2].params.prompt)

    local taking_fixture = session_with({ ['session/prompt'] = fake_agent.replying('ok') })
    local taking, sent = taking_fixture.session, taking_fixture.agent

    taking.agent = { system = 'be brief' }
    taking.connection.agent_capabilities = { sessionCapabilities = { systemPrompt = {} } }
    taking:prompt('one'):wait()

    eq(1, #sent:sent_method('session/prompt').params.prompt)
  end)

  it('adds instructions for content the session has used', function()
    local fixture = session_with({ ['session/prompt'] = fake_agent.replying('ok') })
    local session, agent = fixture.session, fixture.agent
    local events = require('agent_ui.types.events')

    session.agent = { system = 'be brief' }
    session.history = { { kind = events.KIND.tool_call, category = 'execute' } }
    session:prompt('one'):wait()

    local prompt = agent:sent_method('session/prompt').params.prompt[1].text

    assert.is_truthy(prompt:find('be brief', 1, true))
    assert.is_truthy(prompt:find('Keep terminal commands and output verbatim', 1, true))
  end)

  it('runs a turn, joining the reply and recording the history', function()
    local session = session_with({
      ['session/prompt'] = function(message)
        return {
          fake_agent.chunk('s1', 'hello '),
          fake_agent.chunk('s1', 'world'),
          jsonrpc.result(message.id, { stopReason = 'end_turn' }),
        }
      end,
    }).session

    local result = session:prompt('hi'):wait()

    eq('hello world', result.text)
    eq('end_turn', result.stop_reason)
    eq({ 'prompt', 'message', 'stop' }, kinds(session.history))
    eq('hello world', session.history[2].text)
    eq('idle', session.state)
  end)

  it('sends the context block ahead of the prompt', function()
    local fixture = session_with()
    local session, agent = fixture.session, fixture.agent

    session
      :prompt('hi', require('agent_ui.types.content').context({ where = '<editor-context>here</editor-context>' }))
      :wait()

    eq({
      { type = 'text', text = '<editor-context>here</editor-context>' },
      { type = 'text', text = 'hi' },
    }, agent:sent_method('session/prompt').params.prompt)
    eq('hi', session.history[1].text)
  end)

  it('tells subscribers about each event until they unsubscribe', function()
    local session = session_with().session
    local seen = {}
    local unsubscribe = session:subscribe(function(event, s)
      seen[#seen + 1] = event.kind .. '@' .. s.key
    end)

    session:prompt('one'):wait()
    unsubscribe()
    session:prompt('two'):wait()

    eq({ 'prompt@h1', 'message@h1', 'stop@h1' }, seen)
  end)

  it('refuses a second prompt while a turn runs', function()
    local session = session_with({
      ['session/prompt'] = function()
        return {}
      end,
    }).session

    session:prompt('one')

    local task, err = session:prompt('two')

    eq(nil, task)
    assert.is_truthy(tostring(err):find('already running', 1, true))
  end)

  it('cancels the running turn', function()
    local prompt_id
    local fixture = session_with({
      ['session/prompt'] = function(message)
        prompt_id = message.id
        return {}
      end,
      ['session/cancel'] = function()
        return { jsonrpc.result(prompt_id, { stopReason = 'cancelled' }) }
      end,
    })
    local session, agent = fixture.session, fixture.agent
    local task = session:prompt('long')

    vim.wait(1000, function()
      return prompt_id ~= nil
    end)
    session:cancel()

    eq('cancelled', task:wait().stop_reason)
    eq('s1', agent:sent_method('session/cancel').params.sessionId)
  end)

  describe('cancelling a turn', function()
    local function held(cancel)
      local ids = {}

      return {
        ids = ids,
        handlers = {
          ['session/prompt'] = function(message)
            ids[#ids + 1] = message.id
            return {}
          end,
          ['session/cancel'] = function()
            return cancel or {}
          end,
        },
      }
    end

    local function start(cancel)
      local ids_result = held(cancel)
      local ids, script = ids_result.ids, ids_result.handlers
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)

      return { session = session, agent = agent, ids = ids }
    end

    local function prompt_texts(agent)
      local out = {}

      for _, message in ipairs(agent.sent) do
        if message.method == 'session/prompt' then out[#out + 1] = message.params.prompt[1].text end
      end

      return out
    end

    local function stops(session)
      return vim.tbl_filter(function(event)
        return event.kind == 'stop'
      end, session.history)
    end

    it('shows the stop block and cancelling state at once, before the agent answers', function()
      local session = start().session

      session:cancel()

      eq(false, session:running())
      eq('cancelling', session.state)
      eq(false, session:idle())
      eq({ kind = 'stop', reason = 'cancelled' }, session.history[#session.history])
    end)

    it('drops the updates the cancelled turn still sends', function()
      local session_result = start()
      local session, agent = session_result.session, session_result.agent

      session:cancel()
      agent:push(fake_agent.chunk('s1', 'late'))

      eq(
        nil,
        vim.tbl_filter(function(event)
          return event.kind == 'message' and event.text == 'late'
        end, session.history)[1]
      )
    end)

    it('holds a prompt sent after the cancel, then sends it when the agent answers', function()
      local session_result = start()
      local session, agent, ids = session_result.session, session_result.agent, session_result.ids

      session:cancel()

      eq('queued', session:submit('second').how)
      eq({ 'second' }, session:queued())
      eq({ 'first' }, prompt_texts(agent))

      agent:push(jsonrpc.result(ids[1], { stopReason = 'cancelled' }))
      vim.wait(500, function()
        return #prompt_texts(agent) == 2
      end)

      eq({ 'first', 'second' }, prompt_texts(agent))
      eq({}, session:queued())
    end)

    it('does not show a second stop block when the agent answers', function()
      local session_result = start()
      local session, agent, ids = session_result.session, session_result.agent, session_result.ids

      session:cancel()
      agent:push(jsonrpc.result(ids[1], { stopReason = 'cancelled' }))
      vim.wait(500, function()
        return session:idle()
      end)

      eq(1, #stops(session))
    end)

    it('ignores late output after a cancellation timeout and accepts the next turn', function()
      local session_result = start()
      local session, agent, ids = session_result.session, session_result.agent, session_result.ids
      session.connection.CANCEL_GRACE_MS = 10
      session:cancel()
      assert.is_true(vim.wait(500, function()
        return session:idle()
      end))
      local count = #session.history
      agent:push(fake_agent.chunk(session.id, 'stale'), jsonrpc.result(ids[1], { stopReason = 'cancelled' }))
      eq(count, #session.history)
      local next_turn = session:prompt('second')
      assert.is_true(vim.wait(500, function()
        return #ids == 2
      end))
      agent:push(fake_agent.chunk(session.id, 'fresh'), jsonrpc.result(ids[2], { stopReason = 'end_turn' }))
      eq('fresh', next_turn:wait().text)
    end)

    it('shows no error when the grace expires after a cancel', function()
      local session = start().session

      session.connection.CANCEL_GRACE_MS = 10
      session:cancel()
      vim.wait(500, function()
        return session:idle()
      end)

      eq(1, #stops(session))
      eq(
        {},
        vim.tbl_filter(function(event)
          return event.kind == 'error'
        end, session.history)
      )
      eq(true, session:idle())
    end)
  end)

  it('does not grant a sibling shell access from a late answer to a cancelled request', function()
    local permissions = require('agent_ui.permissions')
    local answer = async.Future.new()
    local approve = permissions.new({
      allow_exec = false,
      ask = function()
        return answer
      end,
    })
    local session = session_with({}, approve).session
    local gate = session.permissions
    local req = { tool = 'shell', choices = { { kind = 'allow_once' }, { kind = 'reject_once' } } }
    local reply = gate:request(req)
    gate:cancel_all()
    answer:set_result('allow_always')
    async.drain()
    eq('cancelled', reply.result.kind)
    eq({}, gate:grants())
    local sibling = permissions.new({ allow_exec = false })
    eq('reject_once', sibling({ tool = 'shell', grants = gate.state }).kind)
    local unnamed = gate:request({ tool = '', choices = req.choices })
    async.drain()
    eq('cancelled', unnamed.result.kind)
    eq({}, gate:grants())

    local accepted = gate:request(req)
    async.drain()
    eq('allow_once', accepted.result.kind)
    eq('allow_once', sibling({ tool = 'shell', grants = gate.state }).kind)
    session:shutdown()
  end)

  describe('resuming a pooled turn after permission', function()
    local admission, first, second, transport, answer, task

    before_each(function()
      answer = async.Future.new()
      local fixture = session_with(asking('Bash'), function()
        return answer
      end)
      first, transport = fixture.session, fixture.agent
      second = session_with().session
      second.key = 'h2'
      first.endpoint_pool, second.endpoint_pool = 'local', 'local'
      local sessions = { first, second }
      admission = Admission({
        store = {
          each = function(visit)
            for _, session in ipairs(sessions) do
              visit(session)
            end
          end,
          EVENT = { event = 'event', close = 'close' },
          on = function(name, listener)
            if name == 'close' then
              return function() end
            end
            return second:subscribe(function(event)
              listener(second, event)
            end)
          end,
        },
        limit = function()
          return 2
        end,
        pool_of = function(session)
          return session.endpoint_pool
        end,
        pool_limit = function()
          return 1
        end,
      }):register_events()
      local function can_start(session)
        return admission:allows(session)
      end
      first.admit = can_start
      task = first:prompt('check')
      assert.is_true(vim.wait(500, function()
        return #first:waiting() == 1
      end))
      assert.is_true(admission:allows(second))
      second:transition('running')
      answer:set_result('allow_once')
      async.drain()
      eq({}, first:waiting())
      assert.is_nil((transport:reply_to('perm-1')))
      eq(false, task.done)
    end)

    after_each(function()
      admission:cleanup()
      first:shutdown()
      second:shutdown()
    end)

    it('delivers the decision when the other worker stops even at the global turn limit', function()
      local function get_limit()
        return 1
      end
      admission.limit = get_limit
      second:transition('idle')
      second:emit({ kind = 'stop', reason = 'end_turn' })
      eq('end_turn', task:wait(500).stop_reason)
      eq('allow', transport:selected())
      eq(nil, next(first.pending))
    end)

    it('cancels without replaying a deferred approval after the slot opens', function()
      first:cancel()
      async.drain()
      second:transition('idle')
      admission:release()
      async.drain()
      eq(nil, next(first.pending))
      eq('cancelled', transport:reply_to('perm-1').result.outcome.outcome)
      eq(1, #first.permissions:decisions())
      eq('cancelled', first.permissions:decisions()[1].kind)
    end)

    it('drops a deferred decision on shutdown', function()
      first:shutdown()
      second:transition('idle')
      admission:release()
      async.drain()
      eq(nil, next(first.pending))
      eq(nil, transport:selected())
      eq('closed', first.state)
    end)
  end)

  it('asks approve for permissions and answers with the matching option', function()
    local asked
    local fixture = session_with(asking('Bash'), function(request)
      asked = request
      return 'allow_always'
    end)
    local session, agent = fixture.session, fixture.agent

    local result = session:prompt('hi'):wait()

    eq('Bash', asked.tool)
    eq(session, asked.session)
    eq('always', agent:selected())
    eq({ { tool = 'Bash', allowed = true } }, result.permissions)
    eq({ kind = 'permission', tool = 'Bash', allowed = true, id = 't1' }, session.history[2])
  end)

  it('waits for an approve that answers later', function()
    local answer = async.Future.new()
    local fixture = session_with(asking('Bash'), function()
      return answer
    end)
    local session, agent = fixture.session, fixture.agent
    local task = session:prompt('hi')

    vim.wait(50, function()
      return false
    end)
    eq(false, task.done)

    answer:set_result('reject_once')
    async.drain()

    eq({ { tool = 'Bash', allowed = false } }, task:wait().permissions)
    eq('reject', agent:selected())
  end)

  it('rejects when approve fails', function()
    local fixture = session_with(asking('Bash'), function()
      error('boom')
    end)
    local session, agent = fixture.session, fixture.agent

    session:prompt('hi'):wait()

    eq('reject', agent:selected())
  end)

  it('names tool updates after their tool call', function()
    local session = session_with({
      ['session/prompt'] = function(message)
        return {
          fake_agent.update('s1', {
            sessionUpdate = 'tool_call',
            toolCallId = 't1',
            title = 'Read',
            _meta = { claudeCode = { toolName = 'Read' } },
          }),
          fake_agent.update('s1', { sessionUpdate = 'tool_call_update', toolCallId = 't1', status = 'completed' }),
          jsonrpc.result(message.id, { stopReason = 'end_turn' }),
        }
      end,
    }).session

    session:prompt('hi'):wait()

    eq('Read', session.history[3].name)
  end)

  it('records a failed turn and fails its task', function()
    local session = session_with({
      ['session/prompt'] = function(message)
        return { jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, 'not logged in') }
      end,
    }).session

    local turn, err = session:prompt('hi'):wait()

    eq(nil, turn)
    assert.is_truthy(tostring(err):find('not logged in', 1, true))
    eq({ kind = 'error', message = 'not logged in' }, session.history[2])
    eq('idle', session.state)
  end)

  it('closes when the agent exits, and says so', function()
    local fixture = session_with()
    local session, agent = fixture.session, fixture.agent

    agent:exit(1)

    eq('closed', session.state)
    eq({ kind = 'error', message = 'agent exited with code 1' }, session.history[1])

    eq({ nil, 'this session is closed' }, { session:prompt('hi') })
  end)

  it('hands a lost session to its owner, and takes it back on a new connection', function()
    local agent = fake_agent.new()
    local session
    local lost

    session = Session({
      key = 'h1',
      id = 's1',
      dir = '/w',
      connection = Connection(agent),
      on_lost = function(s, reason)
        lost = { session = s, reason = reason }
      end,
    }):attach()

    agent:exit(2)

    eq('lost', session.state)
    eq(session, lost.session)
    assert.is_truthy(lost.reason:find('code 2', 1, true))
    eq({}, session.history)
    eq({ nil, 'this session is restarting' }, { session:prompt('hi') })

    local replacement = fake_agent.new()

    eq(session, session:reattach(Connection(replacement)))
    eq('idle', session.state)
    eq('end_turn', session:prompt('after'):wait().stop_reason)
    eq(1, replacement:count('session/prompt'))
  end)

  it('cancels an in-flight permission ask when it is lost', function()
    local answer = async.Future.new()
    local lost = false
    local agent = fake_agent.new({
      ['session/prompt'] = function()
        return { fake_agent.permission('s1', 'Edit') }
      end,
    })
    local session = Session({
      key = 'h1',
      id = 's1',
      dir = '/w',
      connection = Connection(agent),
      approve = function()
        return answer
      end,
      on_lost = function()
        lost = true
      end,
    }):attach()

    session:prompt('edit')
    vim.wait(500, function()
      return next(session.permissions.pending) ~= nil
    end)

    agent:exit(1)

    eq(true, lost)
    eq({}, session:waiting())
    eq(nil, next(session.permissions.pending))
    eq(1, #vim.tbl_filter(function(event)
      return event.kind == 'permission' and event.cancelled
    end, session.history))
  end)

  it('keeps the title the agent gives it', function()
    local fixture = session_with()
    local session, agent = fixture.session, fixture.agent

    agent:push(fake_agent.update('s1', { sessionUpdate = 'session_info_update', title = 'Rename x' }))

    eq('Rename x', session.title)
  end)

  it('takes the title the agent stored when it sends none, once a turn ends', function()
    local fixture = session_with()
    local session, agent = fixture.session, fixture.agent

    async
      .run(function()
        session.connection:initialize()
      end)
      :wait()
    agent.stored = { { sessionId = 's1', title = 'Locating Connection definition' } }
    session:prompt('find Connection'):wait()
    vim.wait(500, function()
      return session.title ~= nil
    end)

    eq('Locating Connection definition', session.title)
    eq(1, agent:count('session/list'))

    session:prompt('again'):wait()
    async.drain()

    eq(1, agent:count('session/list'))
  end)

  it('keeps a title it has over a later one, and never asks an agent that cannot list', function()
    local fixture = session_with()
    local session, agent = fixture.session, fixture.agent

    agent:push(fake_agent.update('s1', { sessionUpdate = 'session_info_update', title = 'From the agent' }))

    assert.is_false(session:adopt_title('Stored'))
    eq('From the agent', session.title)

    local other_fixture = session_with({
      initialize = function(message)
        return { jsonrpc.result(message.id, { protocolVersion = 1, agentCapabilities = {} }) }
      end,
    })
    local other, quiet = other_fixture.session, other_fixture.agent

    async
      .run(function()
        other.connection:initialize()
      end)
      :wait()
    other:prompt('hi'):wait()
    async.drain()

    eq(0, quiet:count('session/list'))
    eq(nil, other.title)
  end)

  describe('queue and interrupt', function()
    local function held()
      local ids = {}

      return {
        ids = ids,
        handlers = {
          ['session/prompt'] = function(message)
            ids[#ids + 1] = message.id
            return {}
          end,
        },
      }
    end

    local function finish(agent, id, reason)
      agent:push(jsonrpc.result(id, { stopReason = reason or 'end_turn' }))
    end

    local function prompt_texts(agent)
      local out = {}

      for _, message in ipairs(agent.sent) do
        if message.method == 'session/prompt' then out[#out + 1] = message.params.prompt[1].text end
      end

      return out
    end

    it('queues while a turn runs, and sends the next one when the turn ends', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)
      session:enqueue('second')
      session:enqueue('third')

      eq({ 'second', 'third' }, session:queued())
      eq({ 'first' }, prompt_texts(agent))

      finish(agent, ids[1])
      vim.wait(500, function()
        return #ids == 2
      end)

      eq({ 'first', 'second' }, prompt_texts(agent))
      eq({ 'third' }, session:queued())
    end)

    it('hands back what was queued when the turn fails, instead of leaving it stuck', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent
      local returned

      local reason

      session:subscribe(function(event)
        if event.kind == 'returned' then
          returned, reason = event.texts, event.reason
        end
      end)
      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)
      session:enqueue('second')
      session:enqueue('third')

      agent:push(jsonrpc.error(ids[1], jsonrpc.INTERNAL_ERROR, 'Insufficient account funds'))
      vim.wait(500, function()
        return returned ~= nil
      end)

      eq({ 'second', 'third' }, returned)
      eq(Session.RETURNED.failed, reason)
      eq({}, session:queued())
      eq({ 'first' }, prompt_texts(agent))
      eq('idle', session.state)
    end)

    it('sends right away when queued while idle', function()
      local fixture = session_with()
      local session, agent = fixture.session, fixture.agent

      session:enqueue('now')
      vim.wait(500, function()
        return #prompt_texts(agent) == 1
      end)

      eq({ 'now' }, prompt_texts(agent))
      eq({}, session:queued())
    end)

    it('hands back what was queued on interrupt, and sends nothing after the cancelled turn', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers

      script['session/cancel'] = function()
        return { jsonrpc.result(ids[1], { stopReason = 'cancelled' }) }
      end

      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent
      local notified = 0

      session:subscribe(function(event)
        if event.kind == 'queue' then notified = notified + 1 end
      end)
      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)
      session:enqueue('second')

      eq({ 'second' }, session:cancel())
      vim.wait(200)

      eq({}, session:queued())
      eq({ 'first' }, prompt_texts(agent))
      eq(true, notified >= 2)
      eq(
        false,
        vim.tbl_contains(
          vim.tbl_map(function(event)
            return event.kind
          end, session.history),
          'queue'
        )
      )
    end)

    it('answers an open permission request with cancelled on interrupt, and closes its prompt', function()
      local dismissed = false
      local prompt_id
      local fixture = session_with({
        ['session/prompt'] = function(message)
          prompt_id = message.id
          return { fake_agent.permission('s1', 'Edit') }
        end,
      }, function()
        local answer = async.Future.new()
        answer.dismiss = function()
          dismissed = true
        end
        return answer
      end)
      local session, agent = fixture.session, fixture.agent

      session:prompt('edit it')
      vim.wait(500, function()
        return prompt_id ~= nil and next(session.pending) ~= nil
      end)
      session:cancel()

      local function reply()
        return agent:find(function(message)
          return message.id == 'perm-1' and message.result ~= nil
        end)
      end

      vim.wait(500, function()
        return reply() ~= nil
      end)

      eq({ outcome = { outcome = 'cancelled' } }, reply().result)
      eq(true, dismissed)
      eq(
        { kind = 'permission', tool = 'Edit', allowed = false, id = 't1', cancelled = true },
        session.history[#session.history]
      )
      eq(nil, next(session.pending))
    end)

    it('lists the permission requests it is waiting on, announcing when that changes', function()
      local answer = async.Future.new()
      local announced = 0
      local session = session_with({
        ['session/prompt'] = function()
          return { fake_agent.permission('s1', 'Edit') }
        end,
      }, function()
        return answer
      end).session

      session:subscribe(function(event)
        if event.kind == 'waiting' then announced = announced + 1 end
      end)
      session:prompt('edit')
      vim.wait(500, function()
        return #session:waiting() == 1
      end)

      eq({ { kind = 'permission', tool = 'Edit', id = 't1', title = 'Edit' } }, session:waiting())

      answer:set_result('allow_once')
      async.drain()

      eq({}, session:waiting())
      eq(2, announced)
    end)

    it('steers the running turn when the agent supports it', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers

      script[Connection.STEER_METHOD] = function(message)
        return { jsonrpc.result(message.id, { outcome = 'injected' }) }
      end

      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session.connection.extensions = { steering = { supported = true } }
      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)

      local result = session:steer('look at b instead'):wait()
      local steer = agent:sent_method(Connection.STEER_METHOD)

      eq(true, result)
      eq('look at b instead', steer.params.prompt[1].text)
      eq('promptRequired', steer.params._meta.steering.idleBehavior)
      eq({ kind = 'prompt', text = 'look at b instead', steered = true }, session.history[#session.history])
      eq({}, session:queued())
    end)

    it('steers at the next editor tool call when the agent cannot steer', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)

      local task = session:steer('look at b instead')
      local notes = session:steering():take()

      eq(true, task:wait())
      eq(1, #notes)
      assert.truthy(notes[1]:find('<steer>', 1, true))
      assert.truthy(notes[1]:find('look at b instead', 1, true))
      eq({ kind = 'prompt', text = 'look at b instead', steered = true }, session.history[#session.history])
      eq({}, session:steering():take())
      eq({}, session:queued())
      assert.is_nil(agent:sent_method(Connection.STEER_METHOD))
    end)

    it('sends an emulated steer as the next prompt when the turn ends before a tool call', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)

      local task = session:steer('follow up')

      finish(agent, ids[1])

      eq(false, task:wait())
      vim.wait(500, function()
        return #prompt_texts(agent) == 2
      end)

      eq({ 'first', 'follow up' }, prompt_texts(agent))
      eq(2, #vim.tbl_filter(function(event)
        return event.kind == 'prompt'
      end, session.history))
      eq(nil, session.history[#session.history].steered)
    end)

    it('hands an emulated steer back with the queue when the turn is interrupted', function()
      local ids_result = held()
      local ids, script = ids_result.ids, ids_result.handlers
      local session = session_with(script).session

      session:prompt('first')
      vim.wait(500, function()
        return #ids == 1
      end)
      session:steer('never mind')

      eq({ 'never mind' }, session:cancel())
      eq({}, session:steering():take())
    end)

    it('sends a steer as a normal prompt when the turn ended first, recording it once', function()
      local fixture = session_with({
        [Connection.STEER_METHOD] = function(message)
          return { jsonrpc.result(message.id, { outcome = 'promptRequired' }) }
        end,
      })
      local session, agent = fixture.session, fixture.agent

      session.connection.extensions = { steering = { supported = true } }
      session.state = 'running'

      local task = session:steer('follow up')

      session.state = 'idle'
      task:wait()
      vim.wait(500, function()
        return #prompt_texts(agent) == 1
      end)

      eq({ 'follow up' }, prompt_texts(agent))
      eq(1, #vim.tbl_filter(function(event)
        return event.kind == 'prompt'
      end, session.history))
      eq(nil, session.history[1].steered)
    end)
  end)

  describe('modes, options and commands', function()
    local OPTIONS = {
      {
        id = 'mode',
        category = 'mode',
        type = 'select',
        currentValue = 'default',
        options = {
          { value = 'default', name = 'Manual' },
          { value = 'acceptEdits', name = 'Accept edits' },
          { value = 'plan', name = 'Plan' },
        },
      },
      {
        id = 'model',
        category = 'model',
        type = 'select',
        currentValue = 'opus',
        options = { { group = 'g', name = 'Claude', options = { { value = 'opus', name = 'Opus' } } } },
      },
    }

    local function configured(script)
      local fixture = session_with(script)
      local session, agent = fixture.session, fixture.agent

      session:configure(acp_config.options(object.deep_copy(OPTIONS)))

      return { session = session, agent = agent }
    end

    it('reads the mode and model from config options, including grouped choices', function()
      local session = configured().session

      eq({ id = 'default', name = 'Manual' }, session:mode())
      eq('Opus', session:choice('model').name)
      eq(3, #session:mode_choices())
    end)

    it('keeps option, mode and command updates as state, out of the history', function()
      local session_result = configured()
      local session, agent = session_result.session, session_result.agent
      local seen = {}

      session:subscribe(function(event)
        seen[#seen + 1] = event.kind
      end)
      agent:push(fake_agent.update('s1', { sessionUpdate = 'current_mode_update', currentModeId = 'plan' }))
      agent:push(fake_agent.update('s1', {
        sessionUpdate = 'available_commands_update',
        availableCommands = { { name = 'review', description = 'review changes' } },
      }))

      eq('Plan', session:mode().name)
      eq('review', session.commands[1].name)
      eq({}, session.history)
      eq({ 'mode', 'commands' }, seen)
    end)

    it('sets an option through session/set_config_option and takes the options it returns', function()
      local returned = object.deep_copy(OPTIONS)

      returned[1].currentValue = 'plan'

      local session_result = configured({
        ['session/set_config_option'] = function(message)
          return { jsonrpc.result(message.id, { configOptions = returned }) }
        end,
      })
      local session, agent = session_result.session, session_result.agent

      session:set_mode('plan'):wait()

      local sent = agent:sent_method('session/set_config_option').params

      eq({ 'mode', 'plan' }, { sent.configId, sent.value })
      eq('Plan', session:mode().name)
    end)

    it('uses session/set_mode for agents that only have modes', function()
      local fixture = session_with({
        ['session/new'] = function(message)
          return {
            jsonrpc.result(message.id, {
              sessionId = 's-modes',
              modes = {
                currentModeId = 'ask',
                availableModes = { { id = 'ask', name = 'Ask' }, { id = 'code', name = 'Code' } },
              },
            }),
          }
        end,
      })
      local session, agent = fixture.session, fixture.agent
      local opened = async
        .run(function()
          return session.connection:new_session({ cwd = '/w' })
        end)
        :wait()
      session.id = opened.id
      session:configure(opened.options)
      session:cycle_mode():wait()

      eq('code', agent:sent_method('session/set_mode').params.modeId)
      eq('Code', session:mode().name)
    end)

    it('cycles through the modes, wrapping around', function()
      local session = configured().session
      local seen = {}

      session.set_mode = function(_, id)
        seen[#seen + 1] = id
        for _, option in ipairs(session.options) do
          if option.id == 'mode' then option.current = id end
        end
      end

      for _ = 1, 3 do
        session:cycle_mode()
      end

      eq({ 'acceptEdits', 'plan', 'default' }, seen)
    end)
  end)

  describe('sub-agents', function()
    local function spawn(agent)
      agent:push(
        fake_agent.update(
          's1',
          { sessionUpdate = 'subagent_update', sessionId = 'c1', title = 'Explore', state = { state = 'running' } }
        )
      )
    end

    it('follows a child session, filing its work under the tool call that started it', function()
      local fixture = session_with()
      local session, agent = fixture.session, fixture.agent

      spawn(agent)
      agent:push(fake_agent.update('c1', { sessionUpdate = 'session_message', messageId = 'task1', content = {} }))
      agent:push(
        fake_agent.update(
          'c1',
          { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'two files' } }
        )
      )
      agent:push(fake_agent.update('s1', {
        sessionUpdate = 'subagent_update',
        sessionId = 'c1',
        state = { state = 'idle', stopReason = 'end_turn' },
      }))

      eq({ { kind = 'message', text = 'two files', parent = 'task1' } }, session.history)
      eq({
        id = 'c1',
        tool = 'task1',
        title = 'Explore',
        state = 'idle',
        stop = 'end_turn',
        summary = 'two files',
        done = true,
      }, session.children.c1)
    end)

    it('wakes with a new turn when a child finishes after the turn ended', function()
      local fixture = session_with({
        ['session/prompt'] = function(message)
          return {
            fake_agent.update('s1', {
              sessionUpdate = 'subagent_update',
              sessionId = 'c1',
              title = 'Explore',
              state = { state = 'running' },
            }),
            jsonrpc.result(message.id, { stopReason = 'end_turn' }),
          }
        end,
      })
      local session, agent = fixture.session, fixture.agent

      session:prompt('go'):wait()

      eq(1, agent:count('session/prompt'))

      agent:push(fake_agent.update('s1', {
        sessionUpdate = 'subagent_update',
        sessionId = 'c1',
        state = { state = 'idle', stopReason = 'end_turn' },
      }))

      vim.wait(1500, function()
        return agent:count('session/prompt') == 2
      end)

      eq(2, agent:count('session/prompt'))

      local last = agent.sent[#agent.sent]
      local text = last.params.prompt[1].text

      assert.is_truthy(text:find('[agent_ui]', 1, true))
      assert.is_truthy(text:find('Explore', 1, true))
      assert.is_truthy(text:find('end_turn', 1, true))
    end)

    it('takes the tool call from the child\'s own updates when it has no delegation message', function()
      local fixture = session_with()
      local session, agent = fixture.session, fixture.agent

      spawn(agent)
      agent:push(fake_agent.update('c1', {
        sessionUpdate = 'tool_call',
        toolCallId = 'inner',
        title = 'ls',
        _meta = { claudeCode = { toolName = 'Bash', parentToolUseId = 'task1' } },
      }))
      agent:push(
        fake_agent.update('c1', { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'done' } })
      )

      eq('task1', session.history[1].parent)
      eq('task1', session.history[2].parent)
    end)

    it('asks the child\'s permission requests through the parent, and stops listening when closed', function()
      local asked
      local fixture = session_with({}, function(request)
        asked = request.tool
        return 'allow_once'
      end)
      local session, agent = fixture.session, fixture.agent

      spawn(agent)
      agent:push(fake_agent.permission('c1', 'Bash', 'perm-c1'))

      eq('Bash', asked)
      eq(
        'allow',
        agent:find(function(message)
          return message.id == 'perm-c1' and message.result ~= nil
        end).result.outcome.optionId
      )

      session:close()
      agent:push(
        fake_agent.update('c1', { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'late' } })
      )
      eq(
        nil,
        vim.tbl_filter(function(event)
          return event.text == 'late'
        end, session.history)[1]
      )
    end)
  end)

  describe('submit', function()
    local events = require('agent_ui.types.events')

    local function submitting(state, admit)
      local session = session_with().session
      local calls = {}

      session.admit = admit
      session.prompt = function(_, text)
        calls[#calls + 1] = 'prompt:' .. text

        return 'task'
      end
      session.enqueue = function(_, text)
        calls[#calls + 1] = 'enqueue:' .. text

        return session
      end
      session.steer = function(_, text)
        calls[#calls + 1] = 'steer:' .. text

        return session._steered
      end

      if state ~= 'idle' then session:transition(state) end

      return { session = session, calls = calls }
    end

    it('starts a turn when idle and admitted', function()
      local session_result = submitting('idle')
      local session, calls = session_result.session, session_result.calls
      local sent = session:submit('go')

      eq({ 'started', 'task' }, { sent.how, sent.task })
      eq({ 'prompt:go' }, calls)
    end)

    it('queues when the session is loading, or is not admitted a turn slot', function()
      local session_result = submitting('loading')
      local loading, loading_calls = session_result.session, session_result.calls
      local refused_fixture = submitting('idle', function()
        return false
      end)
      local refused, refused_calls = refused_fixture.session, refused_fixture.calls

      eq('queued', loading:submit('a').how)
      eq({ 'enqueue:a' }, loading_calls)
      eq('queued', refused:submit('b').how)
      eq({ 'enqueue:b' }, refused_calls)
    end)

    it('queues behind a running turn unless asked to steer, and then steers when it can', function()
      local session_result = submitting('running')
      local running, calls = session_result.session, session_result.calls

      eq('queued', running:submit('a').how)
      eq({ 'enqueue:a' }, calls)

      running._steered = 'task'
      eq('steered', running:submit('b', nil, { steer = true }).how)
      running._steered = nil
      eq('queued', running:submit('c', nil, { steer = true }).how)
      eq({ 'enqueue:a', 'steer:b', 'steer:c' }, calls)
    end)

    it('says why nothing was sent', function()
      local session = submitting('idle').session

      session.prompt = function()
        return nil, 'boom'
      end

      local sent, err = session:submit('go')

      assert.is_nil(sent)
      eq('boom', err)
      assert.is_truthy(events.KIND)
    end)
  end)

  it('reports no usage before the agent has sent any', function()
    local session = session_with().session

    assert.is_nil(session:usage())
  end)

  it('reports the latest usage event of the session itself', function()
    local session = session_with().session

    session:emit({ kind = 'usage', used = 1, size = 100 })
    session:emit({ kind = 'usage', used = 2, size = 100 })

    eq(2, session:usage().used)
  end)

  it('skips usage events that came from a sub-agent', function()
    local session = session_with().session

    session:emit({ kind = 'usage', used = 1, size = 100 })
    session.history[#session.history + 1] = { kind = 'usage', used = 9, size = 100, parent = 's1' }

    eq(1, session:usage().used)
  end)

  it('reports nothing when only sub-agents have reported usage', function()
    local session = session_with().session

    session.history[#session.history + 1] = { kind = 'usage', used = 9, size = 100, parent = 's1' }

    assert.is_nil(session:usage())
  end)
end)

describe('agent_ui.session.Session revert of a relative diff path:', function()
  local made, dir, bufnr

  before_each(function()
    made = vim.fn.tempname()
    vim.fn.mkdir(made, 'p')
    dir = vim.uv.fs_realpath(made)
    vim.fn.writefile({ 'local a = 1', 'local b = 2', 'local c = 3' }, dir .. '/a.lua')
    vim.cmd('edit ' .. vim.fn.fnameescape(dir .. '/a.lua'))
    bufnr = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { 'local b = NEW' })
  end)

  after_each(function()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(made, 'rf')
  end)

  it('finds the unsaved buffer through the session dir, not the process cwd', function()
    local session = Session({
      key = 'h1',
      id = 's1',
      dir = dir,
      connection = Connection(fake_agent.new()),
    })
    local plan = session.edits:revert_plan({
      { id = 't1', diffs = { { path = 'a.lua', old = 'local b = 2', new = 'local b = NEW' } } },
    })

    eq(1, plan.undone)
    eq({}, plan.skipped)
    eq(1, #plan.files)
    eq({ 'local a = 1', 'local b = 2', 'local c = 3' }, plan.files[1].new_lines)
  end)
end)
