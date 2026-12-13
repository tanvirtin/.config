local fs = require('core.system.fs')
local async = require('core.async')
local Agent = require('agent.Agent')
local store = require('agent.store')
local replay = require('agent.acp.replay')
local Object = require('core.Object')
local TextBatch = require('core.TextBatch')
local suspend = require('agent.suspend')
local jsonrpc = require('acp.jsonrpc')

local Acp = Object:extend()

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
    initialized = false,
  }
end

function Acp:_update(session_id, update)
  if update.sessionUpdate ~= 'agent_message_chunk' then
    local session = self.sessions[session_id]
    if session and session.turn then session.turn.text:flush() end
  end

  self.send(jsonrpc.notification('session/update', { sessionId = session_id, update = update }))
end

function Acp:_send_chunk(session_id, text)
  self:_update(session_id, { sessionUpdate = 'agent_message_chunk', content = { type = 'text', text = text } })
end

function Acp:_send_tool_status(session_id, call, status, content)
  self:_update(session_id, {
    sessionUpdate = 'tool_call_update',
    toolCallId = call.tool_call_id,
    status = status,
    content = content,
  })
end

function Acp:_approve(session_id, call, tool)
  tool.toolCallId = call.tool_call_id
  tool.kind = 'execute'
  tool.status = 'pending'
  self:_update(session_id, vim.tbl_extend('force', tool, { sessionUpdate = 'tool_call' }))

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

  self:_send_tool_status(session_id, call, approved and 'in_progress' or 'failed')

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
  until not self.sessions[session_id] and not store.is_taken(session_id)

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

  return { model = model, cwd = cwd, history = {}, stored = false }
end

function Acp:_create_session(id, params)
  local session = self:_open(id, params)

  if not session then return end

  local session_id = self:_generate_session_id()

  self.sessions[session_id] = session
  self.send(jsonrpc.result(id, { sessionId = session_id }))
end

function Acp:_persist(session_id, session, previous)
  local now = os.time()

  if not session.stored then
    if not store.create(session_id, { cwd = session.cwd, created_at = now, updated_at = now, schema = 1 }) then
      return
    end

    session.stored = true
  end

  store.append(session_id, session.history, previous)

  session.title = session.title or store.find_title(session.history)
  store.touch(session_id, { updated_at = now, title = session.title })
end

function Acp:_enumerate_sessions(id, params)
  local cwd = type(params.cwd) == 'string' and params.cwd or nil
  local entries, cursor = store.find_conversations(cwd, params.cursor)
  local sessions = {}

  for _, entry in ipairs(entries) do
    sessions[#sessions + 1] = {
      sessionId = entry.id,
      cwd = entry.cwd,
      title = entry.title,
      updatedAt = os.date('!%Y-%m-%dT%H:%M:%SZ', tonumber(entry.updated_at) or 0),
    }
  end

  self.send(jsonrpc.result(id, { sessions = sessions, nextCursor = cursor and tostring(cursor) or nil }))
end

function Acp:_load(id, params)
  local session_id = params.sessionId

  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  local live = self.sessions[session_id]
  local session = live

  if not live then
    session = self:_open(id, params)

    if not session then return end

    local meta, history = store.load(session_id, params.cwd)

    if not meta then return self.send(jsonrpc.error(id, -32602, history)) end

    session.history, session.stored, session.title = history, true, meta.title
    self.sessions[session_id] = session
  end

  for _, update in ipairs(replay.build_updates(session.history)) do
    self:_update(session_id, update)
  end

  self.send(jsonrpc.result(id, {}))
end

function Acp:_delete(id, params)
  local session_id = params.sessionId
  local session = type(session_id) == 'string' and self.sessions[session_id]

  if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

  if session then
    self:_cancel(session)
    self.sessions[session_id] = nil
  end

  local deleted, err = store.delete(session_id)

  if not deleted and not (session and not session.stored) then return self.send(jsonrpc.error(id, -32602, err)) end

  self.send(jsonrpc.result(id, {}))
end

function Acp:_guard(session_id, tool)
  local guarded = tool.run

  tool.sequential = true
  tool.run = function(args, call)
    local request, problem = tool.build_permission_request(args)

    if not request then return problem end

    request.name = tool.name
    request.rawInput = args

    if not self:_approve(session_id, call, request) then return tool.declined or (tool.name .. ' declined') end

    local ok, result = pcall(guarded, args, call)
    local text = type(result) == 'string' and result or vim.inspect(result)
    local content = { { type = 'content', content = { type = 'text', text = text } } }

    self:_send_tool_status(session_id, call, ok and 'completed' or 'failed', content)

    return text
  end

  return tool
end

function Acp:_build_tools(session_id)
  local guarded = {}

  for _, tool in ipairs(self.tools and self.tools(session_id) or {}) do
    guarded[#guarded + 1] = self:_guard(session_id, tool)
  end

  return guarded
end

function Acp:_run_prompt(id, params, session)
  if session.turn then return self.send(jsonrpc.error(id, -32602, 'A prompt is already running')) end

  local text = self:_extract_prompt_text(params.prompt)

  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end

  local turn = {
    streamed = false,
    cancelled = false,
    text = TextBatch(function(chunk)
      self:_send_chunk(params.sessionId, chunk)
    end),
  }
  local tools = self:_build_tools(params.sessionId)

  local agent = Agent({
    model = session.model,
    system_prompt = self.system_prompt,
    tools = tools,
    settings = {
      on_delta = function(delta)
        if turn.cancelled then return end

        turn.streamed = true
        turn.text:push(delta)
      end,
    },
  })

  session.turn = turn
  turn.task = async.task(function()
    return agent:run(text, { history = session.history, conversation_id = params.sessionId })
  end)

  turn.task:on_complete(function(err, result)
    turn.text:flush()
    session.turn = nil

    if turn.cancelled then return self.send(jsonrpc.result(id, { stopReason = 'cancelled' })) end
    if err then return self.send(jsonrpc.error(id, -32603, 'Agent run failed')) end

    if result.error then
      local kind = result.error.type
      local detail = kind == 'ProviderHttpError' and result.error.message:match('^status_code: (%d%d%d)')
      local message = kind .. (detail and (' (HTTP ' .. detail .. ')') or '')

      return self.send(jsonrpc.error(id, -32603, message))
    end

    local previous = #session.history

    session.history = result.messages
    pcall(self._persist, self, params.sessionId, session, previous)

    local output = result.output

    if not turn.streamed and output and output.kind == 'text' and output.value ~= '' then
      self:_send_chunk(params.sessionId, output.value)
    end

    self.send(jsonrpc.result(id, { stopReason = 'end_turn' }))
  end)
end

function Acp:_cancel(session)
  local turn = session.turn

  if not turn then return end

  turn.cancelled = true

  turn.task:close()
end

function Acp:receive(message)
  local id = message.id
  local method = message.method
  local params = message.params or {}

  if method == nil then
    local resolve = self.permissions[id]

    if resolve then
      self.permissions[id] = nil

      local result = message.result
      local outcome = type(result) == 'table' and result.outcome

      resolve(type(outcome) == 'table' and outcome.outcome == 'selected' and outcome.optionId == 'allow')
    end

    return
  end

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
  if method == 'session/new' then return self:_create_session(id, params) end
  if method == 'session/list' then return self:_enumerate_sessions(id, params) end
  if method == 'session/load' then return self:_load(id, params) end
  if method == 'session/delete' then return self:_delete(id, params) end

  if method == 'session/prompt' then
    local session = self.sessions[params.sessionId]

    if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end

    return self:_run_prompt(id, params, session)
  end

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
