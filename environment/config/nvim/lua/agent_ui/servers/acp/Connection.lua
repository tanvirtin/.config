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
local SessionChannel = require('agent_ui.servers.acp.SessionChannel')

local Connection = Object:extend()

Connection.PROTOCOL_VERSION = 1

Connection.CLIENT_INFO = { name = 'agent_ui', title = 'Neovim agent_ui', version = '0.1.0' }

Connection.AUTH_REQUIRED = jsonrpc.AUTH_REQUIRED
Connection.PERMISSION_METHOD = 'session/request_permission'
Connection.ELICIT_METHOD = 'elicitation/create'
Connection.ELICIT_COMPLETE_METHOD = 'elicitation/complete'
Connection.CANCEL_METHOD = '$/cancel_request'
Connection.STEER_METHOD = '_session/steering'
Connection.STEER_FALLBACK = 'promptRequired'
Connection.DECISION = permission.DECISION
Connection.STOP_REASON = require('agent_ui.types.events').STOP_REASON

Connection.REQUEST_TIMEOUT_MS = 30000
Connection.CANCEL_GRACE_MS = 10000
Connection.TURN_METHODS = {
  ['session/prompt'] = true,
  [paused_turn.METHOD] = true,
}

function Connection.exit_reason(out)
  if out and out.signal and out.signal ~= 0 then return 'agent was killed by signal ' .. out.signal end

  return 'agent exited' .. (out and out.code and (' with code ' .. out.code) or '')
end

function Connection.fork_point(message_id)
  return { jetbrains = { air = { fork = { version = 1, messageId = message_id } } } }
end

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

function Connection:_get_channel(session_id)
  if not session_id then return nil end

  local channel = self._channels[session_id]
  if not channel then
    channel = SessionChannel(session_id)
    self._channels[session_id] = channel
  end

  return channel
end

function Connection:supports(capability)
  return type((self.agent_capabilities.sessionCapabilities or {})[capability]) == 'table'
end

function Connection:can_load()
  return self.agent_capabilities.loadSession == true
end

function Connection:can_resume()
  return self:supports('resume')
end

function Connection:can_fork()
  return self:supports('fork')
end

function Connection:can_continue_paused_turn()
  local meta = self.agent_capabilities._meta

  return type(meta) == 'table' and meta[paused_turn.CAPABILITY] == true
end

function Connection:steering()
  local steering = (self.extensions or {}).steering

  return type(steering) == 'table' and steering.supported == true
end

function Connection:prompt_capabilities()
  return self.agent_capabilities.promptCapabilities or {}
end

function Connection:capabilities()
  local prompt = self:prompt_capabilities()

  return capabilities.new({
    load = self:can_load(),
    resume = self:can_resume(),
    fork = self:can_fork(),
    fork_at_message = self:can_fork() and self.fork_at_message == true,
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

  local channels = self._channels
  self._channels = {}
  self._incoming = {}
  self._terminal_manager:close()

  for id in pairs(self._pending) do
    self:_forget(id):set_exception(reason)
  end

  for _, channel in pairs(channels) do
    local listener = channel.listener
    channel:detach()
    if listener and listener.close then listener.close(reason) end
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

function Connection:_elicitation_reply(value)
  return translate.elicitation_response(elicitation.answer_of(value))
end

function Connection:_reply(message, ok, result, session_id)
  local entry = self._incoming[message.id]
  if entry then
    if entry.replied then return end
    entry.replied = true
    self._incoming[message.id] = nil
  end
  local channel = session_id and self._channels[session_id]
  if channel then channel:clear_incoming(message.id) end

  if self.closed then return end

  if ok then
    self.transport:send(jsonrpc.result(message.id, result))
  else
    self.transport:send(jsonrpc.error(message.id, jsonrpc.INTERNAL_ERROR, tostring(result)))
  end
end

function Connection:_refuse(message, session_id)
  if message.method == Connection.ELICIT_METHOD then
    return self:_reply(message, true, self:_elicitation_reply(elicitation.decline()), session_id)
  end

  if self.closed then return end

  self.transport:send(
    jsonrpc.error(message.id, jsonrpc.METHOD_NOT_FOUND, 'not supported by the Neovim client: ' .. message.method)
  )
end

function Connection:_cancel_incoming_entry(entry)
  if entry.replied then return end

  if entry.future and entry.future.cancel then pcall(entry.future.cancel) end
  if entry.replied or self.closed then return end

  entry.replied = true
  self._incoming[entry.message.id] = nil

  if entry.cancel_reply then
    self.transport:send(jsonrpc.result(entry.message.id, entry.cancel_reply()))
  else
    self.transport:send(jsonrpc.error(entry.message.id, jsonrpc.INTERNAL_ERROR, 'session detached'))
  end
end

function Connection:_settle(message, ok, value, shape, session_id, cancel_reply)
  if ok and async.is_awaitable(value) then
    local entry = {
      message = message,
      future = value,
      session_id = session_id,
      cancel_reply = cancel_reply,
      replied = false,
    }
    self._incoming[message.id] = entry
    local channel = session_id and self:_get_channel(session_id)
    if channel then channel:track_incoming(message.id, entry) end

    async.detach(function()
      local result, err = async.await(value)
      if entry.replied then return end
      self:_reply(message, not err, err or shape(result), session_id)
    end)
    async.drain()
    return
  end

  self:_reply(message, ok, ok and shape(value) or value, session_id)
end

function Connection:_terminal_event(channel, record)
  if self.closed or not channel or not record then return end

  local tool_id = channel:find_terminal_tool(record.id) or self._terminal_manager:get_tool_call_id(record.id)
  if not tool_id then return end

  local delegate = channel.listener
  if not (delegate and delegate.event) then return end

  local event = updates.terminal_event(record, { [record.id] = tool_id })
  if event then delegate.event(event) end
end

function Connection:_notify_terminal(session_id, record)
  self:_terminal_event(session_id and self._channels[session_id], record)
end

function Connection:_deliver(channel, update)
  channel:track_tool(update)

  local unlinked = {}
  for _, id in ipairs(wire.references(update and update.content)) do
    if not channel:find_terminal_tool(id) then unlinked[#unlinked + 1] = id end
  end

  for terminal_id, tool_call_id in pairs(updates.collect_terminal_links(update)) do
    channel:bind_terminal(terminal_id, tool_call_id)
    self._terminal_manager:bind_tool(terminal_id, tool_call_id)
  end

  local event = updates.from_update(update, channel.terminal_links)
  if event then
    if event.kind == updates.KIND.config then
      event.options = channel:track_options(event.options, false)
    elseif event.kind == updates.KIND.mode then
      channel:update_legacy_mode(event.id)
    end
    if channel.listener and channel.listener.event then channel.listener.event(event) end
  end

  for _, id in ipairs(unlinked) do
    if channel:find_terminal_tool(id) then self:_terminal_event(channel, self._terminal_manager:snapshot(id)) end
  end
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
  end, session_id)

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

function Connection:_terminal_release(params, session_id)
  local id = params.terminalId
  if session_id and self._channels[session_id] then
    self._channels[session_id]:unbind_terminal(id)
  else
    for _, channel in pairs(self._channels) do
      channel:unbind_terminal(id)
    end
  end
  return self._terminal_manager:release(id)
end

function Connection:_elicit(message, params, session_id, channel)
  if channel and channel:is_buffering() then
    channel:enqueue_request(message)
    return
  end

  local listener = channel and channel.listener
  if not (listener and listener.elicitation) then return self:_refuse(message, session_id) end

  local request, why = translate.elicitation_request(params)

  if not request then
    console.warn('Agent: declined a question from the agent: ' .. why)
    return self:_refuse(message, session_id)
  end

  channel:track_elicitation(request.id)

  local ok, result = pcall(listener.elicitation, request)

  self:_settle(
    message,
    ok,
    result,
    function(value)
      return self:_elicitation_reply(value)
    end,
    session_id,
    function()
      return self:_elicitation_reply(elicitation.decline())
    end
  )
end

function Connection:_on_request(message)
  local params = message.params or {}
  local request = self._pending[params.requestId]
  local session_id = params.sessionId or (request and request.session_id)
  local channel = session_id and self:_get_channel(session_id)
  local listener = channel and channel.listener
  local client_request = CLIENT_REQUESTS[message.method] and self[CLIENT_REQUESTS[message.method]]

  if client_request then
    local ok, result = pcall(client_request, self, params, session_id)

    return self:_settle(message, ok, result, function(value)
      return value
    end, session_id)
  end

  if message.method == Connection.ELICIT_METHOD then return self:_elicit(message, params, session_id, channel) end

  if message.method ~= Connection.PERMISSION_METHOD then return self:_refuse(message, session_id) end
  if not (listener and listener.permission) then
    return self:_reply(message, true, { outcome = { outcome = 'cancelled' } }, session_id)
  end

  local tool_id = type(params.toolCall) == 'table' and params.toolCall.toolCallId or nil
  local fallback = channel and channel:find_tool(tool_id)
  local prompt = translate.permission_request(params, fallback and fallback.raw_input, fallback)
  if #prompt.choices == 0 then
    return self:_reply(message, true, { outcome = { outcome = 'cancelled' } }, session_id)
  end

  local ok, result = pcall(listener.permission, prompt)

  self:_settle(
    message,
    ok,
    result,
    function(kind)
      return { outcome = Connection.permission_outcome(params.options, kind) }
    end,
    session_id,
    function()
      return { outcome = { outcome = 'cancelled' } }
    end
  )
end

function Connection:_on_elicitation_complete(params)
  local id = params.elicitationId
  if not id then return end

  for _, channel in pairs(self._channels) do
    if channel:consume_elicitation(id) then
      local listener = channel.listener
      if listener and listener.elicitation_complete then listener.elicitation_complete(id) end
      return
    end
  end
end

function Connection:_on_cancel(params)
  local id = params.requestId
  local pending = id ~= nil and self._incoming[id]

  if pending then
    if pending.future and pending.future.cancel then pending.future.cancel() end
    return
  end

  for session_id, channel in pairs(self._channels) do
    local early = channel:take_early_request(id)
    if early then return self:_reply(early, true, self:_elicitation_reply(elicitation.cancel()), session_id) end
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
    local session_id = params.sessionId
    local channel = session_id and self:_get_channel(session_id)

    if channel and channel.listener then
      self:_deliver(channel, params.update or {})
    elseif channel then
      channel:enqueue_update(params.update or {})
    end
  end
end

function Connection:constructor(transport, dir)
  local conn = {
    transport = transport,
    dir = dir,
    _next_id = 0,
    _pending = {},
    _channels = {},
    _incoming = {},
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

function Connection:attach(session_id, delegate)
  local channel = self:_get_channel(session_id)
  local buffered = channel:attach(delegate)
  local early_updates, early_requests = buffered.updates, buffered.requests

  for _, update in ipairs(early_updates) do
    self:_deliver(channel, update)
  end

  for _, message in ipairs(early_requests) do
    self:_on_request(message)
  end
end

function Connection:detach(session_id)
  local channel = self:_get_channel(session_id)
  local requests_result = channel:detach()
  local early_requests, open_incoming = requests_result.requests, requests_result.incoming

  for _, message in ipairs(early_requests) do
    self:_refuse(message, session_id)
  end

  for _, entry in pairs(open_incoming) do
    self:_cancel_incoming_entry(entry)
  end

  self._terminal_manager:release_for_session(session_id)

  for id, request in pairs(self._pending) do
    if Connection.TURN_METHODS[request.method] and request.session_id == session_id then
      self:_forget(id):set_exception('session detached during prompt')
    end
  end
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

function Connection:_open_channel(session_id, result)
  local opened = acp_config.opened(result)
  local id = session_id or opened.id
  if id then
    local channel = self:_get_channel(id)
    opened.options = channel:track_options(opened.options, acp_config.has_legacy_modes(result))
  end

  return opened
end

function Connection:new_session(opts)
  local result, err = async.await(self:request('session/new', self:session_params(opts)))

  if err then return nil, err end

  return self:_open_channel(nil, result)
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

  return self:_open_channel(session_id, result)
end

function Connection:resume_session(session_id, opts)
  if not self:can_resume() then return nil, 'this agent cannot resume sessions' end

  local params = self:session_params(opts)
  params.sessionId = session_id

  local result, err = async.await(self:request('session/resume', params))

  if err then return nil, err end

  return self:_open_channel(session_id, result)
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

  return self:_open_channel(nil, result)
end

function Connection:_finish_turn_state(session_id)
  local channel = self._channels[session_id]
  if not channel then return end

  for rpc_id, entry in pairs(channel.incoming) do
    if not entry.future or not entry.future.done then
      self._incoming[rpc_id] = nil
      channel:clear_incoming(rpc_id)
    end
  end
  channel:clear_tools()
end

function Connection:prompt(session_id, prompt)
  local blocks = translate.prompt(prompt, self:prompt_capabilities())
  local result, err = async.await(self:request('session/prompt', { sessionId = session_id, prompt = blocks }))
  self:_finish_turn_state(session_id)

  if err then return nil, err end

  return type(result) == 'table' and result.stopReason or nil
end

function Connection:continue_paused_turn(session_id)
  if not self:can_continue_paused_turn() then return nil, 'this agent cannot continue paused turns' end

  local result, err = async.await(self:request(paused_turn.METHOD, { sessionId = session_id }))
  self:_finish_turn_state(session_id)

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
  local channel = self._channels[session_id]
  if channel and channel:is_legacy_mode(option_id) then
    local _, err = self:set_mode(session_id, value)
    if not err then channel:update_legacy_mode(value) end

    return nil, err
  end

  local result, err = self:set_config(session_id, option_id, value)

  if err then return nil, err end

  local options = type(result) == 'table' and acp_config.options(result.configOptions) or {}
  if channel and #options > 0 then options = channel:track_options(options, false) end

  return #options > 0 and options or nil
end

function Connection:use_model(session_id, model)
  local channel = self._channels[session_id]
  local option_id = channel and channel.model_option_id or nil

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
  if channel and #options > 0 then options = channel:track_options(options, false) end

  return #options > 0 and options or nil
end

function Connection:cancel(session_id)
  local pending, started = false, false
  local channel = self._channels[session_id]
  if channel then
    for rpc_id in pairs(channel.incoming) do
      self._incoming[rpc_id] = nil
      channel:clear_incoming(rpc_id)
    end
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

function Connection:steer(session_id, prompt)
  local result, err = async.await(self:request(Connection.STEER_METHOD, {
    sessionId = session_id,
    prompt = translate.prompt(prompt, self:prompt_capabilities()),
    _meta = { steering = { idleBehavior = Connection.STEER_FALLBACK } },
  }))

  if err then return nil, err end

  return not (type(result) == 'table' and result.outcome == Connection.STEER_FALLBACK)
end

function Connection:close_session(session_id)
  self:detach(session_id)
  self._channels[session_id] = nil

  if self:supports('close') then async.await(self:request('session/close', { sessionId = session_id })) end
end

function Connection:delete_session(session_id)
  self:detach(session_id)
  self._channels[session_id] = nil

  if not self:supports('delete') then return nil, 'this agent cannot delete sessions' end

  return async.await(self:request('session/delete', { sessionId = session_id }))
end

function Connection:close()
  if self.closed then return end
  self:_closed(nil, 'agent connection closed')
  self.transport:close()
end

return Connection
