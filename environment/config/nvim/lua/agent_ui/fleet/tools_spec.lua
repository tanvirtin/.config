local agent = require('agent_ui.agents')
local providers = require('agent.providers')
local object = require('core.utils.object')
local suspend = require('agent.suspend')
local async = require('agent_ui.async')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local hub = require('agent_ui.session.hub')
local jsonrpc = require('acp.jsonrpc')
local permissions = require('agent_ui.permissions')
local tools = require('nvim_mcp.tools')
local acp_config = require('agent_ui.servers.acp.config')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local function run(name, args, caller, waited)
  return tools.run(name, args or {}, caller, waited)
end

local function settle(predicate)
  vim.wait(1000, predicate)
end

describe('agent_ui.tools:', function()
  local fakes

  before_each(function()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
    hub.config.agent = 'claude'
    fakes = {}
    hub.config.spawn = function()
      local fake = fake_agent.new({
        ['session/prompt'] = function(message)
          return {
            fake_agent.chunk(message.params.sessionId, 'did ' .. message.params.prompt[1].text),
            jsonrpc.result(message.id, { stopReason = 'end_turn' }),
          }
        end,
      })
      fakes[#fakes + 1] = fake
      return fake
    end
    require('agent_ui.fleet.tools').register()
    require('agent_ui.fleet.tools').on_show(require('agent_ui.transcript.view').opener)
    require('agent_ui.ui.actions').register_events()
    vim.cmd('silent! tabonly!')
  end)

  after_each(function()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
  end)

  it('only probes local native endpoints on demand and keeps credentials out of the result', function()
    local native = agent.get('native')
    local original, check = native.meta, providers.check_endpoint
    local calls = 0
    native.meta = { provider = 'llama-cpp', base_url = 'http://127.0.0.1:8866/v1?token=private', context_window = 4096 }
    providers.check_endpoint = function(opts)
      calls = calls + 1
      suspend.wait(function(done)
        vim.schedule(done)
      end)
      return { reachable = true, models = { opts.provider .. '/test' } }
    end
    local listed = run('agent_list', {})
    local before = calls
    local probed = run('agent_list', { probe = true })
    native.meta, providers.check_endpoint = original, check
    eq(0, before)
    assert.is_true(calls >= 1)
    assert.is_nil(vim.json.encode(listed):find('private', 1, true))
    local local_agent
    for _, entry in ipairs(probed) do
      if entry.name == 'native' then local_agent = entry end
    end
    eq(true, local_agent.reachable)
    eq(4096, local_agent.context_window)
    eq({ 'llama-cpp/test' }, local_agent.models)
  end)

  it('lists delegation capabilities without probing and requires a prompt to wait', function()
    local entries = run('agent_list', {})
    local by_name = {}
    for _, entry in ipairs(entries) do
      by_name[entry.name] = entry
    end
    eq(true, by_name.claude.default)
    eq(true, by_name.native.default_subagent)
    eq(false, by_name.native.is_local)
    eq('https://opencode.ai', by_name.native.endpoint)
    eq(true, by_name.native.capabilities.read_only)
    eq(nil, by_name.native.reachable)
    local ok, err = pcall(run, 'session_new', { wait = true })
    eq(false, ok)
    assert.matches('prompt', err)
    eq(0, #fakes)
  end)

  it('hands off one restricted worker to wait and returns unread structured results per caller', function()
    local me = hub.start({ dir = '/w' }):wait()
    local retry = run('session_new', {
      prompt = 'extract',
      wait = true,
      timeout_ms = 300,
      read_only = true,
      allow_exec = true,
      thinking = false,
      tools = { 'buffer_read', 'search' },
      output_schema = { type = 'object' },
    }, me.key)
    eq('session_wait', retry._retry_tool)
    eq(50, retry._retry_ms)
    eq(300, retry._retry_args.timeout_ms)
    local key = retry._retry_args.sessions[1]
    settle(function()
      return hub.session(key) and #hub.session(key).history > 0 and hub.session(key):idle()
    end)
    local child = hub.session(key)
    eq(true, child.read_only)
    eq(false, child.allow_exec)
    local opened = fakes[2]:find(function(message)
      return message.method == 'session/new'
    end)
    local meta = opened.params._meta
    eq(false, meta.thinking)
    eq(true, meta.read_only)
    eq({ type = 'object' }, meta.output_schema)
    eq(nil, child.agent.meta.output_schema)
    child:emit({ kind = 'structured_output', data = { answer = 1 } })
    child:emit({ kind = 'structured_output', data = false })
    eq(false, run(retry._retry_tool, retry._retry_args, me.key, 50).sessions[1].data)
    eq(nil, run('session_wait', retry._retry_args, me.key, 100).sessions[1].data)
    local grandchild =
      hub.start({ parent = key, tools = { 'search', 'lua' }, allow_exec = true, read_only = false }):wait()
    eq({ 'search' }, grandchild.allowed_tools)
    eq(true, grandchild.read_only)
    eq(false, grandchild.allow_exec)
    eq(false, run('session_wait', retry._retry_args, grandchild.key, 0).sessions[1].data)
    local read = run('session_read', { session = key }, me.key)
    assert.is_truthy(read)
    eq(3, #fakes)
  end)

  it('does not attach earlier structured data to a later unstructured turn', function()
    local me = hub.start({ dir = '/w' }):wait()
    local member = hub.start({ parent = me.key }):wait()
    member:emit({ kind = 'prompt', text = 'extract' })
    member:emit({ kind = 'structured_output', data = { old = true } })
    member:emit({ kind = 'stop', reason = 'end_turn' })
    member:emit({ kind = 'prompt', text = 'summarize' })
    member:emit({ kind = 'message', text = 'finished' })
    member:emit({ kind = 'stop', reason = 'end_turn' })
    local done = run('session_wait', { sessions = { member.key } }, me.key, 0).sessions[1]
    eq('finished', done.result)
    eq(nil, done.data)
  end)

  it('validates the entire map before starting children', function()
    local me = hub.start({ dir = '/w' }):wait()
    local too_many = {}
    for i = 1, 65 do
      too_many[i] = tostring(i)
    end
    for _, options in ipairs({
      { items = {} },
      { items = too_many },
      { items = { 'valid', false } },
      { prompt = '   ' },
      { agent = 'claude' },
      { agent = 'unknown' },
    }) do
      local ok = pcall(run, 'session_map', object.extend({ items = { 'a' }, prompt = 'go' }, options), me.key)
      eq(false, ok)
    end
    hub.config.max_depth = 0
    eq(false, pcall(run, 'session_map', { items = { 'a' }, prompt = 'go' }, me.key))
    async.drain()
    eq(1, #hub.sessions('/w'))
    eq(1, #fakes)
  end)

  it('serializes local mapped prompts, preserves literal targets and closes completed workers', function()
    local me = hub.start({ dir = '/w' }):wait()
    local native = agent.get('native')
    local original = native.meta
    native.meta = { provider = 'llama-cpp', base_url = 'http://localhost:7823/v1' }
    hub.config.local_max_running = 1
    local pending = {}
    hub.config.spawn = function()
      local fake = fake_agent.new({
        ['session/prompt'] = function(message, transport)
          pending[#pending + 1] = { message = message, transport = transport }
          return {}
        end,
      })
      fakes[#fakes + 1] = fake
      return fake
    end
    local retry = run('session_map', {
      items = { '100%/%1', 'b' },
      prompt = 'check {item} twice {item}',
      timeout_ms = 2500,
      output_schema = { type = 'object' },
    }, me.key)
    settle(function()
      return #pending > 0 and #fakes == 3 and hub.session(retry._retry_args.sessions[2])
    end)
    native.meta = original
    eq('session_wait', retry._retry_tool)
    eq(50, retry._retry_ms)
    local args = retry._retry_args
    eq(true, args.close)
    eq(2500, args.timeout_ms)
    eq(1, #pending)
    eq('check 100%/%1 twice 100%/%1', pending[1].message.params.prompt[1].text)
    local meta = fakes[2]:sent_method('session/new').params._meta
    eq(true, meta.read_only)
    eq(false, meta.thinking)
    eq({ type = 'object' }, meta.output_schema)
    eq(1, hub.session(args.sessions[2]).prompts:size())
    for i = 1, 2 do
      settle(function()
        return #pending == i
      end)
      local request = pending[i]
      request.transport:push(
        fake_agent.update(
          request.message.params.sessionId,
          { sessionUpdate = 'structured_output', data = { index = i } }
        ),
        jsonrpc.result(request.message.id, { stopReason = 'end_turn' })
      )
    end
    settle(function()
      return hub.session(args.sessions[2]):idle()
    end)
    local ready = run('session_wait', args, me.key, 50).sessions
    eq(2, #ready)
    eq('100%/%1', ready[1].item)
    eq('b', ready[2].item)
    for i = 1, 2 do
      eq({ index = i }, ready[i].data)
      eq(nil, hub.session(args.sessions[i]))
    end
    eq(1, #hub.sessions('/w'))
  end)

  it('returns keys without waiting and keeps workers on explicit close=false', function()
    local me = hub.start({ dir = '/w' }):wait()
    local mapped = run(
      'session_map',
      { items = { 'a' }, prompt = 'inspect', wait = false, read_only = false, thinking = true, tools = { 'search' } },
      me.key
    )
    local entry = mapped.sessions[1]
    eq('a', entry.item)
    settle(function()
      return hub.session(entry.session)
        and #hub.session(entry.session).history > 0
        and hub.session(entry.session):idle()
    end)
    local child = hub.session(entry.session)
    eq(false, child.read_only)
    eq({ 'search' }, child.allowed_tools)
    eq(true, child.meta.thinking)
    local waited = run('session_wait', { sessions = { entry.session } }, me.key, 0)
    eq('did inspect\n\nTarget: a', waited.sessions[1].result)
    local retry = run('session_map', { items = { 'b' }, prompt = 'inspect', close = false }, me.key)
    local key = retry._retry_args.sessions[1]
    eq(false, retry._retry_args.close)
    settle(function()
      return hub.session(key) and #hub.session(key).history > 0 and hub.session(key):idle()
    end)
    eq('b', run('session_wait', retry._retry_args, me.key, 50).sessions[1].item)
    assert.is_truthy(hub.session(key))
  end)

  it('rejects closed callers before launching a worker or map', function()
    local parent = hub.start({ agent = 'native', read_only = true, tools = { 'search' }, dir = '/w' }):wait()
    hub.close(parent.key)
    local ok, err = pcall(run, 'session_new', { agent = 'native' }, parent.key)
    eq(false, ok)
    assert.matches('closed', err)
    eq(false, pcall(run, 'session_map', { prompt = 'read', items = { 'a' } }, parent.key))
    eq(1, #fakes)
  end)

  it('returns a failed startup alongside successful results and still throws for a single failure', function()
    local me = hub.start({ dir = '/w' }):wait()
    local first = true
    hub.config.spawn = function()
      if first then
        first = false
        return fake_agent.new({
          ['session/new'] = function(message)
            return { jsonrpc.error(message.id, -32000, 'worker unavailable') }
          end,
        })
      end
      return fake_agent.new({})
    end
    local retry = run('session_map', { items = { 'bad', 'ok' }, prompt = 'inspect' }, me.key)
    local args = retry._retry_args
    local key = args.sessions[2]
    settle(function()
      return hub.session(key) and #hub.session(key).history > 0 and hub.session(key):idle()
    end)
    local ready = run('session_wait', args, me.key, 50).sessions
    eq('failed', ready[1].state)
    eq('bad', ready[1].item)
    eq(nil, (hub.starting(args.sessions[1]) or {}).state)
    assert.matches('worker unavailable', ready[1].error)
    eq('ok', ready[2].item)
    eq('ok', ready[2].result)
    eq(nil, hub.session(key))
    eq(false, pcall(run, 'session_wait', { sessions = { args.sessions[1] } }, me.key, 0))
  end)

  it('protects active descendants when closing settled sessions', function()
    local me = hub.start({ dir = '/w' }):wait()
    local parent = hub.start({ parent = me.key }):wait()
    local child = hub.start({ parent = parent.key }):wait()
    child:transition('running')
    local result =
      run('session_wait', { sessions = { parent.key, child.key }, close = true, timeout_ms = 0 }, me.key, 0)
    eq({ child.key }, result.running)
    assert.is_truthy(hub.session(parent.key))
    assert.is_truthy(hub.session(child.key))
    child:transition('idle')
    run('session_wait', { sessions = { parent.key, child.key }, close = true }, me.key, 0)
    eq(nil, hub.session(child.key))
    eq(nil, hub.session(parent.key))
  end)

  it('lists the sessions of the caller\'s directory and marks the caller', function()
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()

    hub.start({ dir = '/elsewhere' }):wait()

    local listed = run('session_list', {}, me.key)

    eq({ me.key, other.key }, { listed[1].session, listed[2].session })
    eq(true, listed[1].you)
    eq(nil, listed[2].you)
    eq('claude', listed[1].agent)
  end)

  it('clears a session\'s guides when the user prompts it, and keeps other sessions\' guides', function()
    local guides = require('ui.guides')
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()
    local path = vim.fn.tempname() .. '.lua'

    vim.fn.writefile({ 'a', 'b' }, path)
    run('show', { spots = { { at = path .. ':1-2', note = 'here' } } }, me.key)
    run('show', { spots = { { at = path .. ':2', note = 'there' } } }, other.key)

    me:prompt('next')
    settle(function()
      return me.state == 'idle'
    end)

    eq(0, #guides.list(me.key))
    eq(1, #guides.list(other.key))

    run('hide', {}, me.key)
    run('hide', {}, other.key)
    vim.fn.delete(path)
  end)

  it('starts a child in the background and returns its key at once', function()
    local me = hub.start({ dir = '/w' }):wait()
    local win = vim.api.nvim_get_current_win()
    local tabs = #vim.api.nvim_list_tabpages()

    local started = run('session_new', { prompt = 'look around' }, me.key)

    eq('starting', started.state)
    eq({ session = started.session, state = 'starting' }, run('session_read', { session = started.session }, me.key))

    settle(function()
      local child = hub.session(started.session)
      return child ~= nil and child.state == 'idle' and #child.history >= 3
    end)

    local child = hub.session(started.session)

    eq(me.key, child.parent)
    eq('native', child.agent.name)
    eq(1, child.depth)
    eq('/w', child.dir)
    settle(function()
      return vim.fn.bufnr('agent://' .. child.key) ~= -1
    end)
    assert.is_true(vim.fn.bufnr('agent://' .. child.key) ~= -1)
    eq(tabs, #vim.api.nvim_list_tabpages())
    eq(win, vim.api.nvim_get_current_win())

    local read = run('session_read', { session = child.key }, me.key)

    eq('idle', read.state)
    assert.is_truthy(read.transcript:find('> look around\n\ndid look around', 1, true))

    local again = run('session_read', { session = child.key, since = read.next }, me.key)

    eq('', again.transcript)
  end)

  it('can show a new child transcript without taking focus', function()
    local parent = hub.start({ dir = '/w' }):wait()
    local original = vim.api.nvim_get_current_win()
    local started = run('session_new', { show = true, prompt = 'stream this' }, parent.key)
    local transcript = require('agent_ui.transcript.view')
    local child, view

    settle(function()
      child = hub.session(started.session)
      view = child and transcript.view_of(child)

      return view and #vim.fn.win_findbuf(view.bufnr) > 0 and #child.history >= 3
    end)

    local windows = vim.fn.win_findbuf(assert(view).bufnr)

    eq(1, #windows)
    eq(original, vim.api.nvim_get_current_win())
    vim.api.nvim_win_close(windows[1], true)
  end)

  it('refuses to nest deeper than max_depth', function()
    hub.config.max_depth = 1

    local root = hub.start({ dir = '/w' }):wait()
    local child = hub.start({ parent = root.key }):wait()

    local ok, err = pcall(run, 'session_new', {}, child.key)

    eq(false, ok)
    assert.is_truthy(err:find('nest 1 deep', 1, true))
  end)

  it('reports a child that failed to start', function()
    local me = hub.start({ dir = '/w' }):wait()
    local started = run('session_new', { agent = 'nope' }, me.key)

    settle(function()
      return (hub.starting(started.session) or {}).state ~= true
    end)

    local ok, err = pcall(run, 'session_read', { session = started.session }, me.key)

    eq(false, ok)
    eq('session ' .. started.session .. ' failed to start: unknown agent: nope', err)
  end)

  it('prompts another idle session, but not itself or another directory\'s', function()
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()
    local far = hub.start({ dir = '/elsewhere' }):wait()

    eq({ session = other.key, state = 'running' }, run('session_prompt', { session = other.key, text = 'go' }, me.key))
    settle(function()
      return not other:running()
    end)
    assert.is_truthy(run('session_read', { session = other.key }, me.key).transcript:find('did go', 1, true))

    local ok, err = pcall(run, 'session_prompt', { session = me.key, text = 'x' }, me.key)
    eq(false, ok)
    eq('a session cannot drive itself', err)

    ok, err = pcall(run, 'session_prompt', { session = far.key, text = 'x' }, me.key)
    eq(false, ok)
    assert.is_truthy(err:find('another directory', 1, true))

    ok, err = pcall(run, 'session_read', { session = 'h999' }, me.key)
    eq(false, ok)
    eq('no session h999', err)
  end)

  it('mails an idle session, which starts a turn on it, and a busy one, which gets it at its next step', function()
    local mail = require('agent_ui.types.mail')
    local me = hub.start({ dir = '/w' }):wait()
    local idle = hub.start({ dir = '/w' }):wait()
    local busy = hub.start({ dir = '/w' }):wait()

    eq(
      { session = idle.key, sent = 'started' },
      run('session_message', { session = idle.key, text = 'take the picker' }, me.key)
    )
    settle(function()
      return not idle:running()
    end)
    eq({ from = me.key, body = 'take the picker' }, mail.parse(idle.history[1].text))

    busy:transition('running')

    eq(
      { session = busy.key, sent = 'steered' },
      run('session_message', { session = busy.key, text = 'I have it' }, me.key)
    )

    local notes = busy:steering():take()

    eq(1, #notes)
    assert.is_truthy(notes[1]:find(mail.wrap(me.key, 'I have it'), 1, true))

    local ok, err = pcall(run, 'session_message', { session = idle.key, text = 'x' }, nil)

    eq(false, ok)
    eq('only an agent session can send mail', err)
    eq('write', permissions.tier('mcp__nvim__session_message'))
  end)

  it('closes a session', function()
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()

    eq('closed', run('session_close', { session = other.key }, me.key).state)
    eq(nil, hub.session(other.key))
  end)

  it('puts session orchestration in the write tier and inspection in the read tier', function()
    eq('write', permissions.tier('mcp__nvim__session_new'))
    eq('write', permissions.tier('mcp__nvim__session_map'))
    eq('write', permissions.tier('mcp__nvim__session_wait'))
    eq('write', permissions.tier('mcp__nvim__session_prompt'))
    eq('read', permissions.tier('mcp__nvim__session_read'))
    eq('read', permissions.tier('mcp__nvim__session_summary'))
    eq('read', permissions.tier('mcp__nvim__session_diff'))
    eq('write', permissions.tier('mcp__nvim__session_close'))
  end)

  it('asks to be called again while a listed session is still running', function()
    local me = hub.start({ dir = '/w' }):wait()
    local busy = hub.start({ dir = '/w' }):wait()

    busy:transition('running')

    eq({ _retry_ms = 500 }, run('session_wait', { sessions = { busy.key } }, me.key, 0))
  end)

  it('keeps waiting on a session whose prompt is queued for a free turn, and reads it as queued', function()
    local me = hub.start({ dir = '/w' }):wait()
    local busy = hub.start({ dir = '/w' }):wait()
    local queued = hub.start({ dir = '/w' }):wait()

    hub.config.max_running = 1
    busy:transition('running')
    hub.send(queued, 'go')

    eq({ _retry_ms = 500 }, run('session_wait', { sessions = { queued.key } }, me.key, 0))
    eq('queued', run('session_read', { session = queued.key }, me.key).state)
  end)

  it('lets a queued member start while its lead only waits on it, and frees the slot once the wait ends', function()
    local me = hub.start({ dir = '/w' }):wait()
    local member = hub.start({ dir = '/w', parent = me.key }):wait()

    hub.config.max_running = 1
    me:transition('running')
    hub.send(member, 'go')

    eq({ _retry_ms = 500 }, run('session_wait', { sessions = { member.key } }, me.key, 0))
    settle(function()
      return #member.history > 0 and not member:running()
    end)

    local waited = run('session_wait', { sessions = { member.key } }, me.key, 500)

    eq('did go', waited.sessions[1].result)
    eq(nil, me.awaiting_until)
  end)

  it('reports the full reply and the error of a failed turn', function()
    local me = hub.start({ dir = '/w' }):wait()
    local long = hub.start({ dir = '/w' }):wait()
    local broken = hub.start({ dir = '/w' }):wait()
    local reply = string.rep('word ', 40)

    long:emit({ kind = 'prompt', text = 'go' })
    long:emit({ kind = 'message', text = reply })
    long:emit({ kind = 'stop', reason = 'end_turn' })
    broken:emit({ kind = 'prompt', text = 'go' })
    broken:emit({ kind = 'error', message = 'usage limit reached' })
    broken:emit({ kind = 'stop', reason = 'error' })

    local waited = run('session_wait', { sessions = { long.key, broken.key } }, me.key, 0)

    eq(vim.trim(reply), waited.sessions[1].result)
    eq('failed', waited.sessions[2].state)
    eq('usage limit reached', waited.sessions[2].error)
  end)

  it('reports every turn a member finished since the lead last heard from it', function()
    local me = hub.start({ dir = '/w' }):wait()
    local member = hub.start({ dir = '/w' }):wait()

    member:emit({ kind = 'prompt', text = 'review' })
    member:emit({ kind = 'message', text = 'the review' })
    member:emit({ kind = 'stop', reason = 'end_turn' })
    member:emit({ kind = 'prompt', text = 'late steer' })
    member:emit({ kind = 'message', text = 'the steer answer' })
    member:emit({ kind = 'stop', reason = 'end_turn' })

    eq(
      'the review' .. require('agent_ui.fleet.tools').TURN_BREAK .. 'the steer answer',
      run('session_wait', { sessions = { member.key } }, me.key, 0).sessions[1].result
    )
    eq('the steer answer', run('session_wait', { sessions = { member.key } }, me.key, 0).sessions[1].result)

    member:emit({ kind = 'prompt', text = 'again' })
    member:emit({ kind = 'message', text = 'third' })
    member:emit({ kind = 'stop', reason = 'end_turn' })

    eq('third', run('session_wait', { sessions = { member.key } }, me.key, 0).sessions[1].result)
  end)

  it('returns once every listed session has settled, with each state and result', function()
    local me = hub.start({ dir = '/w' }):wait()
    local idle = hub.start({ dir = '/w' }):wait()
    local done = hub.start({ dir = '/w' }):wait()

    hub.prompt(done, 'go'):wait()

    local waited = run('session_wait', { sessions = { idle.key, done.key } }, me.key, 0)

    eq({
      { session = idle.key, state = 'idle' },
      { session = done.key, state = 'done', result = 'did go' },
    }, waited.sessions)
    eq(nil, waited.running)
    eq(nil, waited.timed_out)
  end)

  it('reports the model and cost of a settled session', function()
    local me = hub.start({ dir = '/w' }):wait()
    local done = hub.start({ dir = '/w' }):wait()

    done:configure(acp_config.options({
      {
        id = 'model',
        category = 'model',
        type = 'select',
        currentValue = 'haiku',
        options = { { value = 'haiku', name = 'Haiku' } },
      },
    }))
    done:emit({ kind = 'usage', used = 1, size = 100, cost = 0.25 })
    hub.prompt(done, 'go'):wait()

    local waited = run('session_wait', { sessions = { done.key } }, me.key, 0)

    eq('Haiku', waited.sessions[1].model)
    eq(0.25, waited.sessions[1].cost)
  end)

  it('returns as soon as one listed session settles when until_any is set, listing the rest as running', function()
    local me = hub.start({ dir = '/w' }):wait()
    local busy = hub.start({ dir = '/w' }):wait()
    local idle = hub.start({ dir = '/w' }):wait()

    busy:transition('running')

    local waited = run('session_wait', { sessions = { busy.key, idle.key }, until_any = true }, me.key, 0)

    eq({ { session = idle.key, state = 'idle' } }, waited.sessions)
    eq({ busy.key }, waited.running)
    eq(nil, waited.timed_out)
  end)

  it('gives up at the timeout and lists the sessions still running', function()
    local me = hub.start({ dir = '/w' }):wait()
    local busy = hub.start({ dir = '/w' }):wait()

    busy:transition('running')

    local waited = run('session_wait', { sessions = { busy.key }, timeout_ms = 1000 }, me.key, 1000)

    eq(true, waited.timed_out)
    eq({ busy.key }, waited.running)
    eq({}, waited.sessions)
  end)

  it('keeps waiting on a session that is waiting on the user, and reports its ask at the timeout', function()
    local asked = {}

    hub.config.auto_allow = false
    hub.config.ask = function(request)
      asked[#asked + 1] = request
      return async.Future.new()
    end
    hub.config.spawn = function()
      local fake = fake_agent.new({
        ['session/prompt'] = function()
          return { fake_agent.permission('s1', 'Edit') }
        end,
      })
      fakes[#fakes + 1] = fake
      return fake
    end

    local asker = hub.start({ dir = '/w' }):wait()
    local me = hub.start({ dir = '/w' }):wait()

    asker:prompt('edit')
    vim.wait(1000, function()
      return #asker:waiting() == 1
    end)

    eq({ _retry_ms = 500 }, run('session_wait', { sessions = { asker.key } }, me.key, 0))

    local waited = run('session_wait', { sessions = { asker.key }, close = true, timeout_ms = 1000 }, me.key, 1000)

    eq(true, waited.timed_out)
    assert.is_truthy(hub.session(asker.key))
    eq({ { session = asker.key, ask = 'Edit' } }, waited.waiting_on_user)
    eq({}, waited.sessions)
  end)

  it('refuses to wait on no sessions', function()
    local me = hub.start({ dir = '/w' }):wait()

    local ok, err = pcall(run, 'session_wait', { sessions = {} }, me.key, 0)

    eq(false, ok)
    eq('pass at least one session key', err)
  end)

  it('starts a child on the model it was asked for', function()
    local me = hub.start({ dir = '/w' }):wait()
    local started = run('session_new', { model = 'haiku' }, me.key)

    settle(function()
      return hub.session(started.session) ~= nil
    end)

    local set = fakes[1]:find(function(message)
      return message.method == 'session/set_config_option' and message.params.value == 'haiku'
    end)

    eq({ sessionId = hub.session(started.session).id, configId = 'model', value = 'haiku' }, set.params)
  end)

  it('lists each session with its model and cost', function()
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()

    other:configure(acp_config.options({
      {
        id = 'model',
        category = 'model',
        type = 'select',
        currentValue = 'haiku',
        options = { { value = 'haiku', name = 'Haiku' } },
      },
    }))
    other:emit({ kind = 'usage', used = 1, size = 100, cost = 0.5 })

    local listed = run('session_list', {}, me.key)

    eq('Haiku', listed[2].model)
    eq(0.5, listed[2].cost)
    eq(nil, listed[1].model)
    eq(nil, listed[1].cost)
  end)

  it('summarises and diffs the edits a session reported, refusing itself and another directory', function()
    local me = hub.start({ dir = '/w' }):wait()
    local other = hub.start({ dir = '/w' }):wait()
    local far = hub.start({ dir = '/elsewhere' }):wait()
    local path = '/w/a.lua'
    local files = { [path] = { 'a2' } }

    other.edits.file_lines = function(name)
      return files[name]
    end

    other:emit({ kind = 'prompt', text = 'go' })
    other:emit({
      kind = 'tool_call',
      id = 't1',
      name = 'Edit',
      category = 'edit',
      status = 'completed',
      diffs = { { path = path, old = 'a1', new = 'a2' } },
    })
    other:emit({ kind = 'tool_update', id = 't1', status = 'completed', diffs = {} })
    other:emit({ kind = 'tool_call', id = 't2', name = 'Bash', category = 'execute', status = 'completed', diffs = {} })
    other:emit({ kind = 'tool_update', id = 't2', status = 'completed', diffs = {} })
    other:emit({ kind = 'message', text = 'done' })
    other:emit({ kind = 'stop', reason = 'end_turn' })

    local summary = run('session_summary', { session = other.key }, me.key)

    assert.is_truthy(summary:find('turns: 1 · tools: 2 (edit 1, execute 1) · failed: 0 · stop: end_turn', 1, true))
    assert.is_truthy(summary:find('changed: a.lua (+1 -1)', 1, true))
    assert.is_truthy(summary:find('last reply: done', 1, true))

    local diff = run('session_diff', { session = other.key }, me.key)

    assert.is_truthy(diff:find('reported edits only', 1, true))
    assert.is_truthy(diff:find('--- a/a.lua', 1, true))
    assert.is_truthy(diff:find('-a1', 1, true))
    assert.is_truthy(diff:find('+a2', 1, true))
    eq('no reported edits', run('session_diff', { session = other.key, path = 'b.lua' }, me.key))

    local ok, err = pcall(run, 'session_summary', { session = me.key }, me.key)

    eq(false, ok)
    eq('a session cannot drive itself', err)

    ok, err = pcall(run, 'session_diff', { session = me.key }, me.key)

    eq(false, ok)
    eq('a session cannot drive itself', err)

    ok, err = pcall(run, 'session_summary', { session = far.key }, me.key)

    eq(false, ok)
    assert.is_truthy(err:find('another directory', 1, true))

    ok, err = pcall(run, 'session_diff', { session = far.key }, me.key)

    eq(false, ok)
    assert.is_truthy(err:find('another directory', 1, true))
  end)
end)
