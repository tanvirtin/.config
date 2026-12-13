local fs = require('core.system.fs')
local async = require('core.async')
local Agent = require('agent.Agent')
local errors = require('agent.errors')
local store = require('agent.store')
local Object = require('core.Object')
local TextBatch = require('core.TextBatch')
local suspend = require('agent.suspend')
local jsonrpc = require('acp.jsonrpc')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local Acp = Object:extend()
local SESSION_LIST_CACHE_SIZE = 8

math.randomseed(os.time() + tonumber(tostring({}):match('0x(%x+)') or '0', 16))

function Acp:_extract_prompt_text(blocks)
  if not vim.islist(blocks) or #blocks == 0 then return nil end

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

function Acp:_capture_message(session_id, turn, message)
  if turn.cancelled then return end

  turn.history[#turn.history + 1] = message
  if message.kind == 'request' then
    self:_send_request_updates(session_id, turn, message)
  elseif turn.stream then
    if message.state == 'interrupted' then turn.stream:finish() end
    turn.stream = nil
  end
end

function Acp:_approve(session_id, call, tool)
  tool.toolCallId = call.tool_call_id
  tool.kind = 'execute'
  tool.status = 'pending'

  local approved = suspend.wait(function(done)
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

  return approved
end

function Acp:_initialize(id, params)
  if type(params.protocolVersion) ~= 'number' or params.protocolVersion < 1 then
    return self.send(jsonrpc.error(id, -32602, 'Unsupported protocol version'))
  end

  self.initialized = true
  self.send(jsonrpc.result(id, {
    protocolVersion = 1,
    agentCapabilities = {
      loadSession = true,
      sessionCapabilities = { list = vim.empty_dict(), delete = vim.empty_dict() },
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

  if not vim.islist(mcp) or #mcp > 0 then return self.send(jsonrpc.error(id, -32602, 'MCP servers are unsupported')) end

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

function Acp:_persist(session_id, session)
  local now = os.time()

  if not session.stored then
    local created, err =
      store.create_session(session_id, { cwd = session.cwd, created_at = now, updated_at = now, schema = 1 })
    if not created then return nil, err end

    session.stored = true
  end

  local saved, err = store.append_history(session_id, session.history, session.persisted_history_length)
  if not saved then return nil, err end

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

function Acp:_load(id, params)
  local session_id = params.sessionId

  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  local live = self.sessions[session_id]
  local session = live

  if not live then
    session = self:_open(id, params)

    if not session then return end

    local meta, history = store.load_session(session_id, params.cwd)

    if not meta then return self.send(jsonrpc.error(id, -32602, history)) end

    session.history, session.stored, session.title = history, true, meta.title
    session.persisted_history_length = #history
    self.sessions[session_id] = session
  end

  for _, update in ipairs(SessionUpdateEncoder():encode_history(session.history)) do
    self:_update(session_id, update)
  end

  self.send(jsonrpc.result(id, {}))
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

function Acp:_guard(session_id, tool)
  local guarded = tool.run

  tool.sequential = true
  tool.run = function(args, call, context)
    local request, problem = tool.build_permission_request(args)

    if not request then errors.raise('ToolFailed', tostring(problem)) end

    if call.ui_visibility == 'private' or call.ui_visibility == 'redacted' then
      request = { title = tool.name }
    else
      request.rawInput = args
    end
    request.name = tool.name

    if not self:_approve(session_id, call, request) then
      errors.raise('ToolDenied', tool.declined or (tool.name .. ' declined'))
    end

    local ok, result = pcall(guarded, args, call, context)
    if not ok then
      if errors.is(result) then error(result, 0) end
      errors.raise('ToolFailed', tostring(result))
    end

    return result
  end

  return tool
end

function Acp:_build_tools(session_id)
  local guarded = {}

  for _, tool in ipairs(self.tools and self.tools(session_id) or {}) do
    guarded[#guarded + 1] = self:_guard(session_id, vim.deepcopy(tool))
  end

  return guarded
end

function Acp:_create_turn(session_id)
  local turn = {
    cancelled = false,
    initial_request = true,
    blocks = {},
    next_block = 0,
    history = {},
    encoder = SessionUpdateEncoder(),
  }
  turn.text = TextBatch(function(chunk)
    self:_send_update(session_id, turn.encoder:build_text_chunk(turn.chunk_kind, chunk))
  end)

  return turn
end

function Acp:_start_turn(session_id, session, turn, text)
  local agent = Agent({
    model = session.model,
    system_prompt = self.system_prompt,
    tools = self:_build_tools(session_id),
  })

  session.turn = turn
  turn.task = async.task(function()
    return agent:run(text, {
      history = session.history,
      conversation_id = session_id,
      on_event = function(event)
        self:_handle_stream_event(session_id, turn, event)
      end,
      on_message = function(message)
        self:_capture_message(session_id, turn, message)
      end,
      on_stream = function(stream)
        turn.stream = stream
      end,
    })
  end)
end

function Acp:_finish_turn(id, session_id, session, turn, err, result)
  turn.text:flush()
  session.turn = nil

  if not turn.discard and #turn.history > 0 and (not result or result.status ~= 'paused') then
    local history = result and not turn.cancelled and result.history
    session.history = history or vim.list_extend({ unpack(session.history) }, turn.history)
    local saved, save_error = self:_persist(session_id, session)
    if not saved then return self.send(jsonrpc.error(id, -32603, save_error)) end
  end

  if turn.cancelled then return self.send(jsonrpc.result(id, { stopReason = 'cancelled' })) end
  if err then return self.send(jsonrpc.error(id, -32603, 'Agent run failed')) end

  if result.error then
    local kind = result.error.kind
    local detail = kind == 'ProviderRequestFailed' and result.error.message:match('^status_code: (%d%d%d)')
    local message = kind .. (detail and (' (HTTP ' .. detail .. ')') or '')

    return self.send(jsonrpc.error(id, -32603, message))
  end

  self.send(jsonrpc.result(id, { stopReason = 'end_turn' }))
end

function Acp:_run_prompt(id, params, session)
  if session.turn then return self.send(jsonrpc.error(id, -32602, 'A prompt is already running')) end

  local text = self:_extract_prompt_text(params.prompt)
  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end

  local session_id = params.sessionId
  local turn = self:_create_turn(session_id)
  self:_start_turn(session_id, session, turn, text)
  turn.task:on_complete(function(err, result)
    self:_finish_turn(id, session_id, session, turn, err, result)
  end)
end

function Acp:_cancel(session, discard)
  local turn = session.turn

  if not turn or turn.cancelled then return end

  turn.discard = discard
  if not discard then
    if turn.stream and #turn.stream.response.blocks > 0 then
      turn.stream:finish()
      turn.history[#turn.history + 1] = turn.stream.response
    end

    local last = turn.history[#turn.history]
    if last then
      last = vim.deepcopy(last)
      last.state = 'interrupted'
      turn.history[#turn.history] = last
    end
  end

  turn.cancelled = true

  turn.task:close()
end

function Acp:_resolve_permission_response(id, result)
  local resolve = self.permissions[id]
  if not resolve then return end

  self.permissions[id] = nil

  local outcome = type(result) == 'table' and result.outcome
  resolve(type(outcome) == 'table' and outcome.outcome == 'selected' and outcome.optionId == 'allow')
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
  ['session/delete'] = Acp._delete,
  ['session/prompt'] = Acp._handle_prompt,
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
  for _, session in pairs(self.sessions) do
    local turn = session.turn

    if turn then
      self:_cancel(session)
      turn.task:pwait(1000)
    end
  end
end

return Acp
