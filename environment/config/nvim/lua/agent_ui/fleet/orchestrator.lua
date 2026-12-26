local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local str = lazy('core.utils.str')
local list = lazy('core.utils.list')
local core_async = lazy('core.async')
local agents = lazy('agent_ui.agents')
local mail = lazy('agent_ui.types.mail')
local hub = lazy('agent_ui.session.hub')
local object = lazy('core.utils.object')
local providers = lazy('agent.providers')
local store = lazy('agent_ui.session.store')
local Diff = lazy('agent_ui.session.history.diff')
local settings = lazy('agent_ui.settings.transcript')
local SessionHub = lazy('agent_ui.session.SessionHub')
local Summary = lazy('agent_ui.session.history.summary')
local FleetMember = lazy('agent_ui.transcript.model.FleetMember')
local text_renderer = lazy('agent_ui.transcript.model.text_renderer')

local orchestrator = {}

orchestrator.WAIT = { default_ms = 120000, max_ms = 600000, retry_ms = 500, hold_ms = 2000 }
orchestrator.TURN_BREAK = '\n\n---\n\n'

local show_opener
local read_up_to = setmetatable({}, { __mode = 'k' })

function orchestrator._fail(message)
  error(message, 0)
end

function orchestrator._get_caller(ctx)
  if not ctx.caller then return end
  local caller = hub.session(ctx.caller)
  if not caller then orchestrator._fail('Caller session is closed') end
  return caller
end

function orchestrator._get_scope(ctx)
  local caller = orchestrator._get_caller(ctx)

  return caller and caller.dir or hub.dir()
end

function orchestrator._get_model(session)
  local choice = session:choice('model')

  return choice and (choice.name or choice.value) or nil
end

function orchestrator._get_cost(session)
  local usage = session:usage()

  return usage and usage.cost or nil
end

function orchestrator._describe_session(session, ctx)
  return {
    session = session.key,
    agent = session.agent.name,
    model = orchestrator._get_model(session),
    title = session.title,
    state = session.state,
    parent = session.parent,
    depth = session.depth,
    cost = orchestrator._get_cost(session),
    you = session.key == ctx.caller or nil,
  }
end

function orchestrator._resolve_target(key, ctx)
  local session = hub.session(key)

  if not session then
    local starting = (hub.starting(key) or {}).state

    if starting == true then orchestrator._fail('session ' .. key .. ' is still starting; read it again shortly') end
    if starting then orchestrator._fail('session ' .. key .. ' failed to start: ' .. starting) end

    orchestrator._fail('no session ' .. key)
  end

  if session.dir ~= orchestrator._get_scope(ctx) then
    orchestrator._fail('session ' .. key .. ' belongs to another directory')
  end
  if key == ctx.caller then orchestrator._fail('a session cannot drive itself') end

  return session
end

function orchestrator._send_prompt(session, text)
  if session:running() then orchestrator._fail('a turn is already running in this session') end

  local sent, err = hub.send(session, text)

  if err then orchestrator._fail(err) end

  return sent
end

function orchestrator.on_show(opener)
  show_opener = opener
end

function orchestrator.get_sessions(_, ctx)
  return object.map(function(session)
    return orchestrator._describe_session(session, ctx)
  end, hub.sessions(orchestrator._get_scope(ctx)))
end

function orchestrator.check_endpoint(endpoint, a)
  local task = core_async.task(function()
    return providers.check_endpoint({ provider = endpoint.id, base_url = endpoint.base_url, env = a:get_environment() })
  end)
  local ok, result = task:pwait(5500)
  if not ok then
    if not task:completed() then task:close() end
    return { reachable = false }
  end
  return result
end

function orchestrator.get_agents(args)
  local default = agents.get(hub.config.agent)
  local child = agents.get(hub.config.subagent)
  local entries = {}
  for _, name in ipairs(agents.get_names()) do
    local a = agents.get(name)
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
      endpoint = endpoint and agents.format_endpoint(endpoint.base_url),
      capabilities = { read_only = native, tools = native, thinking = native, output_schema = native },
    }
    if args.probe and entry.is_local then
      local result = orchestrator.check_endpoint(endpoint, a)
      entry.reachable = result.reachable
      entry.models = result.models or entry.models
    end
    entries[#entries + 1] = entry
  end
  return entries
end

function orchestrator.validate_depth(ctx)
  local caller = orchestrator._get_caller(ctx)

  if caller and caller.depth + 1 > hub.config.max_depth then
    orchestrator._fail(string.format('sessions may only nest %d deep; do this work yourself', hub.config.max_depth))
  end
end

function orchestrator.start_worker(args, ctx, text, item)
  local show = args.show and show_opener and show_opener() or nil
  local task = hub.start({
    dir = orchestrator._get_scope(ctx),
    label = item,
    agent = args.agent,
    model = args.model,
    parent = ctx.caller,
    allow_exec = args.allow_exec,
    read_only = args.read_only,
    tools = args.tools,
    thinking = args.thinking,
    output_schema = args.output_schema,
    prompt = text,
    on_ready = show,
  })

  return task.key
end

function orchestrator.wait_for(keys, timeout, close)
  return {
    _retry_ms = 50,
    _retry_tool = 'session_wait',
    _retry_args = { sessions = keys, timeout_ms = timeout, close = close },
  }
end

function orchestrator.start_session(args, ctx)
  if args.wait and (not args.prompt or str.trim(args.prompt) == '') then
    orchestrator._fail('wait requires a prompt')
  end
  orchestrator.validate_depth(ctx)
  local key = orchestrator.start_worker(args, ctx, args.prompt)
  if args.wait then return orchestrator.wait_for({ key }, args.timeout_ms) end
  return { session = key, state = 'starting' }
end

function orchestrator.start_map(args, ctx)
  if #args.items < 1 or #args.items > 64 then orchestrator._fail('pass 1 to 64 items') end
  if str.trim(args.prompt) == '' then orchestrator._fail('pass a non-empty prompt') end
  orchestrator.validate_depth(ctx)
  local name = args.agent or hub.config.subagent
  local worker = agents.get(name)
  if not worker then orchestrator._fail('unknown agent: ' .. tostring(name)) end
  if worker.server ~= 'native' then orchestrator._fail('session_map requires a native agent') end
  local options =
    object.extend(args, { agent = worker.name, read_only = args.read_only ~= false, thinking = args.thinking == true })
  local keys, sessions = {}, {}
  for i, item in ipairs(args.items) do
    local text, count = args.prompt:gsub('{item}', function()
      return item
    end)
    if count == 0 then text = text .. '\n\nTarget: ' .. item end
    local key = orchestrator.start_worker(options, ctx, text, item)
    keys[i] = key
    sessions[i] = { session = key, item = item }
  end
  if args.wait == false then return { sessions = sessions } end
  return orchestrator.wait_for(keys, args.timeout_ms, args.close ~= false)
end

function orchestrator.send_prompt(args, ctx)
  local session = orchestrator._resolve_target(args.session, ctx)

  if session:running() then orchestrator._fail('session ' .. args.session .. ' is still running a turn') end

  local sent = orchestrator._send_prompt(session, args.text)

  return { session = session.key, state = sent and sent.how == 'queued' and 'queued' or 'running' }
end

function orchestrator.send_message(args, ctx)
  if not ctx.caller then orchestrator._fail('only an agent session can send mail') end

  local session = orchestrator._resolve_target(args.session, ctx)
  local sent, err = hub.send(session, mail.wrap(ctx.caller, args.text), nil, { steer = true })

  if err then orchestrator._fail(err) end

  return { session = session.key, sent = sent.how }
end

function orchestrator.read_session(args, ctx)
  local starting = (hub.starting(args.session) or {}).state

  if starting == true then return { session = args.session, state = 'starting' } end

  local session = orchestrator._resolve_target(args.session, ctx)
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

function orchestrator.get_summary(args, ctx)
  local session = orchestrator._resolve_target(args.session, ctx)

  return Summary.of(session, FleetMember.of(session), store.find_children(session.key))
end

function orchestrator.diff_session(args, ctx)
  local session = orchestrator._resolve_target(args.session, ctx)

  return Diff.of(session, args.path)
end

function orchestrator._collect_replies(session, caller)
  local seen = read_up_to[session] or {}
  local from = seen[caller or ''] or 0
  local out, last, data = {}, nil, nil

  if from > #session.history then from = 0 end

  for i = from + 1, #session.history do
    local event = session.history[i]

    if not event.parent then
      if event.kind == 'message' and event.text and str.trim(event.text) ~= '' then last = str.trim(event.text) end
      if (event.kind == 'prompt' or event.kind == 'user') and not event.steered then
        last, data = nil, nil
      end
      if event.kind == 'structured_output' then data = event.data end

      if event.kind == 'stop' and last then
        out[#out + 1] = last
        last = nil
      end
    end
  end

  return { text = #out > 1 and table.concat(out, orchestrator.TURN_BREAK) or out[1], data = data }
end

function orchestrator._mark_read(session, caller)
  local seen = read_up_to[session] or {}

  seen[caller or ''] = #session.history
  read_up_to[session] = seen
end

function orchestrator._check_settled(key, ctx, waiting, batch)
  local startup = hub.starting(key)
  local starting, item = startup and startup.state, startup and startup.item

  if starting == true then return nil end
  if (batch or item ~= nil) and type(starting) == 'string' then
    return { session = key, item = item, state = 'failed', error = starting }
  end

  local session = orchestrator._resolve_target(key, ctx)
  local member = FleetMember.of(session)

  if member.state == FleetMember.STATE.waiting then
    waiting[#waiting + 1] = { session = key, ask = member.ask }
    return nil
  end

  if member.state == FleetMember.STATE.working or member.state == FleetMember.STATE.queued then return nil end

  local formatted = orchestrator._collect_replies(session, ctx.caller)
  local reply, data = formatted.text, formatted.data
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

function orchestrator.close_settled(sessions)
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

function orchestrator.wait_sessions(args, ctx)
  local WAIT = orchestrator.WAIT
  local timeout = math.min(args.timeout_ms or WAIT.default_ms, WAIT.max_ms)
  local any = args.until_any == true
  local ready, pending, waiting = {}, {}, {}

  if #args.sessions == 0 then orchestrator._fail('pass at least one session key') end

  for _, key in ipairs(args.sessions) do
    local done = orchestrator._check_settled(key, ctx, waiting, #args.sessions > 1)

    if done then
      ready[#ready + 1] = done
    else
      pending[#pending + 1] = key
    end
  end

  local finished = #pending == 0 or (any and #ready > 0)
  local caller = orchestrator._get_caller(ctx)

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
      orchestrator._mark_read(done.session_object, ctx.caller)
      if args.close then closing[#closing + 1] = done.session_object end
      done.session_object = nil
    elseif args.close then
      hub.starting(done.session, true)
    end
  end
  if #closing > 0 then orchestrator.close_settled(closing) end

  return {
    sessions = ready,
    running = #pending > 0 and pending or nil,
    waiting_on_user = #waiting > 0 and waiting or nil,
    timed_out = not finished or nil,
  }
end

function orchestrator.cancel_session(args, ctx)
  orchestrator._resolve_target(args.session, ctx):cancel()

  return { session = args.session }
end

function orchestrator.close_session(args, ctx)
  orchestrator._resolve_target(args.session, ctx)
  hub.close(args.session)

  return { session = args.session, state = 'closed' }
end

return orchestrator
