local json = require('core.utils.json')
local object = require('core.utils.object')
local list = require('core.utils.list')
local fs = require('core.system.fs')
local async = require('core.async')
local Object = require('core.Object')
local jsonrpc = require('acp.jsonrpc')
local policy = require('acp.policy')
local paused_turn = require('acp.paused_turn')
local store = require('agent.store')
local PermissionBroker = require('agent.acp.PermissionBroker')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')
local TurnRunner = require('agent.acp.TurnRunner')
local CompactingModel = require('agent.acp.CompactingModel')
local compaction = require('agent.acp.compaction')
local model_selector = require('agent.acp.model_selector')
local session_store = require('agent.acp.session_store')
local tool_guard = require('agent.acp.tool_guard')

local Acp = Object:extend()

Acp.MODEL_UNAVAILABLE = jsonrpc.MODEL_UNAVAILABLE
Acp.TURN_STATE = TurnRunner.STATE
Acp.DEFAULT_MODE = session_store.DEFAULT_MODE
Acp.MODES = session_store.MODES

math.randomseed(os.time() + tonumber(tostring({}):match('0x(%x+)') or '0', 16))

function Acp:constructor(options)
  local limit = options.request_limit or 200
  assert(type(limit) == 'number' and limit > 0 and limit % 1 == 0, 'Expected a positive integer request_limit')

  return {
    send = options.send,
    model = options.model,
    models = options.models or {},
    model_id = options.model_id,
    default_provider = options.default_provider,
    context_window = type(options.context_window) == 'number' and options.context_window > 0 and options.context_window
      or nil,
    sessions = {},
    permission_broker = PermissionBroker(options.send),
    pending_tasks = {},
    closed = false,
    tools = options.tools,
    system_prompt = options.system_prompt,
    default_prompt = options.default_prompt,
    context_provider = options.context_provider,
    default_thinking = options.thinking,
    request_limit = limit,
    default_mode = policy.is_valid_mode(options.mode) and options.mode or Acp.DEFAULT_MODE,
    next_listing = 0,
    listings = {},
    initialized = false,
  }
end

function Acp:send_update(session_id, update)
  self.send(jsonrpc.notification('session/update', { sessionId = session_id, update = update }))
end

function Acp:update(session_id, update)
  local session = self.sessions[session_id]
  if session and session.turn then session.turn:flush() end

  self:send_update(session_id, update)
end

function Acp:get_context_window(session)
  local model = session and session.model
  local discovered = type(model) == 'table'
      and type(model.get_context_window) == 'function'
      and model:get_context_window()
    or nil
  if type(discovered) == 'number' and discovered > 0 then return discovered end

  return self.context_window
end

function Acp:has_pending_permissions()
  return self.permission_broker:has_pending()
end

function Acp:request_permission(session_id, tool_call_id, request, tool)
  return self.permission_broker:request(session_id, tool_call_id, request, tool)
end

function Acp:_extract_prompt_text(blocks)
  if not list.is_list(blocks) or #blocks == 0 then return nil end

  local parts = {}

  for _, block in ipairs(blocks) do
    if type(block) ~= 'table' or block.type ~= 'text' or type(block.text) ~= 'string' then return nil end

    parts[#parts + 1] = block.text
  end

  return table.concat(parts, '\n')
end

function Acp:_resolve_prompt(prompt)
  if prompt == nil and self.default_prompt then
    prompt = { mode = 'append', content = { { type = 'text', text = self.default_prompt } } }
  end
  if prompt == nil then return self.system_prompt end
  if type(prompt) ~= 'table' or (prompt.mode ~= 'append' and prompt.mode ~= 'replace') then
    return nil, 'Invalid systemPrompt'
  end
  local text = self:_extract_prompt_text(prompt.content)
  if not text then return nil, 'Expected text systemPrompt blocks' end
  if prompt.mode == 'append' and self.system_prompt then return self.system_prompt .. '\n\n' .. text end
  return text
end

function Acp:_generate_session_id()
  local session_id

  repeat
    session_id = string.format('tin-%x-%06x', os.time(), math.random(0, 0xffffff))
  until not self.sessions[session_id] and not store.has_session(session_id)

  return session_id
end

function Acp:_build_config(session)
  return model_selector.build_config(session, self.models, self.default_mode, session_store.get_mode_options(session))
end

function Acp:_build_compacted_history(history, system, context_window)
  return compaction.build_history(history, system, context_window or self.context_window)
end

function Acp:_build_model(session, system_prompt)
  return CompactingModel.wrap(session.model, system_prompt or session.system_prompt, self:get_context_window(session))
end

function Acp:_create_turn(session_id)
  return TurnRunner(session_id, self.sessions[session_id], self)
end

function Acp:_cancel(session, discard)
  if session.turn then session.turn:cancel(discard) end
end

function Acp:_run_request(id, fn)
  local task = async.task(fn)
  if task:completed() then
    local ok, err = task:pwait(0)
    if not ok and not self.closed then self.send(jsonrpc.error(id, -32603, tostring(err))) end
    return
  end

  self.pending_tasks[task] = true
  async.run(function()
    local _, err = async.await(task)
    self.pending_tasks[task] = nil
    if err and not self.closed then self.send(jsonrpc.error(id, -32603, tostring(err))) end
  end)
end

function Acp:_initialize(id, params)
  if type(params.protocolVersion) ~= 'number' or params.protocolVersion < 1 then
    return self.send(jsonrpc.error(id, -32602, 'Unsupported protocol version'))
  end

  self.initialized = true
  self.send(jsonrpc.result(id, {
    protocolVersion = 1,
    _meta = {
      steering = { supported = true },
      structuredOutput = true,
      thinking = true,
      readOnly = true,
    },
    agentCapabilities = {
      _meta = { [paused_turn.CAPABILITY] = true },
      loadSession = true,
      sessionCapabilities = {
        systemPrompt = json.empty_object(),
        close = json.empty_object(),
        list = json.empty_object(),
        delete = json.empty_object(),
      },
    },
  }))
end

function Acp:_reconcile_permissions(session_id, session)
  self.permission_broker:reconcile(session_id, session)
end

function Acp:_resolve_model(name)
  local built, err = self.model(name)
  if not built then return nil, err end
  if built.request then return { model = built } end
  return built
end

function Acp:_set_model(id, params)
  self:_run_request(id, function()
    local session = self.sessions[params.sessionId]
    if not session or session.turn then return self.send(jsonrpc.error(id, -32602, 'Expected an idle session')) end

    local name = params.modelId
    if type(name) ~= 'string' or name == '' then return self.send(jsonrpc.error(id, -32602, 'Invalid model')) end

    local cross_provider
    local selection = model_selector.resolve_request(self.default_provider, name, session.model_id)
    name, cross_provider = selection.name, selection.cross_provider
    local models = cross_provider and {} or (session.models or self.models)
    if name == 'auto' then name = session.model_id or models[1] end
    if
      type(name) ~= 'string'
      or name == ''
      or (#models > 0 and name ~= self.model_id and name ~= session.model_id and not object.contains(models, name))
    then
      return self.send(jsonrpc.error(id, -32602, 'Invalid model'))
    end

    local built, err = self:_resolve_model(name)
    if self.closed then return end
    if self.sessions[params.sessionId] ~= session or session.turn then
      return self.send(jsonrpc.error(id, -32602, 'Expected an idle session'))
    end
    if not built or not built.model then return self.send(jsonrpc.error(id, Acp.MODEL_UNAVAILABLE, err)) end

    name = model_selector.resolve_switched(
      session,
      built.model,
      name,
      built.discovered,
      self.models,
      cross_provider,
      built.qualified
    )
    session.model, session.model_id = built.model, name
    session_store.sync_meta(params.sessionId, session)
    self.send(jsonrpc.result(id, { configOptions = self:_build_config(session) }))
  end)
end

function Acp:_set_mode(id, params)
  local session = self.sessions[params.sessionId]
  if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end

  local mode = params.modeId
  if not policy.is_valid_mode(mode) then return self.send(jsonrpc.error(id, -32602, 'Invalid mode')) end
  if not policy.can_use_mode(mode, session.ceiling) then
    return self.send(jsonrpc.error(id, -32602, 'Read-only session is locked to plan mode'))
  end

  session.mode = mode
  session_store.sync_meta(params.sessionId, session)
  if session.turn then session.turn:sync_tools() end
  self:update(params.sessionId, { sessionUpdate = 'current_mode_update', currentModeId = mode })
  self:_reconcile_permissions(params.sessionId, session)
  self.send(jsonrpc.result(id, { configOptions = self:_build_config(session) }))
end

function Acp:_set_config_option(id, params)
  if params.configId == 'model' then
    return self:_set_model(id, { sessionId = params.sessionId, modelId = params.value })
  end
  if params.configId == 'mode' then
    return self:_set_mode(id, { sessionId = params.sessionId, modeId = params.value })
  end

  return self.send(jsonrpc.error(id, -32602, 'Unsupported configuration option'))
end

function Acp:_select_initial_model(saved_model)
  local default = self.model_id or self.models[1]
  if type(saved_model) ~= 'string' or saved_model == '' or saved_model == 'auto' then return default end
  if #self.models > 0 and not object.contains(self.models, saved_model) then return default end
  if model_selector.resolve_request(self.default_provider, saved_model).cross_provider then return default end
  return saved_model
end

function Acp:_open(id, params, saved_model)
  local cwd = params.cwd
  local mcp = params.mcpServers or {}

  if type(cwd) ~= 'string' or cwd:sub(1, 1) ~= '/' or not fs.is_dir(cwd) then
    return self.send(jsonrpc.error(id, -32602, 'cwd must be an absolute directory'))
  end

  if not list.is_list(mcp) or #mcp > 0 then
    return self.send(jsonrpc.error(id, -32602, 'MCP servers are unsupported'))
  end

  local system, problem = self:_resolve_prompt(params.systemPrompt)
  if problem then return self.send(jsonrpc.error(id, -32602, problem)) end

  local parsed_meta, meta_problem = session_store.parse_meta(params._meta, self.default_thinking)
  if meta_problem then return self.send(jsonrpc.error(id, -32602, meta_problem)) end

  local name = self:_select_initial_model(saved_model)
  local built, err = self:_resolve_model(name)
  if self.closed then return end
  if not built or not built.model then return self.send(jsonrpc.error(id, Acp.MODEL_UNAVAILABLE, err)) end

  local selection = model_selector.resolve_opened(built.model, name, built.discovered, self.models, built.qualified)
  local ceiling = parsed_meta.ceiling and policy.clip(policy.DEFAULT_CEILING, parsed_meta.ceiling)
    or policy.DEFAULT_CEILING
  if parsed_meta.read_only == true then ceiling = policy.clip(ceiling, policy.PRESETS.plan) end
  if parsed_meta.allow_exec == false then ceiling = policy.clip(ceiling, policy.PRESETS.accept_edits) end
  local mode = policy.is_read_only(ceiling) and policy.MODE.plan or parsed_meta.mode or self.default_mode

  return {
    model = built.model,
    model_id = selection.id,
    models = selection.models,
    system_prompt = system,
    workspace_context = type(self.context_provider) == 'function' and self.context_provider(cwd) or nil,
    ceiling = ceiling,
    mode = mode,
    thinking = parsed_meta.thinking,
    allowed_tools = parsed_meta.allowed_tools,
    output_schema = parsed_meta.output_schema,
    cwd = cwd,
    history = {},
    stored = false,
    persisted_history_length = 0,
  }
end

function Acp:_create_session(id, params)
  self:_run_request(id, function()
    local session = self:_open(id, params)
    if not session or self.closed then return end

    local session_id = self:_generate_session_id()
    self.sessions[session_id] = session
    self.send(jsonrpc.result(id, { sessionId = session_id, configOptions = self:_build_config(session) }))
  end)
end

function Acp:_enumerate_sessions(id, params)
  local cwd = type(params.cwd) == 'string' and params.cwd or nil
  local page = session_store.get_page(self, cwd, params.cursor)
  local entries, cursor = page and page.entries, page and page.cursor
  if not entries then return self.send(jsonrpc.error(id, -32602, 'Invalid or expired session list cursor')) end

  local sessions = {}
  for _, entry in ipairs(entries) do
    sessions[#sessions + 1] = {
      sessionId = entry.id,
      cwd = entry.cwd,
      title = entry.title,
      updatedAt = os.date('!%Y-%m-%dT%H:%M:%SZ', tonumber(entry.updated_at) or 0),
    }
  end

  self.send(jsonrpc.result(id, { sessions = sessions, nextCursor = cursor }))
end

function Acp:_delete(id, params)
  local session_id = params.sessionId
  local session = type(session_id) == 'string' and self.sessions[session_id]

  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  if session then
    self:_cancel(session, true)
    self.sessions[session_id] = nil
  end

  local deleted, err = store.delete_session(session_id)
  if not deleted and not (session and not session.stored) then return self.send(jsonrpc.error(id, -32602, err)) end

  self.send(jsonrpc.result(id, {}))
end

function Acp:_continue_paused_turn(id, params)
  local session_id = params.sessionId
  local session = self.sessions[session_id]
  if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end
  if session.turn then return self.send(jsonrpc.error(id, -32602, 'A turn is already running')) end

  local paused, problem = store.read_pause(session_id)
  if not paused then return self.send(jsonrpc.error(id, -32602, problem)) end

  session.history = paused.history
  session.persisted_history_length = #paused.history

  local turn = self:_create_turn(session_id)
  turn.encoder:encode_history(paused.history)
  turn:start(id, nil, paused)
end

function Acp:_handle_prompt(id, params)
  local session_id = params.sessionId
  local session = self.sessions[session_id]
  if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end
  if session.turn then return self.send(jsonrpc.error(id, -32602, 'A prompt is already running')) end

  local text = self:_extract_prompt_text(params.prompt)
  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end

  if session.stored then
    local snapshot, problem = store.read_history(session_id)
    local history, paused, claimed =
      snapshot and snapshot.history, snapshot and snapshot.paused, snapshot and snapshot.claimed
    if not history then return self.send(jsonrpc.error(id, -32603, problem)) end
    if paused then
      return self.send(jsonrpc.error(id, -32602, 'Reload this session to answer its pending tool approvals'))
    end
    if claimed then return self.send(jsonrpc.error(id, -32602, 'Another client is continuing this session')) end

    session.history = history
    session.persisted_history_length = #history
  end

  self:_create_turn(session_id):start(id, text)
end

function Acp:_apply_system_prompt(session, system_prompt)
  if system_prompt == nil then return true end

  local system, err = self:_resolve_prompt(system_prompt)
  if err then return false, err end

  session.system_prompt = system
  return true
end

function Acp:_reload_stored_history(session_id, session)
  if not session.stored then return { loaded = true } end

  local snapshot, problem = store.read_history(session_id)
  local history, saved_pause = snapshot and snapshot.history, snapshot and snapshot.paused
  if not history then return nil, problem end

  session.history = history
  session.persisted_history_length = #history
  return { loaded = true, pause = saved_pause }
end

function Acp:_load(id, params)
  self:_run_request(id, function()
    local session_id = params.sessionId
    if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

    local session = self.sessions[session_id]
    if session and session.turn then return self.send(jsonrpc.error(id, -32602, 'A turn is already running')) end

    local paused
    local loaded_from_store = false
    if not session then
      local saved, load_err = store.load_session(session_id, params.cwd)
      local meta, history, saved_pause = saved and saved.meta, saved and saved.history, saved and saved.paused
      if not meta then return self.send(jsonrpc.error(id, -32602, load_err)) end
      session = self:_open(id, params, meta.model_id)
      if not session or self.closed then return end

      local existing = self.sessions[session_id]
      if existing then
        if existing.turn then return self.send(jsonrpc.error(id, -32602, 'A turn is already running')) end
        session = existing
      else
        session_store.restore_meta(session, meta)
        session.history, session.stored, session.title = history, true, meta.title
        session.persisted_history_length = #history
        self.sessions[session_id] = session
        paused = saved_pause
        loaded_from_store = true
      end
    end

    if not loaded_from_store then
      local applied, prompt_err = self:_apply_system_prompt(session, params.systemPrompt)
      if not applied then return self.send(jsonrpc.error(id, -32602, prompt_err)) end

      local reload, load_error = self:_reload_stored_history(session_id, session)
      local reloaded, saved_pause = reload and reload.loaded, reload and reload.pause
      if not reloaded then return self.send(jsonrpc.error(id, -32602, load_error)) end
      paused = saved_pause
    end

    local meta = params._meta
    local client_continues = paused and type(meta) == 'table' and meta[paused_turn.CLIENT_CONTINUES] == true
    local turn, encoder
    if paused and not client_continues then
      turn = self:_create_turn(session_id)
      encoder = turn.encoder
    else
      local registry = tool_guard.build_tools(self.tools, session_id, session)
      local by_name = registry.by_name
      encoder = SessionUpdateEncoder(by_name, self:get_context_window(session))
    end

    for _, update in ipairs(encoder:encode_history(session.history)) do
      self:update(session_id, update)
    end

    local result = client_continues and { _meta = { [paused_turn.HAS_PAUSED_TURN] = true } } or {}
    result.configOptions = self:_build_config(session)
    self.send(jsonrpc.result(id, result))
    if turn then turn:start(nil, nil, paused) end
  end)
end

function Acp:_resolve_permission_response(id, result)
  self.permission_broker:resolve_response(id, result)
end

function Acp:_close_session(id, params)
  local session_id = params.sessionId
  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  local session = self.sessions[session_id]
  if session then
    self:_cancel(session, true)
    self.sessions[session_id] = nil
  end

  self.send(jsonrpc.result(id, json.empty_object()))
end

function Acp:_steer(id, params)
  local session = self.sessions[params.sessionId]
  local turn = session and session.turn
  if not turn or not turn:can_steer() then return self.send(jsonrpc.result(id, { outcome = 'promptRequired' })) end

  local text = self:_extract_prompt_text(params.prompt)
  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end

  turn:enqueue_steer(text)
  self.send(jsonrpc.result(id, { outcome = 'accepted' }))
end

local REQUEST_HANDLERS = {
  ['_session/steering'] = Acp._steer,
  ['session/set_mode'] = Acp._set_mode,
  ['session/set_model'] = Acp._set_model,
  ['session/set_config_option'] = Acp._set_config_option,
  ['session/new'] = Acp._create_session,
  ['session/list'] = Acp._enumerate_sessions,
  ['session/load'] = Acp._load,
  ['session/close'] = Acp._close_session,
  ['session/delete'] = Acp._delete,
  ['session/prompt'] = Acp._handle_prompt,
  [paused_turn.METHOD] = Acp._continue_paused_turn,
}

function Acp:receive(message)
  local id = message.id
  local method = message.method
  local params = message.params or {}

  if method == nil then return self:_resolve_permission_response(id, message.result) end

  if type(params) ~= 'table' then
    if id ~= nil then self.send(jsonrpc.error(id, -32602, 'Expected an object for params')) end
    return
  end

  if method == 'session/cancel' then
    local session = self.sessions[params.sessionId]
    if session then self:_cancel(session) end
    return
  end

  if id == nil then return end
  if method == 'initialize' then return self:_initialize(id, params) end
  if not self.initialized then return self.send(jsonrpc.error(id, -32600, 'Initialize first')) end

  local handle = REQUEST_HANDLERS[method]
  if handle then return handle(self, id, params) end

  self.send(jsonrpc.error(id, jsonrpc.METHOD_NOT_FOUND, 'Unknown method'))
end

function Acp:close()
  self.closed = true

  for task in pairs(self.pending_tasks) do
    self.pending_tasks[task] = nil
    task:close()
    task:pwait(1000)
  end

  for session_id, session in pairs(self.sessions) do
    local turn = session.turn
    if turn then
      self:_cancel(session, true)
      turn.task:pwait(1000)
    end
    self.sessions[session_id] = nil
  end
end

return Acp
