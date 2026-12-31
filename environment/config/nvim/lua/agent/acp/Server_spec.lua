local object = require('core.utils.object')
local Acp = require('agent.acp.Server')
local env = require('agent.testing.env')
local fs = require('core.system.fs')
local store = require('agent.store')
local suspend = require('agent.suspend')
local paused_turn = require('acp.paused_turn')
local FakeModel = require('agent.models.FakeModel')

local eq = assert.are.same

local function build_fake_model()
  return FakeModel({
    name = 'fake',
    turns = { { blocks = { { text = 'hi there' } } } },
    script = { requests = 0 },
    leader = true,
    env = env.freeze(),
  })
end

local function start_server(model, tools)
  local sent = {}
  local acp = Acp({
    send = function(message)
      sent[#sent + 1] = message
    end,
    model = model or build_fake_model,
    tools = tools,
  })
  local counter = 0

  local function call(method, params)
    counter = counter + 1

    local id = counter

    acp:receive({ jsonrpc = '2.0', id = id, method = method, params = params })
    vim.wait(2000, function()
      for _, message in ipairs(sent) do
        if message.id == id then return true end
      end
    end, 5)

    for _, message in ipairs(sent) do
      if message.id == id then return message end
    end
  end

  acp:receive({ jsonrpc = '2.0', id = 0, method = 'initialize', params = { protocolVersion = 1 } })

  return { server = acp, sent = sent, call = call }
end

local function filter_updates(sent, kind)
  local out = {}

  for _, message in ipairs(sent) do
    local update = message.method == 'session/update' and message.params.update

    if update and update.sessionUpdate == kind then out[#out + 1] = update end
  end

  return out
end

describe('agent.acp.Server sessions:', function()
  local root
  local original = store.get_root
  local cwd = fs.cwd()

  before_each(function()
    root = fs.tmpname()
    os.remove(root)
    fs.make_dir(root)
    store.get_root = function()
      return root
    end
  end)

  after_each(function()
    fs.remove_dir(root)
    store.get_root = original
  end)

  it('passes the native request budget to each run', function()
    local acp = Acp({ request_limit = 12 })
    local TurnRunner = require('agent.acp.TurnRunner')
    eq(12, TurnRunner('test', { history = {} }, acp):build_run_options().usage_limits.request_limit)
    assert.has_error(function()
      Acp({ request_limit = -1 })
    end)
  end)

  it('uses the active mode for tools already built for a running turn', function()
    local server_fixture = start_server(nil, function()
      local Tool = require('agent.tools.Tool')
      local shell, protected = Tool({ name = 'shell' }), Tool({ name = 'protected' })
      shell.risk, shell.requires_approval, protected.always_ask = 'exec', true, true
      return { shell, protected }
    end)
    local acp, call = server_fixture.server, server_fixture.call
    local id = call('session/new', { cwd = cwd }).result.sessionId
    local session = acp.sessions[id]
    session.turn = acp:_create_turn(id)
    local shell, protected = session.turn.by_name.shell, session.turn.by_name.protected

    eq('approval', shell:get_required_resolution_kind())
    call('session/set_mode', { sessionId = id, modeId = 'auto' })
    eq(nil, shell:get_required_resolution_kind())
    eq('approval', protected:get_required_resolution_kind())
    call('session/set_mode', { sessionId = id, modeId = 'ask' })
    eq('approval', shell:get_required_resolution_kind())
  end)

  it('enforces a session ceiling so exec tools still ask in auto mode when exec is capped', function()
    local policy = require('acp.policy')
    local server_fixture = start_server(nil, function()
      local Tool = require('agent.tools.Tool')
      local write, shell = Tool({ name = 'buffer_edit' }), Tool({ name = 'shell' })
      write.risk, write.requires_approval = 'write', true
      shell.risk, shell.requires_approval = 'exec', true
      return { write, shell }
    end)
    local acp, call = server_fixture.server, server_fixture.call
    local id = call('session/new', { cwd = cwd, _meta = { ceiling = policy.PRESETS.accept_edits } }).result.sessionId
    local session = acp.sessions[id]
    session.turn = acp:_create_turn(id)

    call('session/set_mode', { sessionId = id, modeId = 'auto' })
    eq(nil, session.turn.by_name.buffer_edit:get_required_resolution_kind())
    eq('approval', session.turn.by_name.shell:get_required_resolution_kind())
  end)

  it('resolves an in-flight permission prompt when mode switches to auto or plan mid-turn', function()
    local Tool = require('agent.tools.Tool')
    local ran = 0
    local server_fixture = start_server(function()
      return FakeModel({
        turns = {
          { blocks = { { tool_call = { name = 'shell', id = 'call-1', args = {} } } } },
          { blocks = { { text = 'done' } } },
        },
        script = { requests = 0 },
        leader = true,
        env = env.freeze(),
      })
    end, function()
      local shell = Tool({
        name = 'shell',
        run = function()
          ran = ran + 1
          return 'ok'
        end,
      })
      shell.risk, shell.requires_approval = 'exec', true
      shell.build_permission_request = function()
        return { title = 'shell' }
      end
      return { shell }
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call

    local id = call('session/new', { cwd = cwd }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 99,
      method = 'session/prompt',
      params = {
        sessionId = id,
        prompt = { { type = 'text', text = 'run' } },
      },
    })
    vim.wait(1000, function()
      return acp:has_pending_permissions()
    end)

    call('session/set_mode', { sessionId = id, modeId = 'auto' })
    vim.wait(1000, function()
      for _, msg in ipairs(sent) do
        if msg.id == 99 then return true end
      end
      return false
    end)

    eq(1, ran)
    local mode_pos, cancel_pos
    for i, msg in ipairs(sent) do
      if msg.method == 'session/update' and msg.params.update.sessionUpdate == 'current_mode_update' then
        mode_pos = i
      elseif msg.method == '$/cancel_request' then
        cancel_pos = i
      end
    end
    assert.is_truthy(mode_pos and cancel_pos and mode_pos < cancel_pos)
  end)

  it('denies an in-flight tool prompt when switched to plan mode mid-turn', function()
    local Tool = require('agent.tools.Tool')
    local ran = 0
    local server_fixture = start_server(function()
      return FakeModel({
        turns = {
          { blocks = { { tool_call = { name = 'shell', id = 'call-1', args = {} } } } },
          { blocks = { { text = 'planned' } } },
        },
        script = { requests = 0 },
        leader = true,
        env = env.freeze(),
      })
    end, function()
      local shell = Tool({
        name = 'shell',
        run = function()
          ran = ran + 1
          return 'ok'
        end,
      })
      shell.risk, shell.requires_approval = 'exec', true
      shell.build_permission_request = function()
        return { title = 'shell' }
      end
      return { shell }
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call

    local id = call('session/new', { cwd = cwd }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 100,
      method = 'session/prompt',
      params = {
        sessionId = id,
        prompt = { { type = 'text', text = 'run' } },
      },
    })
    vim.wait(1000, function()
      return acp:has_pending_permissions()
    end)

    call('session/set_mode', { sessionId = id, modeId = 'plan' })
    vim.wait(1000, function()
      for _, msg in ipairs(sent) do
        if msg.id == 100 then return true end
      end
      return false
    end)

    eq(0, ran)
    local denied = false
    for _, msg in ipairs(sent) do
      if
        msg.method == 'session/update'
        and msg.params.update.sessionUpdate == 'tool_call_update'
        and msg.params.update.status == 'failed'
      then
        local content = msg.params.update.content and msg.params.update.content[1]
        local text = content and content.content and content.content.text or ''
        if text:find('not allowed in plan mode', 1, true) then denied = true end
      end
    end
    assert.is_true(denied)
  end)

  it('stops identical tool rounds only when the results stop changing', function()
    local Tool = require('agent.tools.Tool')
    local turns, count = {}, 0
    for i = 1, 6 do
      turns[i] = { blocks = { { tool_call = { name = 'probe', id = 'call-' .. i, args = {} } } } }
    end

    local server_fixture = start_server(function()
      return FakeModel({ turns = turns, script = { requests = 0 }, leader = true, env = env.freeze() })
    end, function()
      local tool = Tool({
        name = 'probe',
        run = function()
          count = count + 1
          return count == 1 and 'starting' or 'waiting'
        end,
      })
      tool.requires_approval = false
      return { tool }
    end)
    local acp, call = server_fixture.server, server_fixture.call
    local id = call('session/new', { cwd = cwd }).result.sessionId
    local reply = call('session/prompt', { sessionId = id, prompt = { { type = 'text', text = 'poll' } } })

    eq(200, acp.request_limit)
    eq(5, count)
    assert.is_truthy(reply.error.message:find('four identical tool rounds', 1, true))
  end)

  it('advertises loading, listing, closing and deleting sessions', function()
    local server_fixture = start_server()
    local sent = server_fixture.sent
    local capabilities = sent[1].result.agentCapabilities

    assert.is_true(capabilities.loadSession)
    local names = vim.tbl_keys(capabilities.sessionCapabilities)

    table.sort(names)
    eq({ 'close', 'delete', 'list', 'systemPrompt' }, names)
    assert.is_true(sent[1].result._meta.steering.supported)
  end)

  it('selects a model per session and falls back to a prompt when idle', function()
    local selected
    local server_fixture = start_server(function(name)
      selected = name
      return build_fake_model()
    end)
    local server, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    server.models = { 'first', 'second' }
    server.system_prompt = 'base'
    server.context_window = 4096
    local opened = call(
      'session/new',
      { cwd = cwd, systemPrompt = { mode = 'append', content = { { type = 'text', text = 'extra' } } } }
    ).result
    eq('first', opened.configOptions[1].currentValue)
    local id = opened.sessionId
    eq('base\n\nextra', server.sessions[id].system_prompt)
    local changed = call('session/set_config_option', { sessionId = id, configId = 'model', value = 'second' })
    eq('second', changed.result.configOptions[1].currentValue)
    eq('second', selected)
    eq('promptRequired', call('_session/steering', { sessionId = id }).result.outcome)
    eq(
      'end_turn',
      call('session/prompt', { sessionId = id, prompt = { { type = 'text', text = 'hello' } } }).result.stopReason
    )
    eq(4096, filter_updates(sent, 'usage_update')[1].size)
    eq('first', call('session/set_model', { sessionId = id, modelId = 'first' }).result.configOptions[1].currentValue)
  end)

  it('delivers steering after a final response and keeps the original history on disk', function()
    local model = build_fake_model()
    local release, latest
    function model:request(history, _, options)
      if not release then
        suspend.wait(function(done)
          release = done
        end)
      else
        latest = history
      end
      options.stream:start(require('agent.messages.TextBlock')({ content = 'answer' }))
      return options.stream.response
    end
    local server_fixture = start_server(function()
      return model
    end)
    local server, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    server.context_window = 128
    server.system_prompt = 'base'
    local id = call('session/new', { cwd = cwd }).result.sessionId
    server:receive({
      id = 'run',
      method = 'session/prompt',
      params = { sessionId = id, prompt = { { type = 'text', text = string.rep('old ', 150) } } },
    })
    assert.is_function(release)
    eq(
      'accepted',
      call('_session/steering', { sessionId = id, prompt = { { type = 'text', text = 'new' } } }).result.outcome
    )
    release()
    eq('end_turn', sent[#sent].result.stopReason)
    eq('base', latest[1].blocks[1].content)
    eq('compaction', latest[1].blocks[2].block_kind)
    eq('new', latest[2].blocks[1].content)
    local history = (store.read_history(id) or {}).history
    eq(4, #history)
    eq(string.rep('old ', 150), history[1].blocks[2].content)
  end)

  it('keeps the prompt and latest call with its return during long tool loops', function()
    local server = start_server().server
    server.context_window = 256
    local history = { { kind = 'request', blocks = { { block_kind = 'prompt', content = 'task' } } } }
    for i = 1, 20 do
      history[#history + 1] = {
        kind = 'response',
        blocks = { { block_kind = 'tool-call', tool_name = 'read', tool_call_id = tostring(i), raw_arguments = '{}' } },
      }
      history[#history + 1] = {
        kind = 'request',
        blocks = { { block_kind = 'tool-return', tool_call_id = tostring(i), content = string.rep('word ', 90) } },
      }
    end
    local compact = server:_build_compacted_history(history, 'system')
    eq(3, #compact)
    eq('task', compact[1].blocks[3].content)
    eq('20', compact[2].blocks[1].tool_call_id)
    eq('20', compact[3].blocks[1].tool_call_id)
  end)

  it('batches a burst while the model is still running and flushes the tail before the prompt reply', function()
    local release
    local pieces = {}
    for i = 1, 1000 do
      pieces[i] = tostring(i) .. ' '
    end
    local burst = table.concat(pieces)
    local model = build_fake_model()
    model.turns[1].blocks[1].text = burst .. 'tail'
    function model:request(_, _, options)
      local stream = options.stream
      stream:start(require('agent.messages.TextBlock')({ content = '' }))
      for _, piece in ipairs(pieces) do
        stream:apply_delta({ content_delta = piece })
      end
      suspend.wait(function(done)
        release = done
      end)
      stream:apply_delta({ content_delta = 'tail' })
      return stream.response
    end

    local server_fixture = start_server(function()
      return model
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 'burst',
      method = 'session/prompt',
      params = { sessionId = session, prompt = { { type = 'text', text = 'stream' } } },
    })

    assert.is_true(vim.wait(500, function()
      return #filter_updates(sent, 'agent_message_chunk') > 0
    end, 5))
    assert.is_function(release)
    local streamed = filter_updates(sent, 'agent_message_chunk')
    eq(1, #streamed)
    eq(burst, streamed[1].content.text)

    release()

    eq('burst', sent[#sent].id)
    eq('end_turn', sent[#sent].result.stopReason)
    streamed = filter_updates(sent, 'agent_message_chunk')
    eq(2, #streamed)
    eq('tail', streamed[2].content.text)
  end)

  it('reopens with the same ordered reasoning, tool updates and text the client received live', function()
    local Tool = require('agent.tools.Tool')
    local executed = {}
    local server_fixture = start_server(function()
      return FakeModel({
        name = 'fake',
        turns = {
          {
            stream = 'per_char',
            blocks = {
              { thinking = 'check both' },
              { tool_call = { name = 'probe', id = 'allow-call', args = { name = 'first' } } },
              { tool_call = { name = 'probe', id = 'deny-call', args = { name = 'second' } } },
            },
          },
          { stream = 'per_char', blocks = { { text = 'Finished.' } } },
        },
        script = { requests = 0 },
        leader = true,
        env = env.freeze(),
      })
    end, function()
      local tool = Tool({
        name = 'probe',
        run = function(args, _, context)
          assert.is_table(context)
          executed[#executed + 1] = args.name
          return { value = args.name }
        end,
      })
      tool.build_permission_request = function()
        return { title = 'Run probe' }
      end
      return { tool }
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 'parity',
      method = 'session/prompt',
      params = { sessionId = session, prompt = { { type = 'text', text = 'check' } } },
    })

    local last_permission
    for _, option in ipairs({ 'allow', 'reject' }) do
      local permission
      assert.is_true(vim.wait(500, function()
        for _, message in ipairs(sent) do
          if message.method == 'session/request_permission' and message.id ~= last_permission then
            permission = message
          end
        end
        return permission ~= nil
      end, 5))
      last_permission = permission.id
      acp:receive({
        jsonrpc = '2.0',
        id = permission.id,
        result = { outcome = { outcome = 'selected', optionId = option } },
      })
    end

    assert.is_true(vim.wait(500, function()
      return sent[#sent].id == 'parity'
    end, 5))
    eq('end_turn', sent[#sent].result.stopReason)
    eq({ 'first' }, executed)

    local restored = start_server()
    local hydrated, load = restored.sent, restored.call
    assert.is_table(load('session/load', { sessionId = session, cwd = cwd }).result)
    local function collect_updates(frames)
      local updates = {}
      for _, frame in ipairs(frames) do
        local update = frame.method == 'session/update' and frame.params.update
        if update then
          local last = updates[#updates]
          local kind = update.sessionUpdate
          local is_chunk = kind == 'agent_message_chunk' or kind == 'agent_thought_chunk'
          if is_chunk and last and last.sessionUpdate == kind then
            last.content.text = last.content.text .. update.content.text
          else
            updates[#updates + 1] = object.deep_copy(update)
          end
        end
      end
      return updates
    end

    local live = collect_updates(sent)
    local transcript = {
      { sessionUpdate = 'user_message_chunk', messageId = 'prompt-1-1', content = { type = 'text', text = 'check' } },
    }
    vim.list_extend(transcript, live)
    eq(collect_updates(hydrated), transcript)
    eq(
      {
        'agent_thought_chunk',
        'tool_call',
        'tool_call',
        'tool_call_update',
        'tool_call_update',
        'agent_message_chunk',
      },
      vim.tbl_map(function(update)
        return update.sessionUpdate
      end, live)
    )
    eq('completed', live[4].status)
    eq('failed', live[5].status)
    local history = assert((store.read_history(session) or {}).history)
    eq('denied', history[3].blocks[2].outcome)
  end)

  it('replays the same partial answer after cancellation', function()
    local release
    local model = build_fake_model()

    function model:request(_, _, options)
      local stream = options.stream
      stream:start(require('agent.messages.TextBlock')({ content = 'partial answer' }))
      suspend.wait(function(done)
        release = done
      end)
      return stream.response
    end

    local server_fixture = start_server(function()
      return model
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    local session = call('session/new', { cwd = cwd }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 'partial',
      method = 'session/prompt',
      params = { sessionId = session, prompt = { { type = 'text', text = 'start' } } },
    })
    assert.is_true(vim.wait(500, function()
      return release ~= nil
    end, 5))

    acp:receive({ jsonrpc = '2.0', method = 'session/cancel', params = { sessionId = session } })
    assert.is_true(vim.wait(500, function()
      return sent[#sent].id == 'partial'
    end, 5))
    eq('cancelled', sent[#sent].result.stopReason)

    local restored = start_server()
    local hydrated, load = restored.sent, restored.call
    assert.is_table(load('session/load', { sessionId = session, cwd = cwd }).result)
    local live = filter_updates(sent, 'agent_message_chunk')
    eq({ { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = 'partial answer' } } }, live)
    eq(live, filter_updates(hydrated, 'agent_message_chunk'))
    local history = assert((store.read_history(session) or {}).history)
    eq(2, #history)
    eq('interrupted', history[2].state)
  end)

  it('keeps pagination stable when a session is inserted after the first page', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    for index = 1, store.PAGE + 1 do
      assert.is_true(store.create_session('session-' .. index, { cwd = cwd, updated_at = index }))
    end
    local first = call('session/list', { cwd = cwd }).result
    eq(store.PAGE, #first.sessions)
    assert.is_string(first.nextCursor)

    assert.is_true(store.create_session('newest', { cwd = cwd, updated_at = 10000 }))
    local next_page = call('session/list', { cwd = cwd, cursor = first.nextCursor }).result
    eq(
      { 'session-1' },
      vim.tbl_map(function(entry)
        return entry.sessionId
      end, next_page.sessions)
    )
    eq(nil, next_page.nextCursor)
    eq('newest', call('session/list', { cwd = cwd }).result.sessions[1].sessionId)
  end)

  it('stores a session once it has a turn, titled by its first prompt', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    eq({}, store.find_sessions(cwd).entries)
    eq(
      'end_turn',
      call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hello agent' } } }).result.stopReason
    )

    local entries = store.find_sessions(cwd).entries

    eq(1, #entries)
    eq(session, entries[1].id)
    eq('hello agent', entries[1].title)
    eq(2, #(store.read_history(session) or {}).history)
  end)

  it('lists stored sessions for a directory', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hello agent' } } })

    local listed = call('session/list', { cwd = cwd }).result

    eq(1, #listed.sessions)
    eq(session, listed.sessions[1].sessionId)
    eq('hello agent', listed.sessions[1].title)
    assert.truthy(listed.sessions[1].updatedAt:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$'))
    eq({}, call('session/list', { cwd = '/elsewhere' }).result.sessions)
  end)

  it('loads a stored session in a fresh server, replaying it and continuing it', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hello agent' } } })

    local reopened = start_server()
    local sent, again = reopened.sent, reopened.call

    eq('mode', call('session/load', { sessionId = session, cwd = cwd, mcpServers = {} }).result.configOptions[1].id)
    eq('mode', again('session/load', { sessionId = session, cwd = cwd, mcpServers = {} }).result.configOptions[1].id)
    eq('hello agent', filter_updates(sent, 'user_message_chunk')[1].content.text)
    eq('hi there', filter_updates(sent, 'agent_message_chunk')[1].content.text)

    again('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'more' } } })
    eq(4, #(store.read_history(session) or {}).history)
  end)

  it('refuses to load an unknown session or one from another directory', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hi' } } })

    assert.truthy(call('session/load', { sessionId = 'tin-nope', cwd = cwd, mcpServers = {} }).error)

    local alternate = start_server()
    local other = alternate.call

    assert.truthy(other('session/load', { sessionId = session, cwd = '/tmp', mcpServers = {} }).error)
  end)

  it('deletes a stored session, and a session that was never stored', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId
    local unused = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hi' } } })
    eq({}, call('session/delete', { sessionId = session }).result)
    eq({}, call('session/delete', { sessionId = unused }).result)
    eq({}, store.find_sessions(cwd).entries)
    assert.truthy(call('session/delete', { sessionId = 'tin-nope' }).error)
  end)

  it('never reuses a session id', function()
    local server_fixture = start_server()
    local call = server_fixture.call
    local seen = {}

    for _ = 1, 20 do
      local id = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

      assert.is_nil(seen[id])
      seen[id] = true
    end
  end)

  it('restores a pending approval after shutdown and continues the original run', function()
    local Tool = require('agent.tools.Tool')
    local executed = {}
    local function build_tools()
      local tool = Tool({
        name = 'probe',
        run = function(arguments)
          executed[#executed + 1] = arguments.name
          return arguments.name
        end,
      })
      tool.build_permission_request = function()
        return { title = 'Run probe' }
      end

      return { tool }
    end

    local function build_model()
      return FakeModel({
        model_route = 'fake',
        turns = {
          { blocks = { { tool_call = { name = 'probe', id = 'first', args = { name = 'first' } } } } },
          { blocks = { { tool_call = { name = 'probe', id = 'second', args = { name = 'second' } } } } },
        },
        script = { requests = 0 },
        leader = true,
        env = env.freeze(),
      })
    end

    local function wait_for_permission(frames, call_id, after)
      local found
      assert.is_true(vim.wait(500, function()
        for _, frame in ipairs(frames) do
          if
            frame.method == 'session/request_permission'
            and frame.params.toolCall.toolCallId == call_id
            and frame.id ~= after
          then
            found = frame
            return true
          end
        end

        return false
      end, 5))

      return found
    end

    local function answer(acp, request, option)
      acp:receive({
        jsonrpc = '2.0',
        id = request.id,
        result = { outcome = { outcome = 'selected', optionId = option } },
      })
    end

    local server_fixture = start_server(build_model, build_tools)
    local first, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    assert.is_true(sent[1].result.agentCapabilities._meta[paused_turn.CAPABILITY])
    local session_id = call('session/new', { cwd = cwd }).result.sessionId
    first:receive({
      jsonrpc = '2.0',
      id = 'original',
      method = 'session/prompt',
      params = { sessionId = session_id, prompt = { { type = 'text', text = 'Run both checks' } } },
    })

    local first_permission = wait_for_permission(sent, 'first')
    assert.is_true(store.has_pause(session_id))
    eq({ name = 'first' }, first_permission.params.toolCall.rawInput)
    eq({}, executed)
    answer(first, first_permission, 'allow')
    wait_for_permission(sent, 'second')
    eq({ 'first' }, executed)

    local paused = assert(store.read_pause(session_id))
    eq(false, fs.exists(fs.joinpath(root, session_id, 'pause.json')))
    eq(2, paused.usage.requests)
    eq(2, paused.resume_state.run_step)
    eq(1, paused.usage.tool_calls)
    first:close()
    eq(paused.resume_state.pause_id, assert(store.read_pause(session_id)).resume_state.pause_id)

    local fallback_fixture = start_server(build_fake_model, build_tools)
    local fallback, fallback_frames, fallback_load =
      fallback_fixture.server, fallback_fixture.sent, fallback_fixture.call
    eq('mode', fallback_load('session/load', { sessionId = session_id, cwd = cwd }).result.configOptions[1].id)
    wait_for_permission(fallback_frames, 'second')
    fallback:close()
    assert.is_true(store.has_pause(session_id))

    local second_fixture = start_server(build_fake_model, build_tools)
    local second, replayed, load = second_fixture.server, second_fixture.sent, second_fixture.call
    local loaded = load('session/load', {
      sessionId = session_id,
      cwd = cwd,
      _meta = { [paused_turn.CLIENT_CONTINUES] = true },
    })
    assert.is_true(loaded.result._meta[paused_turn.HAS_PAUSED_TURN])
    assert.is_nil(second.sessions[session_id].turn)
    second:receive({
      jsonrpc = '2.0',
      id = 'continuation',
      method = paused_turn.METHOD,
      params = { sessionId = session_id },
    })
    local pending = wait_for_permission(replayed, 'second')
    eq({ name = 'second' }, pending.params.toolCall.rawInput)
    answer(second, pending, 'unknown-option')
    local retry = wait_for_permission(replayed, 'second', pending.id)
    assert.is_true(store.has_pause(session_id))
    eq({ 'first' }, executed)

    local competing_fixture = start_server(build_fake_model, build_tools)
    local competing, competing_frames, competing_load =
      competing_fixture.server, competing_fixture.sent, competing_fixture.call
    assert.is_table(competing_load('session/load', {
      sessionId = session_id,
      cwd = cwd,
      _meta = { [paused_turn.CLIENT_CONTINUES] = true },
    }).result)
    competing:receive({
      jsonrpc = '2.0',
      id = 'competing',
      method = paused_turn.METHOD,
      params = { sessionId = session_id },
    })
    local competing_permission = wait_for_permission(competing_frames, 'second')

    answer(second, retry, 'allow')
    answer(competing, competing_permission, 'allow')
    assert.is_true(vim.wait(500, function()
      return competing_frames[#competing_frames].id == 'competing'
    end, 5))
    assert.is_table(competing_frames[#competing_frames].error)
    assert.is_true(vim.wait(500, function()
      return second.sessions[session_id].turn == nil
    end, 5))
    eq({ 'first', 'second' }, executed)
    assert.is_false(store.has_pause(session_id))
    eq('continuation', replayed[#replayed].id)
    eq('end_turn', replayed[#replayed].result.stopReason)

    local history = assert((store.read_history(session_id) or {}).history)
    eq('hi there', history[#history].blocks[1].content)
    eq(session_id, history[#history].conversation_id)
    eq('hi there', filter_updates(replayed, 'agent_message_chunk')[1].content.text)
  end)

  it('releases in-memory session state on session/close without deleting stored history', function()
    local server_fixture = start_server()
    local server, send = server_fixture.server, server_fixture.call
    local session_id = send('session/new', { cwd = cwd }).result.sessionId

    assert.is_table(server.sessions[session_id])
    eq({}, send('session/close', { sessionId = session_id }).result)
    eq(nil, server.sessions[session_id])
  end)

  it('validates structured output with one repair retry and emits structured_output update', function()
    local seen_settings, seen_prompt
    local model = FakeModel({
      name = 'fake',
      turns = {
        { blocks = { { text = '{"count":"not-an-int"}' } } },
        { blocks = { { text = '{"count":3}' } } },
      },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })
    local original_request = model.request
    model.request = function(self, history, settings, options)
      seen_settings = settings
      seen_prompt = history[1].blocks[1].content
      return original_request(self, history, settings, options)
    end

    local server_fixture = start_server(function()
      return model
    end)
    local sent, call = server_fixture.sent, server_fixture.call
    local session_id = call('session/new', {
      cwd = cwd,
      _meta = {
        thinking = false,
        output_schema = {
          type = 'object',
          required = { 'count' },
          additionalProperties = false,
          properties = { count = { type = 'integer' } },
        },
      },
    }).result.sessionId

    local reply = call('session/prompt', { sessionId = session_id, prompt = { { type = 'text', text = 'count' } } })

    eq('end_turn', reply.result.stopReason)
    eq(false, seen_settings.enable_thinking)
    assert.is_truthy(seen_prompt:find('JSON Schema', 1, true))
    eq({ { sessionUpdate = 'structured_output', data = { count = 3 } } }, filter_updates(sent, 'structured_output'))
  end)

  it('fails cleanly without emitting structured_output when schema repair retries are exhausted', function()
    local model = FakeModel({
      name = 'fake',
      turns = {
        { blocks = { { text = 'not json' } } },
        { blocks = { { text = '{"count":"still wrong"}' } } },
      },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })
    local server_fixture = start_server(function()
      return model
    end)
    local sent, call = server_fixture.sent, server_fixture.call
    local session_id = call('session/new', {
      cwd = cwd,
      _meta = {
        output_schema = {
          type = 'object',
          required = { 'count' },
          properties = { count = { type = 'integer' } },
        },
      },
    }).result.sessionId

    local reply = call('session/prompt', { sessionId = session_id, prompt = { { type = 'text', text = 'count' } } })

    assert.is_table(reply.error)
    assert.matches('^ModelMisbehaved: .+', reply.error.message)
    eq({}, filter_updates(sent, 'structured_output'))
  end)

  it('rejects malformed session _meta options and forwards read_only tool filters', function()
    local received_opts
    local server_fixture = start_server(nil, function(_, _, tool_opts)
      received_opts = tool_opts
      return {}
    end)
    local call = server_fixture.call

    assert.is_table(call('session/new', { cwd = cwd, _meta = { read_only = 'yes' } }).error)
    assert.is_table(call('session/new', { cwd = cwd, _meta = { tools = 'buffer_read' } }).error)

    local session_id = call('session/new', {
      cwd = cwd,
      _meta = { read_only = true, tools = { 'buffer_read', 'search' } },
    }).result.sessionId

    eq(
      'end_turn',
      call('session/prompt', { sessionId = session_id, prompt = { { type = 'text', text = 'hi' } } }).result.stopReason
    )
    eq({
      read_only = true,
      ceiling = require('acp.policy').PRESETS.plan,
      tools = { 'buffer_read', 'search' },
    }, received_opts)
  end)

  it('exposes discovered local models in configOptions and allows switching between them', function()
    local chosen
    local server_fixture = start_server(function(name)
      chosen = name or 'qwen4-a'
      return {
        model = FakeModel({
          name = chosen,
          turns = { { blocks = { { text = 'ok' } } } },
          script = { requests = 0 },
          leader = true,
          env = env.freeze(),
        }),
        discovered = { 'qwen4-a', 'qwen4-b' },
      }
    end)
    local call = server_fixture.call

    local opened = call('session/new', { cwd = cwd }).result
    eq('qwen4-a', opened.configOptions[1].currentValue)
    eq(
      { { value = 'qwen4-a', name = 'qwen4-a' }, { value = 'qwen4-b', name = 'qwen4-b' } },
      opened.configOptions[1].options
    )

    local switched = call('session/set_model', { sessionId = opened.sessionId, modelId = 'qwen4-b' }).result
    eq('qwen4-b', switched.configOptions[1].currentValue)
    eq('qwen4-b', chosen)
  end)

  it('runs session/new model discovery asynchronously and cancels cleanly on server close', function()
    local function reply_for(sent, id)
      for _, message in ipairs(sent) do
        if message.id == id then return message end
      end
    end
    local resume_first, resume_second
    local calls = 0
    local server_fixture = start_server(function(name)
      calls = calls + 1
      local slot = calls
      suspend.wait(function(done)
        if slot == 1 then
          resume_first = done
        else
          resume_second = done
        end
      end)
      return {
        model = FakeModel({
          name = name or 'qwen4-async',
          turns = { { blocks = { { text = 'ok' } } } },
          script = { requests = 0 },
          leader = true,
          env = env.freeze(),
        }),
        discovered = { 'qwen4-async' },
      }
    end)
    local server, sent = server_fixture.server, server_fixture.sent

    server:receive({ jsonrpc = '2.0', id = 10, method = 'session/new', params = { cwd = cwd } })
    assert.is_function(resume_first)
    assert.is_nil(reply_for(sent, 10))

    resume_first()
    assert.is_true(vim.wait(1000, function()
      return reply_for(sent, 10) ~= nil
    end, 5))
    eq('qwen4-async', reply_for(sent, 10).result.configOptions[1].currentValue)

    server:receive({ jsonrpc = '2.0', id = 11, method = 'session/new', params = { cwd = cwd } })
    assert.is_function(resume_second)
    server:close()
    resume_second()
    vim.wait(20, function()
      return false
    end)
    assert.is_nil(reply_for(sent, 11))
  end)

  it('does not mutate caller history in _build_model and prevents concurrent session/load overwrites', function()
    local ModelRequest = require('agent.messages.ModelRequest')
    local PromptBlock = require('agent.messages.PromptBlock')
    local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

    local fake = FakeModel({
      name = 'fake',
      turns = { { blocks = { { text = 'ok' } } } },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })
    local acp = Acp({
      send = function() end,
      model = function()
        return fake
      end,
      context_window = 0,
    })
    assert.is_nil(acp.context_window)

    local wrapped = acp:_build_model({ model = fake, system_prompt = 'UPDATED PROMPT' })
    wrapped:begin()
    local original_request = ModelRequest({
      blocks = { SystemPromptBlock({ content = 'ORIGINAL PROMPT' }), PromptBlock({ content = 'hi' }) },
    })
    local history = { original_request }
    wrapped:request(history)
    eq(original_request, history[1])
    eq('ORIGINAL PROMPT', history[1].blocks[1].content)

    local server_fixture = start_server()
    local seed_server, seed_call = server_fixture.server, server_fixture.call
    local sid = seed_call('session/new', { cwd = cwd }).result.sessionId
    seed_call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'seed' } } })
    seed_server:close()

    local resumes = {}
    local concurrent_fixture = start_server(function()
      suspend.wait(function(done)
        resumes[#resumes + 1] = done
      end)
      return build_fake_model()
    end)
    local server, sent = concurrent_fixture.server, concurrent_fixture.sent
    server:receive({ jsonrpc = '2.0', id = 20, method = 'session/load', params = { sessionId = sid, cwd = cwd } })
    server:receive({ jsonrpc = '2.0', id = 21, method = 'session/load', params = { sessionId = sid, cwd = cwd } })
    eq(2, #resumes)

    resumes[1]()
    assert.is_true(vim.wait(1000, function()
      for _, msg in ipairs(sent) do
        if msg.id == 20 then return true end
      end
    end, 5))
    local first_session = server.sessions[sid]
    assert.is_table(first_session)

    resumes[2]()
    assert.is_true(vim.wait(1000, function()
      for _, msg in ipairs(sent) do
        if msg.id == 21 then return true end
      end
    end, 5))
    assert.is_true(server.sessions[sid] == first_session)
    server:close()
  end)

  it('preserves qualified multi-provider model routes across open and switch', function()
    local sent = {}
    local requested = {}
    local acp = Acp({
      send = function(message)
        sent[#sent + 1] = message
      end,
      default_provider = 'opencode-go',
      model_id = 'opencode-go/deepseek-v4.1-flash',
      model = function(name)
        requested[#requested + 1] = name
        local route = name and name:find('/', 1, true) and name or 'opencode-go/deepseek-v4.1-flash'
        local fake = FakeModel({
          name = route,
          turns = { { blocks = { { text = 'ok' } } } },
          script = { requests = 0 },
          leader = true,
          env = env.freeze(),
        })
        fake.model_route = route
        return {
          model = fake,
          discovered = { 'opencode-go/deepseek-v4.1-flash', 'llama-cpp/qwen-local' },
          qualified = true,
        }
      end,
    })
    acp:receive({ jsonrpc = '2.0', id = 0, method = 'initialize', params = { protocolVersion = 1 } })
    acp:receive({ jsonrpc = '2.0', id = 1, method = 'session/new', params = { cwd = cwd } })
    local opened = sent[#sent].result
    eq('opencode-go/deepseek-v4.1-flash', opened.configOptions[1].currentValue)
    eq({
      { value = 'opencode-go/deepseek-v4.1-flash', name = 'opencode-go/deepseek-v4.1-flash' },
      { value = 'llama-cpp/qwen-local', name = 'llama-cpp/qwen-local' },
    }, opened.configOptions[1].options)

    acp:receive({
      jsonrpc = '2.0',
      id = 2,
      method = 'session/set_model',
      params = { sessionId = opened.sessionId, modelId = 'llama-cpp/qwen-local' },
    })
    local switched = sent[#sent].result.configOptions[1]
    eq('llama-cpp/qwen-local', switched.currentValue)
    eq('llama-cpp/qwen-local', requested[#requested])

    acp:receive({
      jsonrpc = '2.0',
      id = 3,
      method = 'session/set_model',
      params = { sessionId = opened.sessionId, modelId = 'opencode-go/deepseek-v4.1-flash' },
    })
    eq('opencode-go/deepseek-v4.1-flash', sent[#sent].result.configOptions[1].currentValue)
    eq('opencode-go/deepseek-v4.1-flash', requested[#requested])
    acp:close()
  end)

  it('keeps cross-provider model switches qualified in configOptions', function()
    local seen_name
    local sent = {}
    local acp = Acp({
      send = function(message)
        sent[#sent + 1] = message
      end,
      model = function(name)
        seen_name = name
        local fake = FakeModel({
          name = name or 'qwen4-local',
          turns = { { blocks = { { text = 'ok' } } } },
          script = { requests = 0 },
          leader = true,
          env = env.freeze(),
        })
        if name == 'ollama/auto' then
          fake.model_route = 'ollama/llama3'
          fake.get_provider_name = function()
            return 'ollama'
          end
          return { model = fake, discovered = { 'llama3', 'org/mistral' } }
        end
        return { model = fake, discovered = name == nil and { 'qwen4-local' } or nil }
      end,
    })
    acp:receive({ jsonrpc = '2.0', id = 0, method = 'initialize', params = { protocolVersion = 1 } })
    acp:receive({ jsonrpc = '2.0', id = 1, method = 'session/new', params = { cwd = cwd } })
    local sid = sent[#sent].result.sessionId

    acp:receive({
      jsonrpc = '2.0',
      id = 2,
      method = 'session/set_model',
      params = { sessionId = sid, modelId = 'ollama/foo' },
    })
    eq('ollama/foo', seen_name)
    eq('ollama/foo', sent[#sent].result.configOptions[1].currentValue)

    acp:receive({
      jsonrpc = '2.0',
      id = 3,
      method = 'session/set_model',
      params = { sessionId = sid, modelId = 'ollama/auto' },
    })
    eq('ollama/llama3', sent[#sent].result.configOptions[1].currentValue)
    eq({
      { value = 'ollama/llama3', name = 'ollama/llama3' },
      { value = 'ollama/org/mistral', name = 'ollama/org/mistral' },
    }, sent[#sent].result.configOptions[1].options)
    acp:close()
  end)

  it('surfaces provider error bodies and keeps session history clean after HTTP 400 failures', function()
    local model = FakeModel({
      name = 'local-qwen',
      turns = {
        { blocks = { { text = 'first ok' } } },
        {
          raise = {
            kind = 'http',
            status = 400,
            body = '{"error":{"message":"invalid UTF-8 byte in JSON"}}',
          },
        },
        { blocks = { { text = 'recovered ok' } } },
      },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })

    local server_fixture = start_server(function()
      return model
    end)
    local acp, call = server_fixture.server, server_fixture.call
    local sid = call('session/new', { cwd = cwd }).result.sessionId

    eq(
      'end_turn',
      call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'first' } } }).result.stopReason
    )
    eq(2, #(store.read_history(sid) or {}).history)

    local failed = call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'bad turn' } } })
    assert.is_table(failed.error)
    assert.truthy(failed.error.message:find('status_code: 400', 1, true))
    assert.truthy(failed.error.message:find('invalid UTF-8 byte in JSON', 1, true))
    eq(2, #(store.read_history(sid) or {}).history)

    eq(
      'end_turn',
      call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'second' } } }).result.stopReason
    )
    eq(4, #(store.read_history(sid) or {}).history)
    acp:close()
  end)

  it('prefers the model context window over the static server default', function()
    local model = FakeModel({
      name = 'qwen4',
      turns = { { blocks = { { text = 'hi' } }, usage = { input_tokens = 10, output_tokens = 5 } } },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })
    model.get_context_window = function()
      return 131072
    end

    local sent = {}
    local acp = Acp({
      send = function(message)
        sent[#sent + 1] = message
      end,
      model = function()
        return model
      end,
      context_window = 65536,
    })
    acp:receive({ jsonrpc = '2.0', id = 0, method = 'initialize', params = { protocolVersion = 1 } })
    acp:receive({ jsonrpc = '2.0', id = 1, method = 'session/new', params = { cwd = cwd } })
    local sid = sent[#sent].result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 2,
      method = 'session/prompt',
      params = { sessionId = sid, prompt = { { type = 'text', text = 'hi' } } },
    })
    assert.is_true(vim.wait(2000, function()
      for _, message in ipairs(sent) do
        if message.id == 2 then return true end
      end
    end, 5))

    local usages = filter_updates(sent, 'usage_update')
    eq(131072, usages[#usages].size)
    acp:close()
  end)

  it('emits MODEL_UNAVAILABLE (-32001) instead of AUTH_REQUIRED when a model fails to load', function()
    local server_fixture = start_server(function()
      return nil, 'llama.cpp has no loaded models'
    end)
    local acp, call = server_fixture.server, server_fixture.call

    local reply = call('session/new', { cwd = cwd })
    eq(Acp.MODEL_UNAVAILABLE, reply.error.code)
    assert.is_truthy(reply.error.message:find('no loaded models', 1, true))
    acp:close()
  end)

  it('persists ceiling and mode in meta.json and restores them monotonically on session/load', function()
    local policy = require('acp.policy')
    local model = FakeModel({
      name = 'local-qwen',
      turns = { { blocks = { { text = 'saved' } } } },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })

    local server_fixture = start_server(function()
      return model
    end)
    local acp, call = server_fixture.server, server_fixture.call
    acp.model_id = 'local-qwen'
    local sid = call('session/new', { cwd = cwd, _meta = { read_only = true } }).result.sessionId
    eq(
      'end_turn',
      call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'inspect' } } }).result.stopReason
    )
    acp:close()

    local reloaded_fixture = start_server(function()
      return model
    end)
    local reloaded, call_reload = reloaded_fixture.server, reloaded_fixture.call
    local loaded = call_reload('session/load', { sessionId = sid, cwd = cwd })
    assert.is_table(loaded.result)
    eq('local-qwen', reloaded.sessions[sid].model_id)
    assert.is_true(policy.is_read_only(reloaded.sessions[sid].ceiling))
    eq('plan', reloaded.sessions[sid].mode)
    assert.is_table(call_reload('session/set_mode', { sessionId = sid, modeId = 'auto' }).error)
    reloaded:close()
  end)

  it('rejects session/load while a turn is running', function()
    local release
    local model = FakeModel({
      name = 'local-qwen',
      turns = { { blocks = { { text = 'done' } } } },
      script = { requests = 0 },
      leader = true,
      env = env.freeze(),
    })
    local original_request = model.request
    function model:request(...)
      require('agent.suspend').wait(function(done)
        release = done
      end)
      return original_request(self, ...)
    end

    local server_fixture = start_server(function()
      return model
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    local sid = call('session/new', { cwd = cwd }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 50,
      method = 'session/prompt',
      params = { sessionId = sid, prompt = { { type = 'text', text = 'slow' } } },
    })
    assert.is_true(vim.wait(1000, function()
      return release ~= nil
    end, 5))

    acp:receive({ jsonrpc = '2.0', id = 51, method = 'session/load', params = { sessionId = sid, cwd = cwd } })
    local load_reply
    assert.is_true(vim.wait(1000, function()
      for _, msg in ipairs(sent) do
        if msg.id == 51 then
          load_reply = msg
          return true
        end
      end
    end, 5))
    assert.is_table(load_reply.error)
    assert.is_truthy(load_reply.error.message:find('already running', 1, true))
    release()
    acp:close()
  end)

  it('interrupts and clears a pending approval pause on session/cancel so later prompts succeed', function()
    local Tool = require('agent.tools.Tool')
    local function build_tools()
      local tool = Tool({
        name = 'probe',
        run = function()
          return 'ok'
        end,
      })
      tool.build_permission_request = function()
        return { title = 'Run probe' }
      end
      return { tool }
    end

    local turns = {
      { blocks = { { tool_call = { name = 'probe', id = 'c1', args = {} } } } },
      { blocks = { { text = 'recovered cleanly' } } },
    }
    local server_fixture = start_server(function()
      return FakeModel({ turns = turns, script = { requests = 0 }, leader = true, env = env.freeze() })
    end, build_tools)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call

    local sid = call('session/new', { cwd = cwd }).result.sessionId
    acp:receive({
      jsonrpc = '2.0',
      id = 'p1',
      method = 'session/prompt',
      params = { sessionId = sid, prompt = { { type = 'text', text = 'run it' } } },
    })

    assert.is_true(vim.wait(500, function()
      for _, msg in ipairs(sent) do
        if msg.method == 'session/request_permission' then return true end
      end
      return false
    end, 5))
    assert.is_true(store.has_pause(sid))

    acp:receive({ jsonrpc = '2.0', method = 'session/cancel', params = { sessionId = sid } })
    local cancelled_reply
    assert.is_true(vim.wait(500, function()
      for _, msg in ipairs(sent) do
        if msg.id == 'p1' then
          cancelled_reply = msg
          return true
        end
      end
      return false
    end, 5))

    eq('cancelled', cancelled_reply.result.stopReason)
    assert.is_false(store.has_pause(sid))

    local next_reply = call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'next' } } })
    eq('end_turn', next_reply.result.stopReason)
    acp:close()
  end)

  it('recovers once with thinking disabled when a model hits OutputTruncated while reasoning', function()
    local seen_settings = {}
    local attempt = 0
    local model = build_fake_model()
    function model:request(_, settings, options)
      attempt = attempt + 1
      seen_settings[attempt] = settings and settings.enable_thinking
      if attempt == 1 then
        options.stream:start(require('agent.messages.ThinkingBlock')({ content = 'long reasoning' }))
        options.stream.response.finish_reason = 'length'
        return options.stream.response
      end
      options.stream:start(require('agent.messages.TextBlock')({ content = 'concise answer' }))
      options.stream.response.finish_reason = 'stop'
      return options.stream.response
    end

    local server_fixture = start_server(function()
      return model
    end)
    local acp, sent, call = server_fixture.server, server_fixture.sent, server_fixture.call
    local sid = call('session/new', { cwd = cwd }).result.sessionId
    local reply = call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'solve' } } })

    eq('end_turn', reply.result.stopReason)
    eq(2, attempt)
    eq(false, seen_settings[2])
    eq(0, #filter_updates(sent, 'user_message_chunk'))
    eq('concise answer', filter_updates(sent, 'agent_message_chunk')[1].content.text)
    acp:close()
  end)

  it('nudges and stops repeated tool thrashing on the same target with varied line ranges', function()
    local Tool = require('agent.tools.Tool')
    local seen_nudge = false
    local turns = {}
    for i = 1, 10 do
      turns[i] = {
        blocks = {
          {
            tool_call = {
              name = 'shell',
              id = 's-' .. i,
              args = { command = string.format('sed -n \'1,%dp\' foo.lua | head -%d', 30 - i, 20 - i) },
            },
          },
        },
      }
    end
    local model = FakeModel({ turns = turns, script = { requests = 0 }, leader = true, env = env.freeze() })
    local original_request = model.request
    function model:request(history, ...)
      local last = history[#history]
      for _, block in ipairs(last and last.blocks or {}) do
        if block.block_kind == 'retry-feedback' and tostring(block.content):find('same target', 1, true) then
          seen_nudge = true
        end
      end
      return original_request(self, history, ...)
    end

    local count = 0
    local server_fixture = start_server(function()
      return model
    end, function()
      local tool = Tool({
        name = 'shell',
        run = function()
          count = count + 1
          return 'slice ' .. count
        end,
      })
      tool.requires_approval = false
      return { tool }
    end)
    local acp, call = server_fixture.server, server_fixture.call
    local sid = call('session/new', { cwd = cwd }).result.sessionId
    local reply = call('session/prompt', { sessionId = sid, prompt = { { type = 'text', text = 'inspect' } } })

    eq(true, seen_nudge)
    eq(8, count)
    assert.is_truthy(reply.error.message:find('repeated shell calls on the same target', 1, true))
    acp:close()
  end)
end)
