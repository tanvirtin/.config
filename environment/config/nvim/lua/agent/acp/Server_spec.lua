local Acp = require('agent.acp.Server')
local env = require('agent.testing.env')
local fs = require('core.system.fs')
local store = require('agent.store')
local suspend = require('agent.suspend')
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

local function start_server(model)
  local sent = {}
  local acp = Acp({
    send = function(message)
      sent[#sent + 1] = message
    end,
    model = model or build_fake_model,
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

  return acp, sent, call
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

  it('advertises loading, listing and deleting sessions', function()
    local _, sent = start_server()
    local capabilities = sent[1].result.agentCapabilities

    assert.is_true(capabilities.loadSession)
    local names = vim.tbl_keys(capabilities.sessionCapabilities)

    table.sort(names)
    eq({ 'delete', 'list' }, names)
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
    local request = model.request

    function model:request(messages, settings, options)
      for _, piece in ipairs(pieces) do
        settings.on_delta(piece)
      end
      suspend.wait(function(done)
        release = done
      end)
      settings.on_delta('tail')
      return request(self, messages, settings, options)
    end

    local acp, sent, call = start_server(function()
      return model
    end)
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

  it('stores a session once it has a turn, titled by its first prompt', function()
    local _, _, call = start_server()
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    eq({}, store.find_conversations(cwd))
    eq(
      'end_turn',
      call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hello agent' } } }).result.stopReason
    )

    local entries = store.find_conversations(cwd)

    eq(1, #entries)
    eq(session, entries[1].id)
    eq('hello agent', entries[1].title)
    eq(2, #store.read_history(session))
  end)

  it('lists stored sessions for a directory', function()
    local _, _, call = start_server()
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
    local _, _, call = start_server()
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hello agent' } } })

    local _, sent, again = start_server()

    eq({}, call('session/load', { sessionId = session, cwd = cwd, mcpServers = {} }).result)
    eq({}, again('session/load', { sessionId = session, cwd = cwd, mcpServers = {} }).result)
    eq('hello agent', filter_updates(sent, 'user_message_chunk')[1].content.text)
    eq('hi there', filter_updates(sent, 'agent_message_chunk')[1].content.text)

    again('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'more' } } })
    eq(4, #store.read_history(session))
  end)

  it('refuses to load an unknown session or one from another directory', function()
    local _, _, call = start_server()
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hi' } } })

    assert.truthy(call('session/load', { sessionId = 'tin-nope', cwd = cwd, mcpServers = {} }).error)

    local _, _, other = start_server()

    assert.truthy(other('session/load', { sessionId = session, cwd = '/tmp', mcpServers = {} }).error)
  end)

  it('deletes a stored session, and a session that was never stored', function()
    local _, _, call = start_server()
    local session = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId
    local unused = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

    call('session/prompt', { sessionId = session, prompt = { { type = 'text', text = 'hi' } } })
    eq({}, call('session/delete', { sessionId = session }).result)
    eq({}, call('session/delete', { sessionId = unused }).result)
    eq({}, store.find_conversations(cwd))
    assert.truthy(call('session/delete', { sessionId = 'tin-nope' }).error)
  end)

  it('never reuses a session id', function()
    local _, _, call = start_server()
    local seen = {}

    for _ = 1, 20 do
      local id = call('session/new', { cwd = cwd, mcpServers = {} }).result.sessionId

      assert.is_nil(seen[id])
      seen[id] = true
    end
  end)

  it('asks permission before running an injected tool, then reports its result', function()
    local Tool = require('agent.tools.Tool')
    local ran = {}
    local sent = {}
    local tool = Tool({
      name = 'probe',
      run = function(args)
        ran[#ran + 1] = args
        return 'done'
      end,
    })

    tool.build_permission_request = function()
      return { title = 'Probe it', content = {} }
    end

    local acp = Acp({
      send = function(message)
        sent[#sent + 1] = message
      end,
      model = build_fake_model,
      tools = function()
        return { tool }
      end,
    })
    local guarded = acp:_build_tools('s1')[1]
    local result

    local task = require('core.async').task(function()
      result = guarded.run({ a = 1 }, { tool_call_id = 'c1' })
    end)

    vim.wait(200, function()
      return #sent >= 2
    end, 5)

    local request = vim.tbl_filter(function(message)
      return message.method == 'session/request_permission'
    end, sent)[1]

    eq('Probe it', request.params.toolCall.title)
    acp:receive({
      jsonrpc = '2.0',
      id = request.id,
      result = { outcome = { outcome = 'selected', optionId = 'allow' } },
    })
    vim.wait(500, function()
      return task:completed()
    end, 5)
    eq('done', result)
    eq({ { a = 1 } }, ran)
  end)
end)
