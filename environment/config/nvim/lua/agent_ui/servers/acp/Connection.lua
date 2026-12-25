local Timer = require('core.Timer')
local Object = require('core.Object')
local str = require('core.utils.str')
local jsonrpc = require('acp.jsonrpc')
local async = require('agent_ui.async')
local console = require('core.console')
local json = require('core.utils.json')
local wire = require('acp.terminal.wire')
local object = require('core.utils.object')
local paused_turn = require('acp.paused_turn')
local files = require('agent_ui.servers.acp.files')
local updates = require('agent_ui.servers.acp.updates')
local permission = require('agent_ui.types.permission')
local acp_config = require('agent_ui.servers.acp.config')
local elicitation = require('agent_ui.types.elicitation')
local capabilities = require('agent_ui.types.capabilities')
local translate = require('agent_ui.servers.acp.translate')
local Terminals = require('agent_ui.servers.acp.Terminals')

local Connection = Object:extend()

Connection.PROTOCOL_VERSION = 1

Connection.CLIENT_INFO = { name = 'agent_ui', title = 'Neovim agent_ui', version = '0.1.0' }

Connection.AUTH_REQUIRED = jsonrpc.AUTH_REQUIRED

Connection.REQUEST_TIMEOUT_MS = 30000
Connection.CANCEL_GRACE_MS = 10000
Connection.TURN_METHODS = {
  ['session/prompt'] = true,
  [paused_turn.METHOD] = true,
}

function Connection:constructor(transport, dir)
  local conn = {
    transport = transport,
    dir = dir,
    _next_id = 0,
    _pending = {},
    _listeners = {},
    _early = {},
    _early_asks = {},
    _detached = {},
    _incoming = {},
    _elicitations = {},
    _terminals = {},
    _session_terminals = {},
    _tool_inputs = {},
    _model_options = {},
    _terminal_manager = Terminals(),
    closed = false,
    agent_capabilities = {},
  }

  transport:on_message(function(message)
    Connection._dispatch(conn, message)
  end)

  transport:on_close(function(out)
    Connection._closed(conn, out)
  end)

  return conn
end

function Connection:capabilities()
  local prompt = self:prompt_capabilities()

  return capabilities.new({
    load = self:can_load(),
    resume = self:supports('resume'),
    fork = self:supports('fork'),
    fork_at_message = self:supports('fork') and self.fork_at_message == true,
    list = self:supports('list'),
    close = self:supports('close'),
    delete = self:supports('delete'),
    steer = self:steering(),
    system_prompt = self:supports('systemPrompt'),
    embedded_context = prompt.embeddedContext == true,
    images = prompt.image == true,
    audio = prompt.audio == true,
  })
end

function Connection:prompt_capabilities()
  return self.agent_capabilities.promptCapabilities or {}
end

function Connection.exit_reason(out)
  if out and out.signal and out.signal ~= 0 then return 'agent was killed by signal ' .. out.signal end

  return 'agent exited' .. (out and out.code and (' with code ' .. out.code) or '')
end

function Connection:_forget(id)
  local request = self._pending[id]
  if not request then return end

  self._pending[id] = nil
  if request.timer then request.timer:close() end
  return request.future
end

function Connection:_closed(out, reason)
  if self.closed then return end
  reason = reason or Connection.exit_reason(out)
  local stderr = str.trim(table.concat(self.transport.stderr or {}))

  if stderr ~= '' then reason = reason .. ': ' .. stderr:sub(-500) end

  self.closed = true
  self._tool_inputs = {}
  self._model_options = {}
  self._terminals = {}
  self._session_terminals = {}
  self._early = {}
  self._early_asks = {}
  self._incoming = {}
  self._elicitations = {}
  self._detached = {}
  self._terminal_manager:close()

  for id in pairs(self._pending) do
    self:_forget(id):set_exception(reason)
  end

  local listeners = self._listeners
  self._listeners = {}

  for _, listener in pairs(listeners) do
    if listener.close then listener.close(reason) end
  end

  async.drain()
end

function Connection:_expire(id, ms, reason)
  local request = self._pending[id]
  request.timer = Timer()
  request.timer:after(ms, function()
    local future = self:_forget(id)
    if not future then return end

    future:set_exception(reason)
    async.drain()
  end)
end

function Connection:request(method, params)
  if self.closed then
    local future = async.Future.new()
    future:set_exception('agent is not running')
    return future
  end

  self._next_id = self._next_id + 1

  local id = self._next_id
  local future = async.Future.new()

  self._pending[id] = {
    future = future,
    method = method,
    session_id = type(params) == 'table' and params.sessionId or nil,
  }
  self.transport:send(jsonrpc.request(id, method, params))

  if self._pending[id] and not Connection.TURN_METHODS[method] then
    local why = string.format('the agent did not answer %s within %d ms', method, self.REQUEST_TIMEOUT_MS)
    self:_expire(id, self.REQUEST_TIMEOUT_MS, why)
  end

  return future
end

function Connection:notify(method, params)
  if not self.closed then self.transport:send(jsonrpc.notification(method, params)) end
end

Connection.PERMISSION_METHOD = 'session/request_permission'

function Connection:_terminal_event(delegate, record)
  if self.closed or not record or not self._terminals[record.id] then return end
  if not (delegate and delegate.event) then return end

  local event = updates.terminal_event(record, self._terminals)

  if event then delegate.event(event) end
end

function Connection:_notify_terminal(session_id, record)
  self:_terminal_event(session_id and self._listeners[session_id], record)
end

function Connection:_track_tool_input(session_id, update)
  if not session_id or type(update) ~= 'table' or type(update.toolCallId) ~= 'string' then return end

  local kind = update.sessionUpdate

  if kind ~= 'tool_call' and kind ~= 'tool_call_update' then return end

  if update.status == 'completed' or update.status == 'failed' then
    local by_tool = self._tool_inputs[session_id]

    if by_tool then
      by_tool[update.toolCallId] = nil
      if next(by_tool) == nil then self._tool_inputs[session_id] = nil end
    end

    return
  end

  local existing = self._tool_inputs[session_id] and self._tool_inputs[session_id][update.toolCallId]
  local raw_input = type(update.rawInput) == 'table' and next(update.rawInput) ~= nil and update.rawInput
    or (existing and existing.raw_input)
    or nil
  local resolved_name, resolved_input = updates.resolve_tool(update, raw_input)
  local name = resolved_name or (existing and existing.name) or nil
  local input = (resolved_name and resolved_input) or (existing and existing.input) or resolved_input
  local category = type(update.kind) == 'string' and update.kind or (existing and existing.kind) or nil

  if raw_input or name or category then
    self._tool_inputs[session_id] = self._tool_inputs[session_id] or {}
    self._tool_inputs[session_id][update.toolCallId] = {
      raw_input = raw_input,
      input = input,
      name = name,
      kind = category,
    }
  end
end

function Connection:_deliver(delegate, update, session_id)
  self:_track_tool_input(session_id, update)

  local unlinked = {}

  for _, id in ipairs(wire.references(update and update.content)) do
    if not self._terminals[id] then unlinked[#unlinked + 1] = id end
  end

  local event = updates.from_update(update, self._terminals)

  if event and delegate.event then delegate.event(event) end

  for _, id in ipairs(unlinked) do
    if self._terminals[id] then self:_terminal_event(delegate, self._terminal_manager:snapshot(id)) end
  end
end

function Connection:attach(session_id, delegate)
  self._listeners[session_id] = delegate
  self._detached[session_id] = nil

  local early = self._early[session_id] or {}
  self._early[session_id] = nil

  for _, update in ipairs(early) do
    self:_deliver(delegate, update, session_id)
  end

  local asks = self._early_asks[session_id] or {}
  self._early_asks[session_id] = nil

  for _, message in ipairs(asks) do
    self:_on_request(message)
  end
end

function Connection:detach(session_id)
  local listener = self._listeners[session_id]

  for id, owner in pairs(self._elicitations) do
    if owner == listener then self._elicitations[id] = nil end
  end

  self._listeners[session_id] = nil
  self._detached[session_id] = true
  self._early[session_id] = nil
  self._tool_inputs[session_id] = nil
  self._model_options[session_id] = nil

  for _, message in ipairs(self._early_asks[session_id] or {}) do
    self:_refuse(message)
  end

  self._early_asks[session_id] = nil

  local owned = self._session_terminals[session_id]
  self._session_terminals[session_id] = nil
  for terminal_id in pairs(owned or {}) do
    self._terminals[terminal_id] = nil
    pcall(self._terminal_manager.release, self._terminal_manager, terminal_id)
  end

  for id, entry in pairs(self._incoming) do
    if entry.session_id == session_id then self._incoming[id] = nil end
  end

  for id, request in pairs(self._pending) do
    if Connection.TURN_METHODS[request.method] and request.session_id == session_id then
      self:_forget(id):set_exception('session detached during prompt')
    end
  end
end

function Connection:_dispatch(message)
  if self.closed then return end
  if jsonrpc.is_response(message) then
    local future = self:_forget(message.id)
    if not future then return end

    if message.error then
      future:set_exception(self:_failure(message.error))
    else
      future:set_result(message.result)
    end

    async.drain()
  elseif jsonrpc.is_request(message) then
    self:_on_request(message)
  elseif message.method == Connection.ELICIT_COMPLETE_METHOD then
    self:_on_elicitation_complete(message.params or {})
  elseif message.method == Connection.CANCEL_METHOD then
    self:_on_cancel(message.params or {})
  elseif message.method == 'session/update' then
    local params = message.params or {}
    local listener = self._listeners[params.sessionId]

    if listener then
      self:_deliver(listener, params.update or {}, params.sessionId)
    elseif params.sessionId and not self._detached[params.sessionId] then
      local early = self._early[params.sessionId] or {}
      early[#early + 1] = params.update or {}
      self._early[params.sessionId] = early
    end
  end
end

Connection.ELICIT_METHOD = 'elicitation/create'

Connection.ELICIT_COMPLETE_METHOD = 'elicitation/complete'

Connection.CANCEL_METHOD = '$/cancel_request'

function Connection:_elicitation_reply(value)
  return translate.elicitation_response(elicitation.answer_of(value))
end

function Connection:_reply(message, ok, result)
  self._incoming[message.id] = nil

  if self.closed then return end

  if ok then
    self.transport:send(jsonrpc.result(message.id, result))
  else
    self.transport:send(jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, tostring(result)))
  end
end

function Connection:_refuse(message)
  if message.method == Connection.ELICIT_METHOD then
    return self:_reply(message, true, self:_elicitation_reply(elicitation.decline()))
  end

  self.transport:send(
    jsonrpc.error(message.id, jsonrpc.METHOD_NOT_FOUND, 'not supported by the Neovim client: ' .. message.method)
  )
end

function Connection:_settle(message, ok, value, shape, session_id)
  if ok and async.is_awaitable(value) then
    self._incoming[message.id] = { future = value, session_id = session_id }
    async.detach(function()
      local result, err = async.await(value)
      self:_reply(message, not err, err or shape(result))
    end)
    async.drain()
    return
  end

  self:_reply(message, ok, ok and shape(value) or value)
end

local CLIENT_REQUESTS = {
  ['fs/read_text_file'] = '_read_text_file',
  ['fs/write_text_file'] = '_write_text_file',
  ['terminal/create'] = '_terminal_create',
  ['terminal/output'] = '_terminal_output',
  ['terminal/wait_for_exit'] = '_terminal_wait',
  ['terminal/kill'] = '_terminal_kill',
  ['terminal/release'] = '_terminal_release',
}

function Connection:_read_text_file(params)
  return files.read(params, self.dir)
end

function Connection:_write_text_file(params)
  return files.write(params, self.dir)
end

function Connection:_terminal_create(params, session_id)
  local id = self._terminal_manager:create(params, function(terminal_id, change)
    change.id = terminal_id
    self:_notify_terminal(session_id, change)
  end)

  if session_id then
    self._session_terminals[session_id] = self._session_terminals[session_id] or {}
    self._session_terminals[session_id][id] = true
  end

  self:_notify_terminal(session_id, self._terminal_manager:info(id))

  return { terminalId = id }
end

function Connection:_terminal_output(params)
  return self._terminal_manager:output(params.terminalId)
end

function Connection:_terminal_wait(params)
  return self._terminal_manager:wait(params.terminalId)
end

function Connection:_terminal_kill(params)
  return self._terminal_manager:kill(params.terminalId)
end

function Connection:_terminal_release(params)
  local id = params.terminalId
  self._terminals[id] = nil
  for _, owned in pairs(self._session_terminals) do
    owned[id] = nil
  end
  return self._terminal_manager:release(id)
end

function Connection:_on_request(message)
  local params = message.params or {}
  local request = self._pending[params.requestId]
  local session_id = params.sessionId or (request and request.session_id)
  local listener = session_id and self._listeners[session_id]
  local client_request = CLIENT_REQUESTS[message.method] and self[CLIENT_REQUESTS[message.method]]

  if client_request then
    local ok, result = pcall(client_request, self, params, session_id)

    return self:_settle(message, ok, result, function(value)
      return value
    end, session_id)
  end

  if message.method == Connection.ELICIT_METHOD then return self:_elicit(message, params, session_id, listener) end

  if message.method ~= Connection.PERMISSION_METHOD then return self:_refuse(message) end
  if not (listener and listener.permission) then
    return self:_reply(message, true, { outcome = { outcome = 'cancelled' } })
  end

  local tool_id = type(params.toolCall) == 'table' and params.toolCall.toolCallId or nil
  local fallback = session_id and tool_id and self._tool_inputs[session_id] and self._tool_inputs[session_id][tool_id]
  local prompt = translate.permission_request(params, fallback and fallback.raw_input, fallback)
  if #prompt.choices == 0 then return self:_reply(message, true, { outcome = { outcome = 'cancelled' } }) end

  local ok, result = pcall(listener.permission, prompt)

  self:_settle(message, ok, result, function(kind)
    return { outcome = Connection.permission_outcome(params.options, kind) }
  end, session_id)
end

function Connection:_elicit(message, params, session_id, listener)
  if session_id and not listener and not self._detached[session_id] then
    local asks = self._early_asks[session_id] or {}

    asks[#asks + 1] = message
    self._early_asks[session_id] = asks
    return
  end

  if not (listener and listener.elicitation) then return self:_refuse(message) end

  local request, why = translate.elicitation_request(params)

  if not request then
    console.warn('Agent: declined a question from the agent: ' .. why)
    return self:_refuse(message)
  end

  if request.id then self._elicitations[request.id] = listener end

  local ok, result = pcall(listener.elicitation, request)

  self:_settle(message, ok, result, function(value)
    return self:_elicitation_reply(value)
  end, session_id)
end

function Connection:_on_elicitation_complete(params)
  local id = params.elicitationId
  local listener = id and self._elicitations[id]

  if not listener then return end

  self._elicitations[id] = nil

  if listener.elicitation_complete then listener.elicitation_complete(id) end
end

function Connection:_on_cancel(params)
  local id = params.requestId
  local pending = id ~= nil and self._incoming[id]

  if pending then
    if pending.future and pending.future.cancel then pending.future.cancel() end
    return
  end

  for session_id, asks in pairs(self._early_asks) do
    for i, message in ipairs(asks) do
      if message.id == id then
        table.remove(asks, i)
        if #asks == 0 then self._early_asks[session_id] = nil end
        return self:_reply(message, true, self:_elicitation_reply(elicitation.cancel()))
      end
    end
  end
end

Connection.DECISION = permission.DECISION

Connection.STOP_REASON = require('agent_ui.types.events').STOP_REASON

function Connection.permission_outcome(options, value)
  if value == nil then return { outcome = 'cancelled' } end

  local decision = permission.decision(value)
  local kind = decision.kind

  if kind == Connection.DECISION.cancelled then return { outcome = 'cancelled' } end

  local chosen
  for _, option in ipairs(options or {}) do
    if
      type(option) == 'table'
      and option.kind == kind
      and (not decision.option or option.optionId == decision.option)
    then
      if chosen or type(option.optionId) ~= 'string' then return { outcome = 'cancelled' } end
      chosen = option.optionId
    end
  end

  if not chosen then return { outcome = 'cancelled' } end

  return { outcome = 'selected', optionId = chosen }
end

function Connection:_failure(err)
  local text = type(err.message) == 'string' and err.message or object.inspect(err)
  local auth = err.code == Connection.AUTH_REQUIRED or text:lower():find('authentication required', 1, true)

  if not auth then return text end

  local steps = {}

  for _, method in ipairs(self.auth_methods or {}) do
    if type(method) == 'table' then steps[#steps + 1] = method.description or method.name or method.id end
  end

  if #steps == 0 and self.login then steps[1] = self.login end

  local agent = type(self.info) == 'table' and (self.info.title or self.info.name) or 'the agent'

  if #steps == 0 then return string.format('%s needs you to sign in: %s', agent, text) end

  return string.format('%s needs you to sign in: %s, then send again (%s)', agent, table.concat(steps, '; or '), text)
end

function Connection:initialize()
  local result, err = async.await(self:request('initialize', {
    protocolVersion = Connection.PROTOCOL_VERSION,
    clientInfo = Connection.CLIENT_INFO,
    clientCapabilities = {
      fs = { readTextFile = true, writeTextFile = true },
      terminal = true,
      subagents = json.empty_object(),
      elicitation = { form = json.empty_object(), url = json.empty_object() },
      _meta = wire.CLIENT_META,
    },
  }))

  if err then return nil, err end

  self.agent_capabilities = (result and result.agentCapabilities) or {}
  self.info = result and result.agentInfo
  self.auth_methods = type(result) == 'table' and result.authMethods or {}
  self.extensions = type(result) == 'table' and type(result._meta) == 'table' and result._meta or {}

  local version = type(result) == 'table' and result.protocolVersion

  if version and version ~= Connection.PROTOCOL_VERSION then
    console.warn(
      string.format(
        'Agent: the agent speaks ACP version %s; this client speaks %d',
        tostring(version),
        Connection.PROTOCOL_VERSION
      )
    )
  end

  return result
end

function Connection:session_params(opts)
  local params = { cwd = opts.cwd, mcpServers = opts.mcp_servers or {} }

  if opts.system_prompt and self:supports('systemPrompt') then
    params.systemPrompt = { mode = 'append', content = { { type = 'text', text = opts.system_prompt } } }
  end

  if type(opts.meta) == 'table' and next(opts.meta) ~= nil then params._meta = object.deep_copy(opts.meta) end

  return params
end

function Connection:authenticate(method_id)
  return async.await(self:request('authenticate', { methodId = method_id }))
end

function Connection:logout()
  return async.await(self:request('logout', {}))
end

function Connection:_track_model_option(session_id, options)
  if not session_id or type(options) ~= 'table' or #options == 0 then return end

  for _, option in ipairs(options) do
    if type(option) == 'table' and option.category == 'model' and type(option.id) == 'string' then
      self._model_options[session_id] = option.id
      return
    end
  end

  self._model_options[session_id] = false
end

function Connection:new_session(opts)
  local result, err = async.await(self:request('session/new', self:session_params(opts)))

  if err then return nil, err end

  local opened = acp_config.opened(result)
  self:_track_model_option(opened.id, opened.options)

  return opened
end

function Connection:can_load()
  return self.agent_capabilities.loadSession == true
end

function Connection:can_continue_paused_turn()
  local meta = self.agent_capabilities._meta

  return type(meta) == 'table' and meta[paused_turn.CAPABILITY] == true
end

function Connection:load_session(session_id, opts)
  if not self:can_load() then return nil, 'this agent cannot load stored sessions' end

  local params = self:session_params(opts)
  params.sessionId = session_id
  if self:can_continue_paused_turn() then
    params._meta = params._meta or {}
    params._meta[paused_turn.CLIENT_CONTINUES] = true
  end

  local result, err = async.await(self:request('session/load', params))

  if err then return nil, err end

  local opened = acp_config.opened(result)
  self:_track_model_option(session_id, opened.options)

  return opened
end

function Connection:can_resume()
  return self:supports('resume')
end

function Connection:resume_session(session_id, opts)
  if not self:can_resume() then return nil, 'this agent cannot resume sessions' end

  local params = self:session_params(opts)

  params.sessionId = session_id

  local result, err = async.await(self:request('session/resume', params))

  if err then return nil, err end

  local opened = acp_config.opened(result)
  self:_track_model_option(session_id, opened.options)

  return opened
end

function Connection:list_sessions(cwd)
  local sessions, cursor, seen_cursors, seen_sessions = {}, nil, {}, {}

  repeat
    local result, err = async.await(self:request('session/list', { cwd = cwd, cursor = cursor }))

    if err then return nil, err end

    result = result or {}
    local page = result.sessions or {}

    for _, entry in ipairs(page) do
      local id = type(entry) == 'table' and entry.sessionId

      if type(id) == 'string' and not seen_sessions[id] then
        seen_sessions[id] = true
        sessions[#sessions + 1] = acp_config.stored(entry)
      end
    end

    seen_cursors[cursor or ''] = true
    cursor = result.nextCursor

    if #page == 0 or (cursor and seen_cursors[cursor]) then cursor = nil end
  until not cursor

  return sessions
end

function Connection.fork_point(message_id)
  return { jetbrains = { air = { fork = { version = 1, messageId = message_id } } } }
end

function Connection:can_fork()
  return self:supports('fork')
end

function Connection:fork_session(session_id, opts)
  if not self:can_fork() then return nil, 'this agent cannot fork sessions' end

  local params = self:session_params(opts)

  params.sessionId = session_id

  if opts.message_id and self.fork_at_message then
    params._meta = params._meta or {}
    params._meta.jetbrains = Connection.fork_point(opts.message_id).jetbrains
  end

  local result, err = async.await(self:request('session/fork', params))

  if err then return nil, err end

  local opened = acp_config.opened(result)
  self:_track_model_option(opened.id, opened.options)

  return opened
end

function Connection:_clear_incoming(session_id)
  for id, entry in pairs(self._incoming) do
    if entry.session_id == session_id and not entry.future.done then self._incoming[id] = nil end
  end
end

function Connection:prompt(session_id, prompt)
  local blocks = translate.prompt(prompt, self:prompt_capabilities())
  local result, err = async.await(self:request('session/prompt', { sessionId = session_id, prompt = blocks }))
  self:_clear_incoming(session_id)

  if err then return nil, err end

  return type(result) == 'table' and result.stopReason or nil
end

function Connection:continue_paused_turn(session_id)
  if not self:can_continue_paused_turn() then return nil, 'this agent cannot continue paused turns' end

  local result, err = async.await(self:request(paused_turn.METHOD, { sessionId = session_id }))
  self:_clear_incoming(session_id)

  if err then return nil, err end

  return type(result) == 'table' and result.stopReason or nil
end

function Connection:set_config(session_id, config_id, value)
  return async.await(self:request('session/set_config_option', {
    sessionId = session_id,
    configId = config_id,
    value = value,
  }))
end

function Connection:set_model(session_id, model_id)
  return async.await(self:request('session/set_model', { sessionId = session_id, modelId = model_id }))
end

function Connection:set_mode(session_id, mode_id)
  return async.await(self:request('session/set_mode', { sessionId = session_id, modeId = mode_id }))
end

function Connection:set_option(session_id, option_id, value)
  if option_id == acp_config.MODES then
    local _, err = self:set_mode(session_id, value)

    return nil, err
  end

  local result, err = self:set_config(session_id, option_id, value)

  if err then return nil, err end

  local options = type(result) == 'table' and acp_config.options(result.configOptions) or {}
  self:_track_model_option(session_id, options)

  return #options > 0 and options or nil
end

function Connection:use_model(session_id, model)
  local option_id = self._model_options[session_id]
  if type(option_id) == 'string' then
    local options, err = self:set_option(session_id, option_id, model)
    if not err then return options end

    return nil, string.format('could not use model %s: %s', model, tostring(err))
  end

  if option_id == nil then
    local options, err = self:set_option(session_id, 'model', model)
    if not err then return options end
  end

  local result, why = self:set_model(session_id, model)
  if why then return nil, string.format('could not use model %s: %s', model, tostring(why)) end

  local options = type(result) == 'table' and acp_config.options(result.configOptions) or {}
  self:_track_model_option(session_id, options)

  return #options > 0 and options or nil
end

function Connection:cancel(session_id)
  local pending, started = false, false
  for id, entry in pairs(self._incoming) do
    if entry.session_id == session_id then self._incoming[id] = nil end
  end

  for id, request in pairs(self._pending) do
    if Connection.TURN_METHODS[request.method] and request.session_id == session_id then
      pending = true
      if not request.timer then
        started = true
        self:_expire(id, self.CANCEL_GRACE_MS, 'the agent did not stop after cancel')
      end
    end
  end

  if not pending or started then self:notify('session/cancel', { sessionId = session_id }) end
end

Connection.STEER_METHOD = '_session/steering'

function Connection:steering()
  local steering = (self.extensions or {}).steering

  return type(steering) == 'table' and steering.supported == true
end

Connection.STEER_FALLBACK = 'promptRequired'

function Connection:steer(session_id, prompt)
  local result, err = async.await(self:request(Connection.STEER_METHOD, {
    sessionId = session_id,
    prompt = translate.prompt(prompt, self:prompt_capabilities()),
    _meta = { steering = { idleBehavior = Connection.STEER_FALLBACK } },
  }))

  if err then return nil, err end

  return not (type(result) == 'table' and result.outcome == Connection.STEER_FALLBACK)
end

function Connection:supports(capability)
  return type((self.agent_capabilities.sessionCapabilities or {})[capability]) == 'table'
end

function Connection:close_session(session_id)
  self:detach(session_id)

  if self:supports('close') then async.await(self:request('session/close', { sessionId = session_id })) end
end

function Connection:delete_session(session_id)
  self:detach(session_id)

  if not self:supports('delete') then return nil, 'this agent cannot delete sessions' end

  return async.await(self:request('session/delete', { sessionId = session_id }))
end

function Connection:close()
  if self.closed then return end
  self:_closed(nil, 'agent connection closed')
  self.transport:close()
end

return Connection
