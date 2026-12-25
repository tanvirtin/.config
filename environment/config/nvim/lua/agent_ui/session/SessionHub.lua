local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local env = lazy('core.system.env')
local async = lazy('agent_ui.async')
local policy = require('acp.policy')
local agent = lazy('agent_ui.agents')
local object = lazy('core.utils.object')
local servers = lazy('agent_ui.servers')
local providers = lazy('agent.providers')
local mail = require('agent_ui.types.mail')
local agent_tools = lazy('nvim_mcp.agent_tools')
local Session = lazy('agent_ui.session.Session')
local permissions = lazy('agent_ui.permissions')
local session_types = lazy('agent_ui.types.session')
local Workspace = lazy('agent_ui.session.Workspace')
local session_store = require('agent_ui.session.store')
local Admission = lazy('agent_ui.session.gates.Admission')
local PermissionState = lazy('agent_ui.session.gates.PermissionState')

local SessionHub = Object:extend()
local MAX_FAILURES = 256

SessionHub.DEFAULTS = {
  agent = nil,
  subagent = 'native',
  auto_allow = nil,
  allow_read_only_shell = false,
  max_running = 4,
  local_max_running = 1,
  max_depth = 2,
  ask = nil,
  elicit = nil,
  spawn = nil,
}

function SessionHub._find_editor_script()
  local found = fs.runtime_file('lua/nvim_mcp/run.lua')

  assert(found and found ~= '', 'agent_ui cannot find nvim_mcp/run.lua on its runtime path')

  return found
end

function SessionHub.resolve_endpoint(a, model)
  if a.server ~= 'native' then return end
  local native = servers.get(a.server)
  return providers.resolve_endpoint(native.build_model_options(a, model))
end

function SessionHub._resolve_pool(a, model)
  local endpoint = SessionHub.resolve_endpoint(a, model)
  return endpoint and endpoint.local_server and endpoint.base_url:gsub('/+$', '') or nil
end

function SessionHub:constructor(store)
  local instance = {
    config = object.deep_copy(SessionHub.DEFAULTS),
    store = store or session_store,
    workspaces = {},
    _starting = {},
    _failed = {},
    _loads = {},
    _fleets = {},
    _next_key = 0,
  }

  instance.admission = Admission({
    store = instance.store,
    pool_of = function(session)
      if session.agent and session.agent.server == 'native' then
        local choice = session:choice('model')
        if choice then session.endpoint_pool = SessionHub._resolve_pool(session.agent, choice.value) end
      end
      return session.endpoint_pool
    end,
    pool_limit = function(_, session)
      return session.agent.meta.max_concurrent or instance.config.local_max_running
    end,
    limit = function()
      return instance.config.max_running
    end,
  })
  instance._admit = function(session)
    return instance.admission:allows(session)
  end

  return instance
end

function SessionHub:register_events()
  self.admission:register_events()

  return self
end

function SessionHub:configure(overrides)
  self.config = object.extend(self.config, overrides)

  return self
end

function SessionHub:dir()
  return fs.cwd()
end

function SessionHub:editor_server(key)
  local name = permissions.MCP_NAME

  if key and key ~= '' then name = name .. '_' .. key end

  return {
    name = name,
    command = env.progpath(),
    args = { '--headless', '-u', 'NONE', '-l', SessionHub._find_editor_script(), env.server_address() },
    env = { { name = 'AGENT_SESSION', value = key or '' } },
  }
end

function SessionHub:workspace(dir)
  dir = dir or self:dir()

  if not self.workspaces[dir] then
    self.workspaces[dir] = Workspace(dir, {
      spawn = function(a, d)
        return self.config.spawn and self.config.spawn(a, d) or nil
      end,
      servers = function(a, key)
        local configured = a:get_mcp_servers()

        if a.editor_mcp then table.insert(configured, 1, self:editor_server(key)) end

        return configured
      end,
    })
  end

  return self.workspaces[dir]
end

function SessionHub:admit(session)
  return self.admission:allows(session)
end

function SessionHub:running()
  return self.admission:running()
end

function SessionHub:admit_waiting()
  self.admission:release()
end

function SessionHub:_resolve_ceiling(parent, restricted, allow_exec)
  local ceiling = parent and parent.ceiling or policy.DEFAULT_CEILING

  if restricted then ceiling = policy.clip(ceiling, policy.PRESETS.plan) end
  if parent and not allow_exec then ceiling = policy.clip(ceiling, policy.PRESETS.accept_edits) end

  return ceiling
end

function SessionHub:_approve_for(a, extra)
  local auto_allow = self.config.auto_allow
  local restricted = extra and extra.read_only
  local member = extra ~= nil and extra.parent ~= nil

  if auto_allow == nil then auto_allow = a.policy.auto_allow == true end

  return permissions.new({
    ask = self.config.ask,
    ceiling = extra and extra.ceiling,
    read_only = restricted == true,
    auto_allow = not restricted and auto_allow,
    auto_native = not restricted and a.server == 'native',
    allow_read_only_shell = not restricted and member and self.config.allow_read_only_shell == true,
    allow_exec = not restricted and (not member or extra.allow_exec == true),
  })
end

function SessionHub:_resolve_allow_exec(parent, requested)
  if not parent or requested ~= true then return false end

  return parent.depth == 0 or parent.allow_exec == true
end

function SessionHub:_session_opts(a, extra)
  return object.extend({
    endpoint_pool = SessionHub._resolve_pool(a, extra.model),
    approve = self:_approve_for(a, extra),
    elicit = self.config.elicit,
    admit = self._admit,
  }, extra)
end

function SessionHub:_fleet_grants(parent)
  if not parent then return nil end

  self._fleets[parent.key] = self._fleets[parent.key] or PermissionState()

  return self._fleets[parent.key]
end

function SessionHub:_resolve_agent(name)
  local found = agent.get(name or self.config.agent)

  if not found then
    local wanted = name or self.config.agent or agent.default_name or agent.DEFAULT

    return nil, 'unknown agent: ' .. tostring(wanted)
  end

  return found
end

function SessionHub:_new_key()
  self._next_key = self._next_key + 1

  return 'h' .. self._next_key
end

function SessionHub:_open(key, opts)
  local parent = opts.parent and self.store.get(opts.parent)
  if opts.parent and not parent then return nil, 'Parent session is closed' end
  local restricted = opts.read_only == true or (parent and parent.read_only == true)
  local allowed = agent_tools.select_tools(parent and parent.allowed_tools, opts.tools)
  local native_options = restricted or allowed or opts.output_schema or opts.thinking ~= nil
  local name = opts.agent or (parent and (not opts.model or native_options) and self.config.subagent)
  local a, err = self:_resolve_agent(name)

  if err then return nil, err end

  if native_options and a.server ~= 'native' then return nil, 'Delegation options require a native agent' end
  if a.server == 'native' then
    restricted = restricted or a.meta.read_only == true
    allowed = agent_tools.select_tools(a.meta.tools, allowed)
  end
  local depth = parent and parent.depth + 1 or 0

  if depth > self.config.max_depth then
    return nil, string.format('sessions may only nest %d deep', self.config.max_depth)
  end

  local dir = opts.dir or (parent and parent.dir) or self:dir()

  local notify_parent
  if parent then
    notify_parent = function(text)
      return self:send(parent, mail.wrap(key, text), nil, { steer = true })
    end
  end

  local workspace = self:workspace(dir)
  local allow_exec = not restricted and self:_resolve_allow_exec(parent, opts.allow_exec)
  local ceiling = self:_resolve_ceiling(parent, restricted, allow_exec)
  local session, start_err = workspace:new_session(
    a,
    self:_session_opts(a, {
      key = key,
      label = opts.label,
      parent = parent and parent.key,
      depth = depth,
      allow_exec = allow_exec,
      read_only = restricted == true,
      ceiling = ceiling,
      allowed_tools = allowed,
      meta = {
        read_only = restricted or nil,
        ceiling = (restricted or (parent ~= nil and not allow_exec)) and ceiling or nil,
        tools = allowed,
        thinking = opts.thinking,
        output_schema = opts.output_schema,
      },
      grants = self:_fleet_grants(parent),
      model = opts.model,
      notify_parent = notify_parent,
    })
  )

  if start_err then return nil, start_err end
  if not self._starting[key] or (parent and self.store.get(parent.key) ~= parent) then
    session:close()
    workspace:forget(key)
    return nil, 'Session closed during startup'
  end

  return self.store.add(session)
end

function SessionHub:start(opts)
  opts = opts or {}

  local key = self:_new_key()

  self._starting[key] = true

  local task = async.run(function()
    local ok, session, err = pcall(self._open, self, key, opts)
    if not ok then
      err, session = tostring(session), nil
      local workspace = self.workspaces[opts.dir or self:dir()]
      if workspace then workspace:forget(key) end
    end
    if self._starting[key] and err then
      if #self._failed >= MAX_FAILURES then table.remove(self._failed, 1) end
      self._failed[#self._failed + 1] = { key = key, error = tostring(err), item = opts.label }
    end
    self._starting[key] = nil

    return session, err
  end)

  task.key = key

  return task
end

function SessionHub:starting(key, consume)
  if self._starting[key] then return true end
  if self.store.get(key) then return nil end
  for i, failure in ipairs(self._failed) do
    if failure.key == key then
      if consume then table.remove(self._failed, i) end
      return failure.error, failure.item
    end
  end
  return nil
end

function SessionHub:_load(workspace, a, opts)
  local live = workspace:find(opts.id, a.name)
  if live and live.state ~= Session.STATE.closed then return live end

  local shown
  local session, load_err = workspace:load_session(
    a,
    opts.id,
    self:_session_opts(a, {
      key = self:_new_key(),
      title = opts.title,
      on_session = opts.on_session and function(session)
        shown = self.store.add(session)
        opts.on_session(session)
      end,
    })
  )

  if load_err then
    if shown then
      self.store.remove(shown.key)
      shown:close()
    end

    return nil, load_err
  end

  return shown or self.store.add(session)
end

function SessionHub:load(opts)
  local workspace = self:workspace(opts.dir)
  local a, err = self:_resolve_agent(opts.agent)

  if err then
    return async.run(function()
      return nil, err
    end)
  end

  local key = session_types.get_identity(a, opts.id, workspace.dir)
  local pending = self._loads[key]
  if pending and not pending.done then return pending end

  local task = async.run(function()
    return self:_load(workspace, a, opts)
  end)

  self._loads[key] = task
  async.detach(function()
    async.await(task)
    if self._loads[key] == task then self._loads[key] = nil end
  end)

  return task
end

function SessionHub:fork(session, message_id)
  local mode = session:mode()

  return async.run(function()
    local forked, err = self:workspace(session.dir):fork(
      session,
      message_id,
      self:_session_opts(session.agent, {
        key = self:_new_key(),
        allow_exec = session.allow_exec,
        read_only = session.read_only,
        ceiling = session.ceiling,
        allowed_tools = session.allowed_tools,
        meta = session.meta,
        mode = mode and mode.id or nil,
        title = (session.title or 'untitled') .. ' (fork)',
      })
    )

    if err then return nil, err end

    return self.store.add(forked)
  end)
end

function SessionHub:list(dir, agent_name)
  return async.run(function()
    local a, err = self:_resolve_agent(agent_name)

    if err then return nil, err end

    return self:workspace(dir):list(a)
  end)
end

function SessionHub:_find_descendants(key, found)
  found = found or {}

  for _, child in ipairs(self.store.list()) do
    if child.parent == key then
      self:_find_descendants(child.key, found)
      found[#found + 1] = child
    end
  end

  return found
end

function SessionHub:_close_session(session)
  session:close()
  self.store.remove(session.key)
  self._fleets[session.key] = nil

  if self.workspaces[session.dir] then self.workspaces[session.dir]:forget(session.key) end
end

function SessionHub:delete(opts)
  return async.run(function()
    local workspace = self:workspace(opts.dir)
    local a, err = self:_resolve_agent(opts.agent)

    if err then return nil, err end

    local live = workspace:find(opts.id, a.name)

    if live then
      for _, descendant in ipairs(self:_find_descendants(live.key)) do
        self:_close_session(descendant)
      end
    end

    local _, delete_err = workspace:delete(a, opts.id)

    if live then
      self.store.remove(live.key)
      self._fleets[live.key] = nil
    end

    if delete_err then return nil, delete_err end

    return true
  end)
end

function SessionHub:prompt(session, text, context)
  if not self:admit(session) then
    return nil, string.format('%d turns are already running (max_running)', self.config.max_running)
  end

  return session:prompt(text, context)
end

function SessionHub:send(session, text, context, opts)
  return session:submit(text, context, opts)
end

function SessionHub:reload(session)
  return async.run(function()
    return self:workspace(session.dir):reload(session)
  end)
end

function SessionHub:session(key)
  return self.store.get(key)
end

function SessionHub:sessions(dir)
  return self.store.list(dir)
end

function SessionHub:close(key)
  local session = self.store.get(key)
  if not session then
    self._starting[key] = nil
    self:starting(key, true)
    return
  end

  for _, descendant in ipairs(self:_find_descendants(key)) do
    self:_close_session(descendant)
  end

  self:_close_session(session)
end

function SessionHub:shutdown()
  for _, workspace in pairs(self.workspaces) do
    workspace:close()
  end

  self.store.clear()
  self._failed = {}
  self.workspaces, self._starting, self._fleets, self._loads = {}, {}, {}, {}

  return self
end

return SessionHub
