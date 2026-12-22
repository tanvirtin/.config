local json = require('core.utils.json')
local object = require('core.utils.object')
local fs = require('core.system.fs')
local async = require('core.async')
local Agent = require('agent.Agent')
local errors = require('agent.errors')
local outputs = require('agent.output')
local pause = require('agent.run.pause')
local store = require('agent.store')
local Object = require('core.Object')
local TextBatch = require('core.TextBatch')
local suspend = require('agent.suspend')
local jsonrpc = require('acp.jsonrpc')
local list = require('core.utils.list')
local paused_turn = require('acp.paused_turn')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local Acp = Object:extend()
local SESSION_LIST_CACHE_SIZE = 8

math.randomseed(os.time() + tonumber(tostring({}):match('0x(%x+)') or '0', 16))

function Acp:_extract_prompt_text(blocks)
  if not list.is_list(blocks) or #blocks == 0 then return nil end

  local parts = {}

  for _, block in ipairs(blocks) do
    if type(block) ~= 'table' or block.type ~= 'text' or type(block.text) ~= 'string' then return nil end

    parts[#parts + 1] = block.text
  end

  return table.concat(parts, '\n')
end

function Acp:constructor(options)
  return {
    send = options.send,
    model = options.model,
    sessions = {},
    permissions = {},
    tools = options.tools,
    system_prompt = options.system_prompt,
    next_permission = 0,
    next_listing = 0,
    listings = {},
    initialized = false,
  }
end

function Acp:_send_update(session_id, update)
  self.send(jsonrpc.notification('session/update', { sessionId = session_id, update = update }))
end

function Acp:_update(session_id, update)
  local session = self.sessions[session_id]
  if session and session.turn then session.turn.text:flush() end

  self:_send_update(session_id, update)
end

function Acp:_send_request_updates(session_id, turn, request)
  turn.blocks, turn.next_block = {}, 0

  for _, block in ipairs(request.blocks) do
    if not turn.initial_request or block.block_kind ~= 'prompt' then
      local update = turn.encoder:encode_block(block)
      if update then self:_update(session_id, update) end
    end
  end

  turn.initial_request = false
end

function Acp:_drain_stream(session_id, turn)
  while turn.blocks[turn.next_block] do
    local entry = turn.blocks[turn.next_block]
    local update = entry.update

    if entry.parts then
      if #entry.parts > 0 then
        local text = table.concat(entry.parts)
        entry.parts = {}
        if turn.chunk_kind ~= entry.chunk_kind then
          turn.text:flush()
          turn.chunk_kind = entry.chunk_kind
        end
        turn.text:push(text)
      end
    elseif update and entry.complete then
      self:_update(session_id, update)
    end

    if not entry.complete then return end

    turn.blocks[turn.next_block] = nil
    turn.next_block = turn.next_block + 1
  end
end

function Acp:_handle_stream_event(session_id, turn, event)
  if turn.cancelled or event.index == nil then return end

  local index = event.index
  local kind = event.event_kind
  if kind == 'block_started' then
    local block = event.block
    local block_kind = block.block_kind
    local chunk_kind = turn.encoder:get_text_chunk_kind(block_kind)
    turn.blocks[index] = {
      chunk_kind = chunk_kind,
      parts = chunk_kind and (block.content ~= '' and { block.content } or {}) or nil,
      complete = not chunk_kind and block_kind ~= 'tool-call',
    }
  elseif turn.blocks[index] then
    local entry = turn.blocks[index]
    if kind == 'block_ended' then
      if not entry.parts then entry.update = turn.encoder:encode_block(event.block) end
      entry.complete = true
    elseif kind == 'block_updated' and entry.parts and event.delta.content_delta then
      entry.parts[#entry.parts + 1] = event.delta.content_delta
    end
  end

  self:_drain_stream(session_id, turn)
end

function Acp:_capture_message(session_id, turn, message, history)
  if turn.discard then return end

  turn.history = history
  if turn.cancelled then return end

  if message.kind == 'request' then
    self:_send_request_updates(session_id, turn, message)
  elseif turn.stream then
    if message.state == 'interrupted' then turn.stream:finish() end
    turn.stream = nil
  end
end

function Acp:_request_permission(session_id, tool_call_id, tool)
  tool.toolCallId = tool_call_id
  tool.kind = 'execute'
  tool.status = 'pending'

  return suspend.wait(function(done)
    self.next_permission = self.next_permission + 1
    local id = 'permission-' .. self.next_permission

    self.permissions[id] = done
    self.send(jsonrpc.request(id, 'session/request_permission', {
      sessionId = session_id,
      toolCall = tool,
      options = {
        { optionId = 'allow', name = 'Allow once', kind = 'allow_once' },
        { optionId = 'reject', name = 'Reject', kind = 'reject_once' },
      },
    }))

    return {
      close = function(_, closed)
        if self.permissions[id] then
          self.permissions[id] = nil
          self.send(jsonrpc.notification('$/cancel_request', { requestId = id }))
        end

        closed()
      end,
    }
  end)
end

function Acp:_initialize(id, params)
  if type(params.protocolVersion) ~= 'number' or params.protocolVersion < 1 then
    return self.send(jsonrpc.error(id, -32602, 'Unsupported protocol version'))
  end

  self.initialized = true
  self.send(jsonrpc.result(id, {
    protocolVersion = 1,
    agentCapabilities = {
      _meta = { [paused_turn.CAPABILITY] = true },
      loadSession = true,
      sessionCapabilities = {
        close = json.empty_object(),
        list = json.empty_object(),
        delete = json.empty_object(),
      },
    },
  }))
end

function Acp:_generate_session_id()
  local session_id

  repeat
    session_id = string.format('tin-%x-%06x', os.time(), math.random(0, 0xffffff))
  until not self.sessions[session_id] and not store.has_session(session_id)

  return session_id
end

function Acp:_open(id, params)
  local cwd = params.cwd
  local mcp = params.mcpServers or {}

  if type(cwd) ~= 'string' or cwd:sub(1, 1) ~= '/' or not fs.is_dir(cwd) then
    return self.send(jsonrpc.error(id, -32602, 'cwd must be an absolute directory'))
  end

  if not list.is_list(mcp) or #mcp > 0 then
    return self.send(jsonrpc.error(id, -32602, 'MCP servers are unsupported'))
  end

  local model, err = self.model()

  if not model then return self.send(jsonrpc.error(id, -32000, err)) end

  return { model = model, cwd = cwd, history = {}, stored = false, persisted_history_length = 0 }
end

function Acp:_create_session(id, params)
  local session = self:_open(id, params)

  if not session then return end

  local session_id = self:_generate_session_id()

  self.sessions[session_id] = session
  self.send(jsonrpc.result(id, { sessionId = session_id }))
end

function Acp:_persist(session_id, session, paused)
  local now = os.time()

  if not session.stored then
    local created, err =
      store.create_session(session_id, { cwd = session.cwd, created_at = now, updated_at = now, schema = 1 })
    if not created then return nil, err end

    session.stored = true
  end

  local saved, err
  if paused then
    saved, err = store.save_pause(session_id, paused, session.persisted_history_length)
  else
    saved, err = store.append_history(session_id, session.history, session.persisted_history_length)
  end
  if not saved then return nil, err end

  if paused then session.history = paused.history end
  session.persisted_history_length = #session.history
  session.title = session.title or store.find_title(session.history)

  return store.update_session_meta(session_id, { updated_at = now, title = session.title })
end

function Acp:_get_session_page(cwd, cursor)
  local listing_id, offset
  if type(cursor) == 'string' then
    listing_id, offset = cursor:match('^(%d+):(%d+)$')
  end

  if cursor ~= nil then
    local listing = self.listings[tonumber(listing_id)]
    if not listing or listing.cwd ~= cwd then return nil end

    local entries, next_offset = store.slice_sessions(listing.entries, offset)
    return entries, next_offset and (listing_id .. ':' .. next_offset) or nil
  end

  local listing = store.collect_sessions(cwd)
  local entries, next_offset = store.slice_sessions(listing)
  if not next_offset then return entries end

  self.next_listing = self.next_listing + 1
  self.listings[self.next_listing] = { cwd = cwd, entries = listing }
  self.listings[self.next_listing - SESSION_LIST_CACHE_SIZE] = nil

  return entries, self.next_listing .. ':' .. next_offset
end

function Acp:_enumerate_sessions(id, params)
  local cwd = type(params.cwd) == 'string' and params.cwd or nil
  local entries, cursor = self:_get_session_page(cwd, params.cursor)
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

function Acp:_guard(tool)
  local run = tool.run

  assert(tool.requirement_kind ~= 'external_result', 'Native ACP tools cannot require an external result')
  tool.sequential = true
  tool.requirement_kind = 'approval'
  tool.run = function(arguments, call, context)
    local ok, result = pcall(run, arguments, call, context)
    if not ok then
      if errors.is(result) then error(result, 0) end
      errors.raise('ToolFailed', tostring(result))
    end

    return result
  end

  return tool
end

function Acp:_build_tools(session_id)
  local tools, by_name = {}, {}

  for _, tool in ipairs(self.tools and self.tools(session_id) or {}) do
    local guarded = self:_guard(object.deep_copy(tool))
    tools[#tools + 1] = guarded
    by_name[guarded.name] = guarded
  end

  return tools, by_name
end

function Acp:_build_permission_details(tool, pending, call)
  if not tool.build_permission_request then return nil, 'Tool permission details are unavailable' end

  local request, problem = tool.build_permission_request(object.deep_copy(pending.arguments))
  if not request then return nil, tostring(problem) end

  if call.ui_visibility == 'private' or call.ui_visibility == 'redacted' then
    request = { title = tool.name }
  else
    request.rawInput = object.deep_copy(pending.arguments)
  end
  request.name = tool.name

  return request
end

function Acp:_collect_tool_resolutions(session_id, paused, tools)
  local _, response = pause.find_last_response(paused.history)
  local calls = pause.collect_tool_calls(response)
  local resolutions = {}

  for _, pending in ipairs(paused.pending_tool_calls) do
    local call_id = pending.tool_call_id
    local call = calls[call_id]
    local tool = tools[call.tool_name]
    if not tool or pending.requirement.kind ~= 'approval' then
      errors.raise('InputRejected', 'Cannot resolve the saved call to ' .. call.tool_name)
    end

    local request, problem = self:_build_permission_details(tool, pending, call)
    if not request then
      resolutions[call_id] = { kind = 'approval', approved = false, reason = problem }
    else
      local decision
      repeat
        decision = self:_request_permission(session_id, call_id, request)
      until decision ~= 'invalid'

      if decision == 'cancelled' then return end

      resolutions[call_id] = {
        kind = 'approval',
        approved = decision == 'allow',
        reason = decision == 'reject' and (tool.declined or (tool.name .. ' declined')) or nil,
      }
    end
  end

  return resolutions
end

function Acp:_create_turn(session_id)
  local turn = {
    cancelled = false,
    initial_request = true,
    blocks = {},
    next_block = 0,
    encoder = SessionUpdateEncoder(),
  }
  turn.text = TextBatch(function(chunk)
    self:_send_update(session_id, turn.encoder:build_text_chunk(turn.chunk_kind, chunk))
  end)

  return turn
end

function Acp:_build_run_options(session_id, session, turn)
  return {
    history = session.history,
    conversation_id = session_id,
    on_event = function(event)
      self:_handle_stream_event(session_id, turn, event)
    end,
    on_message = function(message, history)
      self:_capture_message(session_id, turn, message, history)
    end,
    on_stream = function(stream)
      turn.stream = stream
    end,
  }
end

function Acp:_persist_pause(session_id, session, turn, paused)
  turn.history = nil

  local saved, problem = self:_persist(session_id, session, paused)
  if not saved then errors.raise('PausePersistenceFailed', problem) end
end

function Acp:_resume_pause(session_id, turn, paused, agent, tools, options)
  turn.waiting_on_pause = true
  local resolutions = self:_collect_tool_resolutions(session_id, paused, tools)
  if not resolutions then return end

  local resume_options = object.extend(options, {
    consume_pause = function(pause_id)
      local claimed, problem = store.take_pause(session_id, pause_id)
      if not claimed then errors.raise('PausePersistenceFailed', problem) end
      turn.waiting_on_pause = false
      turn.claimed_pause_id = pause_id
    end,
  })

  return agent:resume(paused, resolutions, resume_options)
end

function Acp:_drive_turn(session_id, session, turn, text, paused)
  local tools, tools_by_name = self:_build_tools(session_id)
  local agent = Agent({
    model = session.model,
    system_prompt = self.system_prompt,
    tools = tools,
    output = outputs.build_text({ allows_pause = true }),
  })
  local options = self:_build_run_options(session_id, session, turn)
  local result

  if paused then
    turn.initial_request = false
    result = self:_resume_pause(session_id, turn, paused, agent, tools_by_name, options)
  else
    result = agent:run(text, options)
  end

  while result and result.status == 'paused' do
    self:_persist_pause(session_id, session, turn, result)
    result = self:_resume_pause(session_id, turn, result, agent, tools_by_name, options)
  end

  return result
end

function Acp:_reply_to_turn(id, session_id, stop_reason, problem)
  if id ~= nil then
    local reply = problem and jsonrpc.error(id, -32603, problem) or jsonrpc.result(id, { stopReason = stop_reason })
    return self.send(reply)
  end

  if problem then
    local update = SessionUpdateEncoder():build_text_chunk('agent_message_chunk', problem)
    self:_update(session_id, update)
  end
end

function Acp:_finalize_interrupted_history(turn, history, persisted_history_length)
  local partial = turn.stream and turn.stream.response
  if partial then
    local already_appended = history[#history] == partial
    if #partial.blocks > 0 and not already_appended then
      history[#history + 1] = partial
    elseif #partial.blocks == 0 and already_appended then
      history[#history] = nil
    end
  end

  if #history > persisted_history_length then
    local last = object.deep_copy(history[#history])
    last.state = 'interrupted'
    history[#history] = last
  end
end

function Acp:_finish_turn(id, session_id, session, turn, err, result)
  if turn.discard then
    turn.text:close()
  else
    turn.text:flush()
  end
  session.turn = nil

  local history = turn.history
  if not turn.discard and not turn.waiting_on_pause and history then
    local persisted = session.persisted_history_length
    if turn.cancelled then self:_finalize_interrupted_history(turn, history, persisted) end
    if #history > persisted then
      session.history = history
      local saved, save_error = self:_persist(session_id, session)
      if not saved then return self:_reply_to_turn(id, session_id, nil, save_error) end
      turn.claimed_pause_id = nil
    end
  end

  if turn.claimed_pause_id and not turn.discard and not turn.waiting_on_pause then
    local snapshot, problem = store.interrupt_pause(session_id, turn.claimed_pause_id)
    if not snapshot then return self:_reply_to_turn(id, session_id, nil, problem) end
    if #snapshot.history > session.persisted_history_length then
      local request = snapshot.history[#snapshot.history]
      for _, block in ipairs(request.blocks) do
        local update = turn.encoder:encode_block(block)
        if update then self:_update(session_id, update) end
      end
      session.history = snapshot.history
      session.persisted_history_length = #snapshot.history
    end
  end

  if turn.cancelled then return self:_reply_to_turn(id, session_id, 'cancelled') end
  if err then
    local message = errors.is(err) and err.message or 'Agent run failed'
    return self:_reply_to_turn(id, session_id, nil, message)
  end

  if not result then return self:_reply_to_turn(id, session_id, 'cancelled') end

  if result.error then
    local kind = result.error.kind
    local detail = kind == 'ProviderRequestFailed' and result.error.message:match('^status_code: (%d%d%d)')
    local message = kind .. (detail and (' (HTTP ' .. detail .. ')') or '')

    return self:_reply_to_turn(id, session_id, nil, message)
  end

  self:_reply_to_turn(id, session_id, 'end_turn')
end

function Acp:_start_turn(id, session_id, session, turn, text, paused)
  session.turn = turn
  turn.task = async.task(function()
    return self:_drive_turn(session_id, session, turn, text, paused)
  end)
  local task = turn.task
  async.run(function()
    local ok, result = async.pawait(task)
    if not ok then return self:_finish_turn(id, session_id, session, turn, result) end

    self:_finish_turn(id, session_id, session, turn, nil, result)
  end)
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
  self:_start_turn(id, session_id, session, turn, nil, paused)
end

function Acp:_run_prompt(id, params, session)
  if session.turn then return self.send(jsonrpc.error(id, -32602, 'A prompt is already running')) end

  local session_id = params.sessionId
  local text = self:_extract_prompt_text(params.prompt)
  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end

  if session.stored then
    local history, problem, paused, claimed = store.read_history(session_id)
    if not history then return self.send(jsonrpc.error(id, -32603, problem)) end
    if paused then
      return self.send(jsonrpc.error(id, -32602, 'Reload this session to answer its pending tool approvals'))
    end
    if claimed then return self.send(jsonrpc.error(id, -32602, 'Another client is continuing this session')) end

    session.history = history
    session.persisted_history_length = #history
  end

  self:_start_turn(id, session_id, session, self:_create_turn(session_id), text)
end

function Acp:_load(id, params)
  local session_id = params.sessionId

  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  local session = self.sessions[session_id]
  local paused

  if not session then
    session = self:_open(id, params)
    if not session then return end

    local meta, history, saved_pause = store.load_session(session_id, params.cwd)
    if not meta then return self.send(jsonrpc.error(id, -32602, history)) end

    session.history, session.stored, session.title = history, true, meta.title
    session.persisted_history_length = #history
    self.sessions[session_id] = session
    paused = saved_pause
  elseif session.stored and not session.turn then
    local history, problem, saved_pause = store.read_history(session_id)
    if not history then return self.send(jsonrpc.error(id, -32602, problem)) end

    session.history = history
    session.persisted_history_length = #history
    paused = saved_pause
  end

  local turn = self:_create_turn(session_id)
  for _, update in ipairs(turn.encoder:encode_history(session.history)) do
    self:_update(session_id, update)
  end

  local meta = params._meta
  local client_continues = paused and type(meta) == 'table' and meta[paused_turn.CLIENT_CONTINUES] == true
  local result = client_continues and { _meta = { [paused_turn.HAS_PAUSED_TURN] = true } } or {}
  self.send(jsonrpc.result(id, result))
  if paused and not client_continues then self:_start_turn(nil, session_id, session, turn, nil, paused) end
end

function Acp:_cancel(session, discard)
  local turn = session.turn

  if not turn then return end

  if discard then
    turn.discard = true
    turn.text:close()
  end

  if turn.cancelled then return end

  if not discard and not turn.waiting_on_pause and turn.stream then turn.stream:finish() end

  turn.cancelled = true

  turn.task:close()
end

function Acp:_resolve_permission_response(id, result)
  local resolve = self.permissions[id]
  if not resolve then return end

  self.permissions[id] = nil

  if type(result) ~= 'table' then return resolve('cancelled') end

  local outcome = result.outcome
  if type(outcome) ~= 'table' then return resolve('invalid') end
  if outcome.outcome == 'cancelled' then return resolve('cancelled') end
  if outcome.outcome == 'selected' and (outcome.optionId == 'allow' or outcome.optionId == 'reject') then
    return resolve(outcome.optionId)
  end

  resolve('invalid')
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

function Acp:_handle_prompt(id, params)
  local session = self.sessions[params.sessionId]
  if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end

  return self:_run_prompt(id, params, session)
end

local REQUEST_HANDLERS = {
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
