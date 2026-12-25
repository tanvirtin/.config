local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')
local console = lazy('core.console')
local async = lazy('agent_ui.async')
local servers = lazy('agent_ui.servers')
local object = lazy('core.utils.object')
local events = lazy('agent_ui.types.events')
local Session = lazy('agent_ui.session.Session')
local session_types = lazy('agent_ui.types.session')

local Workspace = Object:extend()

Workspace.RESTART_MS = 500

Workspace.RESTART_WINDOW_MS = 120000

Workspace.RESTART_LIMIT = 3

function Workspace:constructor(dir, opts)
  return {
    dir = dir,
    sessions = {},
    _connections = {},
    _slots = {},
    _restarts = {},
    _generations = {},
    _opts = opts or {},
  }
end

function Workspace.slot(agent, key)
  if agent.per_session and key then return agent.name .. ':' .. key end

  return agent.name
end

function Workspace:_restart_times(session)
  local now = Timer.now()
  local times = self._restarts[session.key] or {}
  local recent = {}

  for _, at in ipairs(times) do
    if now - at < Workspace.RESTART_WINDOW_MS then recent[#recent + 1] = at end
  end

  self._restarts[session.key] = recent

  return recent
end

function Workspace:_wait(ms)
  if ms <= 0 then return end

  local done = async.Future.new()

  Timer.defer(ms, function()
    done:set_result(true)
    async.drain()
  end)

  async.await(done)
end

function Workspace:connection(agent, key)
  local slot = Workspace.slot(agent, key)
  local existing = self._connections[slot]
  local usable = existing and not (existing.done and (existing.err or existing.result.closed))

  if usable then return async.await(existing) end

  local future = async.Future()

  self._connections[slot] = future

  if slot ~= agent.name then self._slots[key] = slot end

  local server, err = servers.get(agent.server)
  local connection

  if not err then
    local ok
    ok, connection, err = pcall(server.connect, agent, self.dir, { spawn = self._opts.spawn, caller = key })
    if not ok then err = tostring(connection) end
  end
  if err then
    if self._connections[slot] == future then
      self._connections[slot] = nil
      if key then self._slots[key] = nil end
    end
    future:set_exception(err)
    return nil, err
  end

  if self._connections[slot] ~= future then
    connection:close()
    future:set_exception('connection closed')
    return nil, 'connection closed'
  end

  future:set_result(connection)

  return connection
end

function Workspace:_use_model(connection, agent, id, model)
  model = model or agent.model

  if not model then return nil end

  return connection:use_model(id, model)
end

function Workspace:forget(key, pending_close)
  local slot = self._slots[key]
  local session = self.sessions[key]
  local future = slot and self._connections[slot]

  self.sessions[key] = nil
  self._slots[key] = nil
  self._restarts[key] = nil
  self._generations[key] = nil

  if session then session:shutdown() end

  if future then
    self._connections[slot] = nil

    if pending_close and async.is_awaitable(pending_close) and not pending_close.done then
      async.detach(function()
        async.await(pending_close)
        if future.done and not future.err then future.result:close() end
      end)
    elseif future.done and not future.err then
      future.result:close()
    end
  end
end

function Workspace:_configure(session, opened, options)
  session:configure(opened and opened.options)
  session:configure(options)

  return self
end

function Workspace:_restore_mode(session, connection, mode_id)
  if type(mode_id) ~= 'string' or mode_id == '' then return end

  local current = session:mode()
  local option = session:option('mode')
  if not option or (current and current.id == mode_id) then return end

  local options, err = connection:set_option(session.id, option.id, mode_id)
  if err then return end

  if options then
    session:configure(options)
  else
    option.current = mode_id
    session:notify({ kind = events.NOTICE.config })
    session.permissions:reconcile()
  end
end

function Workspace:_tool_servers(agent, key)
  return self._opts.servers and self._opts.servers(agent, key) or agent:get_mcp_servers()
end

function Workspace:_session_opts(agent, key, meta)
  return {
    cwd = self.dir,
    mcp_servers = self:_tool_servers(agent, key),
    system_prompt = agent and agent.system,
    meta = object.extend({}, agent and agent.meta or {}, meta or {}),
  }
end

function Workspace:_restore(session, connection)
  local opened, err
  local saved_mode = session:mode()
  local saved_model = session:choice('model')
  local opts = self:_session_opts(session.agent, session.key, session.meta)

  if connection:can_resume() then
    session:begin_load()
    opened, err = connection:resume_session(session.id, opts)
    if session.connection ~= connection or not session:loading() then return nil, 'resume superseded' end
    if err then session:transition(Session.STATE.idle) end
  end

  local replay = not opened
  if replay then
    if not connection:can_load() then return nil, err or 'this agent can neither resume nor load sessions' end
    session:begin_replay()
    opened, err = connection:load_session(session.id, opts)
    if session.connection ~= connection or not session:loading() then return nil, 'load superseded' end
    if err then
      session:end_replay(false)
      return nil, err
    end
  end

  local options = self:_use_model(connection, session.agent, session.id, saved_model and saved_model.value or nil)
  if session.connection ~= connection or not session:loading() then return nil, 'recovery superseded' end
  self:_configure(session, opened, options)
  self:_restore_mode(session, connection, saved_mode and saved_mode.id or nil)
  if session.connection ~= connection or not session:loading() then return nil, 'recovery superseded' end

  if replay then
    session:end_replay(true)
    if opened and opened.has_paused_turn then session:continue_paused_turn() end
    return 'reloaded'
  end

  session:transition(Session.STATE.idle)
  return 'resumed'
end

function Workspace:_recovered(session, how, generation)
  if self._generations[session.key] ~= generation then return end

  local text = 'agent restarted; session ' .. how

  session:notify({ kind = events.NOTICE.restarted, text = text })
  session:emit(events.note('restarted', text))
  session:inform_parent(text)

  if session.prompts:size() > 0 then session.prompts:drain() end

  return true
end

function Workspace:_lost_failed(session, reason, why, generation)
  if self._generations[session.key] ~= generation then return end

  session:close_lost(string.format('%s; not restarting: %s', reason, tostring(why)))
  self:forget(session.key)
  if self._opts.on_closed then self._opts.on_closed(session) end
end

function Workspace:_reconnect(session, reason, generation)
  local connection, err = self:connection(session.agent, session.key)

  if self._generations[session.key] ~= generation or not session:lost() then return end
  if err then return self:_lost_failed(session, reason, err, generation) end

  local attached, why = session:reattach(connection)
  if not attached then return self:_lost_failed(session, reason, why, generation) end

  local how, failure = self:_restore(session, connection)
  if session:lost() or session.state == Session.STATE.closed then return end
  if not how then return self:_lost_failed(session, reason, failure, generation) end
  return self:_recovered(session, how, generation)
end

function Workspace:_recover(session, reason)
  local times = self:_restart_times(session)

  if #times >= Workspace.RESTART_LIMIT then
    session:close_lost(reason .. '; restart limit reached')
    self:forget(session.key)
    if self._opts.on_closed then self._opts.on_closed(session) end
    return
  end

  times[#times + 1] = Timer.now()

  local generation = (self._generations[session.key] or 0) + 1

  self._generations[session.key] = generation

  local base = self._opts.restart_ms or Workspace.RESTART_MS
  local delay = base * 2 ^ (#times - 1)
  local text = reason .. '; restarting'

  session:notify({ kind = events.NOTICE.restarting, text = text, reason = reason })
  session:emit(events.note('restarting', text))
  session:inform_parent(text)

  async.run(function()
    self:_wait(delay)

    if not session:lost() or self._generations[session.key] ~= generation then return end

    local ok, err = pcall(self._reconnect, self, session, reason, generation)

    if not ok then self:_lost_failed(session, reason, err, generation) end
  end)
end

function Workspace:_lost_hook(opts)
  local outer = opts.on_lost

  return function(session, reason)
    if outer then outer(session, reason) end

    self:_recover(session, reason)
  end
end

function Workspace:new_session(agent, opts)
  local connection, err = self:connection(agent, opts.key)

  if err then return nil, err end

  local opened, open_err = connection:new_session(self:_session_opts(agent, opts.key, opts.meta))

  if open_err then
    self:forget(opts.key)
    return nil, open_err
  end

  local requested = opts.model
  local model, model_err = self:_use_model(connection, agent, opened.id, requested)

  if model_err then
    if requested then
      connection:close_session(opened.id)
      self:forget(opts.key)

      return nil, model_err
    end

    console.warn('Agent: ' .. model_err)
  end

  opts = object.extend(opts, { on_lost = self:_lost_hook(opts) })

  local session = Session(object.extend(opts, {
    id = opened.id,
    agent = agent,
    dir = self.dir,
    connection = connection,
  })):attach()

  self:_configure(session, opened, model)
  self.sessions[opts.key] = session

  return session
end

function Workspace:load_session(agent, id, opts)
  local connection, err = self:connection(agent, opts.key)

  if err then return nil, err end

  local session = Session(object.extend(opts, {
    id = id,
    agent = agent,
    dir = self.dir,
    connection = connection,
  })):attach()

  self.sessions[opts.key] = session

  if opts.on_session then
    session:begin_load()
    opts.on_session(session)
  end

  local loaded, load_err = connection:load_session(id, self:_session_opts(agent, opts.key, opts.meta))

  if load_err then
    connection:detach(id)
    self:forget(opts.key)
    return nil, load_err
  end

  self:_configure(session, loaded, self:_use_model(connection, agent, id, opts.model))
  self:_restore_mode(session, connection, opts.mode)
  session.on_lost = self:_lost_hook(opts)
  session:end_load(loaded and loaded.has_paused_turn)

  return session
end

function Workspace:fork(session, message_id, opts)
  local agent = session.agent
  local params = object.extend(self:_session_opts(agent, opts.key, opts.meta), { message_id = message_id })
  local forked, err = session.connection:fork_session(session.id, params)

  if err then return nil, err end

  return self:load_session(agent, forked.id, opts)
end

function Workspace:reload(session)
  if not session:idle() then return false end

  session:begin_replay()

  local opened, err =
    session.connection:load_session(session.id, self:_session_opts(session.agent, session.key, session.meta))
  if not err then self:_configure(session, opened) end
  local changed = session:end_replay(err == nil)

  if err then
    session.prompts:drain()
    return nil, err
  end
  if opened and opened.has_paused_turn then session:continue_paused_turn() end

  return changed
end

function Workspace:find(id, agent_name)
  for _, session in pairs(self.sessions) do
    if session.id == id and (not agent_name or session.agent.name == agent_name) then return session end
  end
end

function Workspace:list(agent)
  local out, seen = {}, {}

  for _, session in pairs(self.sessions) do
    if session.agent.name == agent.name and session.state ~= 'closed' then
      seen[session.id] = true
      out[#out + 1] = { id = session.id, title = session.title, session = session }
    end
  end

  local connection, err = self:connection(agent)

  if err then return nil, err end

  if connection:capabilities().list then
    local stored_sessions, list_err = connection:list_sessions(self.dir)

    if list_err then return nil, list_err end

    local live = {}

    for _, entry in ipairs(out) do
      live[entry.id] = entry
    end

    for _, stored in ipairs(stored_sessions) do
      if not seen[stored.id] then
        out[#out + 1] = { id = stored.id, title = session_types.title(stored.title), updated_at = stored.updated_at }
      elseif live[stored.id].session:adopt_title(stored.title) then
        live[stored.id].title = live[stored.id].session.title
      end
    end
  end

  return out
end

function Workspace:delete(agent, id)
  local live = self:find(id, agent.name)

  if live then self:forget(live.key) end

  local connection, err = self:connection(agent)

  if err then return nil, err end

  return connection:delete_session(id)
end

function Workspace:close()
  for _, session in pairs(self.sessions) do
    session:shutdown()
  end

  for _, future in pairs(self._connections) do
    if future.done and not future.err then future.result:close() end
  end

  self.sessions, self._connections, self._slots = {}, {}, {}

  self._restarts, self._generations = {}, {}
end

return Workspace
