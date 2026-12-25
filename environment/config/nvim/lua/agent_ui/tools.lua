local lazy = require('core.lazy')

local guides = lazy('ui.guides')
local Timer = lazy('core.Timer')
local schema = lazy('core.schema')
local str = lazy('core.utils.str')
local tools = lazy('nvim_mcp.tools')
local async = lazy('agent_ui.async')
local list = lazy('core.utils.list')
local agent = lazy('agent_ui.agent')
local core_async = lazy('core.async')
local mail = lazy('agent_ui.types.mail')
local hub = lazy('agent_ui.session.hub')
local object = lazy('core.utils.object')
local providers = lazy('agent.providers')
local Diff = lazy('agent_ui.session.diff')
local store = lazy('agent_ui.session.store')
local tool_util = lazy('nvim_mcp.tools.util')
local Summary = lazy('agent_ui.session.summary')
local settings = lazy('agent_ui.settings.transcript')
local SessionHub = lazy('agent_ui.session.SessionHub')
local FleetMember = lazy('agent_ui.transcript.model.FleetMember')
local text_renderer = lazy('agent_ui.transcript.model.text_renderer')

local session_tools = {}

session_tools.WAIT = { default_ms = 120000, max_ms = 600000, retry_ms = 500, hold_ms = 2000 }

session_tools.TURN_BREAK = '\n\n---\n\n'

local prompting = {}
local show_opener

local function fail(message)
  error(message, 0)
end

local function caller_of(ctx)
  if not ctx.caller then return end
  local caller = hub.session(ctx.caller)
  if not caller then fail('Caller session is closed') end
  return caller
end

local function scope(ctx)
  local caller = caller_of(ctx)

  return caller and caller.dir or hub.dir()
end

local function model_of(session)
  local choice = session:choice('model')

  return choice and (choice.name or choice.value) or nil
end

local function cost_of(session)
  local usage = session:usage()

  return usage and usage.cost or nil
end

local function describe(session, ctx)
  return {
    session = session.key,
    agent = session.agent.name,
    model = model_of(session),
    title = session.title,
    state = session.state,
    parent = session.parent,
    depth = session.depth,
    cost = cost_of(session),
    you = session.key == ctx.caller or nil,
  }
end

local function target(key, ctx)
  local session = hub.session(key)

  if not session then
    local starting = hub.starting(key)

    if starting == true then fail('session ' .. key .. ' is still starting; read it again shortly') end
    if starting then fail('session ' .. key .. ' failed to start: ' .. starting) end

    fail('no session ' .. key)
  end

  if session.dir ~= scope(ctx) then fail('session ' .. key .. ' belongs to another directory') end
  if key == ctx.caller then fail('a session cannot drive itself') end

  return session
end

local function prompt(session, text)
  if session:running() then fail('a turn is already running in this session') end

  local _, err = hub.send(session, text)

  if err then fail(err) end
end

local function session_list(_, ctx)
  return object.map(function(session)
    return describe(session, ctx)
  end, hub.sessions(scope(ctx)))
end

function session_tools.check_endpoint(endpoint, a)
  local task = core_async.task(function()
    return providers.check_endpoint({ provider = endpoint.id, base_url = endpoint.base_url, env = a:environment() })
  end)
  local ok, result = task:pwait(5500)
  if not ok then
    if not task:completed() then task:close() end
    return { reachable = false }
  end
  return result
end

function session_tools.get_agents(args)
  local default = agent.get(hub.config.agent)
  local child = agent.get(hub.config.subagent)
  local entries = {}
  for _, name in ipairs(agent.names()) do
    local a = agent.get(name)
    local meta = a.meta
    local endpoint = SessionHub.resolve_endpoint(a)
    local native = a.server == 'native'
    local entry = {
      name = name,
      description = a.description,
      server = a.server or 'acp',
      default = a == default,
      default_subagent = a == child,
      model = a.model,
      models = meta.models,
      context_window = meta.context_window,
      is_local = endpoint ~= nil and endpoint.local_server == true,
      endpoint = endpoint and agent.format_endpoint(endpoint.base_url),
      capabilities = { read_only = native, tools = native, thinking = native, output_schema = native },
    }
    if args.probe and entry.is_local then
      local result = session_tools.check_endpoint(endpoint, a)
      entry.reachable = result.reachable
      entry.models = result.models or entry.models
    end
    entries[#entries + 1] = entry
  end
  return entries
end

function session_tools.validate_depth(ctx)
  local caller = caller_of(ctx)

  if caller and caller.depth + 1 > hub.config.max_depth then
    fail(string.format('sessions may only nest %d deep; do this work yourself', hub.config.max_depth))
  end
end

function session_tools.start_worker(args, ctx, text, item)
  local task = hub.start({
    dir = scope(ctx),
    label = item,
    agent = args.agent,
    model = args.model,
    parent = ctx.caller,
    allow_exec = args.allow_exec,
    read_only = args.read_only,
    tools = args.tools,
    thinking = args.thinking,
    output_schema = args.output_schema,
  })

  local show = args.show and show_opener and show_opener() or nil

  if text then prompting[task.key] = true end

  async.detach(function()
    local session, err = async.await(task)
    if session and not err and text then pcall(prompt, session, text) end
    prompting[task.key] = nil
    if session and not err and show then show(session) end
  end)

  return task.key
end

function session_tools.wait_for(keys, timeout, close)
  return {
    _retry_ms = 50,
    _retry_tool = 'session_wait',
    _retry_args = { sessions = keys, timeout_ms = timeout, close = close },
  }
end

local function session_new(args, ctx)
  if args.wait and (not args.prompt or str.trim(args.prompt) == '') then fail('wait requires a prompt') end
  session_tools.validate_depth(ctx)
  local key = session_tools.start_worker(args, ctx, args.prompt)
  if args.wait then return session_tools.wait_for({ key }, args.timeout_ms) end
  return { session = key, state = 'starting' }
end

function session_tools.start_map(args, ctx)
  if #args.items < 1 or #args.items > 64 then fail('pass 1 to 64 items') end
  if str.trim(args.prompt) == '' then fail('pass a non-empty prompt') end
  session_tools.validate_depth(ctx)
  local name = args.agent or hub.config.subagent
  local worker = agent.get(name)
  if not worker then fail('unknown agent: ' .. tostring(name)) end
  if worker.server ~= 'native' then fail('session_map requires a native agent') end
  local options =
    object.extend(args, { agent = worker.name, read_only = args.read_only ~= false, thinking = args.thinking == true })
  local keys, sessions = {}, {}
  for i, item in ipairs(args.items) do
    local text, count = args.prompt:gsub('{item}', function()
      return item
    end)
    if count == 0 then text = text .. '\n\nTarget: ' .. item end
    local key = session_tools.start_worker(options, ctx, text, item)
    keys[i] = key
    sessions[i] = { session = key, item = item }
  end
  if args.wait == false then return { sessions = sessions } end
  return session_tools.wait_for(keys, args.timeout_ms, args.close ~= false)
end

local function session_prompt(args, ctx)
  local session = target(args.session, ctx)

  if session:running() then fail('session ' .. args.session .. ' is still running a turn') end

  prompt(session, args.text)

  return { session = session.key, state = 'running' }
end

local function session_message(args, ctx)
  if not ctx.caller then fail('only an agent session can send mail') end

  local session = target(args.session, ctx)
  local sent, err = hub.send(session, mail.wrap(ctx.caller, args.text), nil, { steer = true })

  if err then fail(err) end

  return { session = session.key, sent = sent.how }
end

local function session_read(args, ctx)
  local starting = hub.starting(args.session)

  if starting == true then return { session = args.session, state = 'starting' } end

  local session = target(args.session, ctx)
  local since = args.since or 0
  local events = list.slice(session.history, since + 1)
  local lines = text_renderer.render(
    events,
    session.title,
    { edits = session.edits, output_tail = settings:get('read_output_lines') }
  )

  local queued = not session:running() and session.prompts and session.prompts:size() > 0

  return {
    session = session.key,
    state = queued and FleetMember.STATE.queued or session.state,
    title = session.title,
    next = #session.history,
    transcript = table.concat(lines, '\n', 3),
  }
end

local function session_summary(args, ctx)
  local session = target(args.session, ctx)

  return Summary.of(session, FleetMember.of(session))
end

local function session_diff(args, ctx)
  local session = target(args.session, ctx)

  return Diff.of(session, args.path)
end

local read_up_to = setmetatable({}, { __mode = 'k' })

local function replies(session, caller)
  local seen = read_up_to[session] or {}
  local from = seen[caller or ''] or 0
  local out, last, data = {}, nil, nil

  if from > #session.history then from = 0 end

  for i = from + 1, #session.history do
    local event = session.history[i]

    if not event.parent then
      if event.kind == 'message' and event.text and str.trim(event.text) ~= '' then last = str.trim(event.text) end
      if event.kind == 'prompt' then
        last, data = nil, nil
      end
      if event.kind == 'structured_output' then data = event.data end

      if event.kind == 'stop' and last then
        out[#out + 1] = last
        last = nil
      end
    end
  end

  return #out > 1 and table.concat(out, session_tools.TURN_BREAK) or out[1], data
end

local function mark_read(session, caller)
  local seen = read_up_to[session] or {}

  seen[caller or ''] = #session.history
  read_up_to[session] = seen
end

local function settled(key, ctx, waiting, batch)
  local starting, item = hub.starting(key)

  if starting == true or prompting[key] then return nil end
  if (batch or item ~= nil) and type(starting) == 'string' then
    return { session = key, item = item, state = 'failed', error = starting }
  end

  local session = target(key, ctx)
  local member = FleetMember.of(session)

  if member.state == FleetMember.STATE.waiting then
    waiting[#waiting + 1] = { session = key, ask = member.ask }
    return nil
  end

  if member.state == FleetMember.STATE.working or member.state == FleetMember.STATE.queued then return nil end

  local reply, data = replies(session, ctx.caller)
  return {
    session_object = session,
    item = session.label,
    session = key,
    state = member.state,
    model = member.model,
    cost = member.cost,
    ask = member.ask,
    result = reply or member.reply,
    data = data,
    error = member.error,
  }
end

function session_tools.close_settled(sessions)
  table.sort(sessions, function(a, b)
    return a.depth > b.depth
  end)
  local children = {}
  for _, session in ipairs(hub.sessions()) do
    if session.parent then children[session.parent] = (children[session.parent] or 0) + 1 end
  end
  for _, session in ipairs(sessions) do
    if
      (children[session.key] or 0) == 0
      and hub.session(session.key)
      and session:idle()
      and #session:waiting() == 0
      and session.prompts:size() == 0
    then
      hub.close(session.key)
      if session.parent then children[session.parent] = children[session.parent] - 1 end
    end
  end
end

local function session_wait(args, ctx)
  local WAIT = session_tools.WAIT
  local timeout = math.min(args.timeout_ms or WAIT.default_ms, WAIT.max_ms)
  local any = args.until_any == true
  local ready, pending, waiting = {}, {}, {}

  if #args.sessions == 0 then fail('pass at least one session key') end

  for _, key in ipairs(args.sessions) do
    local done = settled(key, ctx, waiting, #args.sessions > 1)

    if done then
      ready[#ready + 1] = done
    else
      pending[#pending + 1] = key
    end
  end

  local finished = #pending == 0 or (any and #ready > 0)
  local caller = caller_of(ctx)

  if not finished and (ctx.waited or 0) < timeout then
    if caller then
      caller.awaiting_until = Timer.now() + WAIT.hold_ms
      hub.admit_waiting()
    end

    return { _retry_ms = WAIT.retry_ms }
  end

  if caller then caller.awaiting_until = nil end

  local closing = {}
  for _, done in ipairs(ready) do
    if done.session_object then
      mark_read(done.session_object, ctx.caller)
      if args.close then closing[#closing + 1] = done.session_object end
      done.session_object = nil
    elseif args.close then
      hub.starting(done.session, true)
    end
  end
  if #closing > 0 then session_tools.close_settled(closing) end

  return {
    sessions = ready,
    running = #pending > 0 and pending or nil,
    waiting_on_user = #waiting > 0 and waiting or nil,
    timed_out = not finished or nil,
  }
end

local function session_cancel(args, ctx)
  target(args.session, ctx):cancel()

  return { session = args.session }
end

local function session_close(args, ctx)
  target(args.session, ctx)
  hub.close(args.session)

  return { session = args.session, state = 'closed' }
end

local KEY = { name = 'session', type = schema.str({ description = 'Session key, such as h3.' }) }

local WORKER_PARAMS = {
  { name = 'read_only', type = schema.bool(), optional = true },
  { name = 'tools', type = schema.list(schema.str()), optional = true },
  { name = 'thinking', type = schema.bool(), optional = true },
  { name = 'output_schema', type = schema.dict(schema.any()), optional = true },
  { name = 'wait', type = schema.bool(), optional = true },
  { name = 'timeout_ms', type = schema.int(), optional = true },
  {
    name = 'agent',
    type = schema.str({
      description = 'Agent name. Child sessions default to the native agent. Set an agent explicitly when the task needs another worker.',
    }),
    optional = true,
  },
  {
    name = 'model',
    type = schema.str({
      description = 'Model to run it on, as the agent names it (such as haiku). Pick the cheapest model that can do the work.',
    }),
    optional = true,
  },
  {
    name = 'allow_exec',
    type = schema.bool({
      description = 'Let the child run lua, ex and ui_keys in the editor without asking the user. Grant it only when its task needs code run in the editor. A child cannot grant more than it was given.',
    }),
    optional = true,
  },
}

session_tools.TOOLS = {
  {
    name = 'agent_list',
    risk = 'read',
    summary = 'List configured agents, local endpoints, models and delegation capabilities. Set probe to check local availability and discover models.',
    params = { { name = 'probe', type = schema.bool(), optional = true } },
    fn = session_tools.get_agents,
  },
  {
    name = 'session_list',
    risk = 'read',
    summary = 'Agent sessions running in this directory: key, agent, title, state, parent and nesting depth. "you" marks your own session.',
    params = {},
    fn = session_list,
  },
  {
    name = 'session_new',
    risk = 'write',
    handoffs = { session_wait = true },
    summary = 'Start a child and return its key, or pass a prompt with wait=true to return session_wait results. Native workers support read_only, a narrower tools list, thinking and output_schema for validated data.',
    params = list.concat({
      { name = 'prompt', type = schema.str(), optional = true },
      { name = 'show', type = schema.bool(), optional = true },
    }, WORKER_PARAMS),
    fn = session_new,
  },
  {
    name = 'session_map',
    risk = 'write',
    handoffs = { session_wait = true },
    summary = 'Run one native worker per item (1 to 64). Each {item} in the prompt is replaced literally, or the target is appended. Defaults to read-only, thinking off, waiting and closing settled workers. Use wait=false for keys, or close=false to keep workers.',
    params = list.concat({
      { name = 'items', type = schema.list(schema.str()) },
      { name = 'prompt', type = schema.str() },
      {
        name = 'close',
        type = schema.bool({
          description = 'Close settled workers after collecting results when waiting. Defaults to true.',
        }),
        optional = true,
      },
    }, WORKER_PARAMS),
    fn = session_tools.start_map,
  },
  {
    name = 'session_prompt',
    risk = 'write',
    summary = 'Send a follow-up prompt to an idle session in this directory. Returns at once; follow it with session_read.',
    params = { KEY, { name = 'text', type = schema.str() } },
    fn = session_prompt,
  },
  {
    name = 'session_message',
    risk = 'write',
    summary = 'Message another session in this directory, busy or idle, to work as a swarm: split a task, hand off work, share what you found, ask or answer. A busy session gets it mid-turn, at its next step; an idle one starts a turn on it. It arrives as <mail from="your key">, and replies come back to you the same way.',
    params = { KEY, { name = 'text', type = schema.str() } },
    fn = session_message,
  },
  {
    name = 'session_read',
    risk = 'read',
    summary = 'A session\'s state and its transcript as text. Pass the returned "next" as since to read only what is new.',
    params = { KEY, { name = 'since', type = schema.int(), optional = true } },
    fn = session_read,
  },
  {
    name = 'session_summary',
    risk = 'read',
    summary = 'A compact read-only summary of a session: model, state, elapsed time, cost, turns, tools, changed files, waiting ask, queued prompts, parent and children, last reply and error. Use it before reading a whole transcript.',
    params = { KEY },
    fn = session_summary,
  },
  {
    name = 'session_diff',
    risk = 'read',
    summary = 'The net unified diff of the edits a session reported, one per changed file, with 3 context lines. Only reported edits are included, not changes made by shell commands or without a diff.',
    params = {
      KEY,
      {
        name = 'path',
        type = schema.str({ description = 'Only this file, absolute or relative to the session directory.' }),
        optional = true,
      },
    },
    fn = session_diff,
  },
  {
    name = 'session_wait',
    risk = 'write',
    summary = 'Wait for sessions and collect their state, item, result, structured data, error, model and cost. Pending keys appear under running, including those waiting for user input. Set close=true to close settled workers. timeout_ms defaults to 120000 and is capped at 600000.',
    params = {
      { name = 'sessions', type = schema.list(schema.str({ description = 'Session keys, such as h3.' })) },
      {
        name = 'close',
        type = schema.bool({
          description = 'Close settled sessions after reading results. Active sessions and parents with remaining children stay open.',
        }),
        optional = true,
      },
      { name = 'until_any', type = schema.bool(), optional = true },
      { name = 'timeout_ms', type = schema.int(), optional = true },
    },
    fn = session_wait,
  },
  {
    name = 'session_cancel',
    risk = 'write',
    summary = 'Stop the running turn of a session in this directory.',
    params = { KEY },
    fn = session_cancel,
  },
  {
    name = 'session_close',
    risk = 'write',
    summary = 'End a session in this directory. Its transcript stays open for the user.',
    params = { KEY },
    fn = session_close,
  },
}

function session_tools.on_show(opener)
  show_opener = opener
end

function session_tools.register(anchor)
  tools.register('session', session_tools.TOOLS)
  tool_util.set_anchor(anchor)
  if session_tools._unsubscribe then session_tools._unsubscribe() end

  session_tools._unsubscribe = store.on({ 'event', 'close' }, function(session, update)
    if update == nil or update.kind == 'prompt' then guides.clear(session.key) end
  end)
  tools.observe_edits('session', function(caller, diff)
    local session = caller and hub.session(caller)

    if session then session:record_edit(diff) end
  end)
  tools.attach_notes('steer', function(caller)
    local session = caller and hub.session(caller)

    return session and session:running() and session:steering():take() or nil
  end)
end

return session_tools
