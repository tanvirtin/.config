local json = require('core.utils.json')
local str = require('core.utils.str')
local object = require('core.utils.object')
local fs = require('core.system.fs')
local async = require('core.async')
local Agent = require('agent.Agent')
local errors = require('agent.errors')
local outputs = require('agent.output')
local pause = require('agent.run.pause')
local deferral = require('agent.tools.deferral')
local store = require('agent.store')
local Object = require('core.Object')
local TextBatch = require('core.TextBatch')
local suspend = require('agent.suspend')
local jsonrpc = require('acp.jsonrpc')
local policy = require('acp.policy')
local list = require('core.utils.list')
local paused_turn = require('acp.paused_turn')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local tokens = require('agent.tokens')
local ModelRequest = require('agent.messages.ModelRequest')
local CompactionBlock = require('agent.messages.CompactionBlock')
local PromptBlock = require('agent.messages.PromptBlock')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

local Acp = Object:extend()
local SESSION_LIST_CACHE_SIZE = 8

Acp.DEFAULT_MODE = 'ask'
Acp.MODES = {
  {
    value = 'ask',
    name = 'Ask',
    description = 'Ask before buffer edits, saves, shell commands, and Lua',
  },
  {
    value = 'accept_edits',
    name = 'Accept edits',
    description = 'Auto-approve buffer edits and saves; ask before shell and Lua',
  },
  {
    value = 'plan',
    name = 'Plan',
    description = 'Read-only inspection and planning; no edits or commands',
  },
  {
    value = 'auto',
    name = 'Auto',
    description = 'Auto-approve edits, saves, shell commands, and Lua',
  },
}

function Acp:_is_valid_mode(mode)
  return policy.is_valid_mode(mode)
end

function Acp:_get_mode_options(session)
  local options = {}

  for _, entry in ipairs(Acp.MODES) do
    if policy.can_use_mode(entry.value, session.ceiling) then
      options[#options + 1] = {
        value = entry.value,
        name = entry.name,
        description = entry.description,
      }
    end
  end

  return options
end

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
  local limit = options.request_limit or 200
  assert(type(limit) == 'number' and limit > 0 and limit % 1 == 0, 'Expected a positive integer request_limit')

  return {
    send = options.send,
    model = options.model,
    models = options.models or {},
    model_id = options.model_id,
    normalize_model_id = options.normalize_model_id,
    context_window = type(options.context_window) == 'number' and options.context_window > 0 and options.context_window
      or nil,
    sessions = {},
    permissions = {},
    pending_tasks = {},
    closed = false,
    tools = options.tools,
    system_prompt = options.system_prompt,
    default_prompt = options.default_prompt,
    default_thinking = options.thinking,
    request_limit = limit,
    default_mode = self:_is_valid_mode(options.mode) and options.mode or Acp.DEFAULT_MODE,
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

function Acp:_get_context_window(session)
  local model = session and session.model
  local discovered = type(model) == 'table'
      and type(model.get_context_window) == 'function'
      and model:get_context_window()
    or nil
  if type(discovered) == 'number' and discovered > 0 then return discovered end

  return self.context_window
end

function Acp:_check_tool_loop(turn, response, request)
  local round = {}
  if response and response.kind == 'response' then
    for _, block in ipairs(response.blocks) do
      if block.block_kind == 'tool-call' then round[#round + 1] = { name = block.tool_name, args = block.args } end
    end
  end

  if #round == 0 or #round ~= #request.blocks then
    turn.last_round = nil
    return
  end

  for index, block in ipairs(request.blocks) do
    if block.block_kind ~= 'tool-return' then
      turn.last_round = nil
      return
    end
    round[index].content = block.content
    round[index].outcome = block.outcome
  end

  turn.repetitions = object.deep_equal(round, turn.last_round) and turn.repetitions + 1 or 1
  turn.last_round = round
  if turn.repetitions >= 4 then
    errors.raise(
      'LimitExceeded',
      'Stopped after four identical tool rounds with unchanged results (' .. round[1].name .. ').'
    )
  end
end

function Acp:_capture_message(session_id, turn, message, history)
  if turn.discard then return end

  turn.history = history
  if turn.cancelled then return end

  if message.kind == 'request' then
    if #turn.steering > 0 then
      message.blocks[#message.blocks + 1] = PromptBlock({ content = table.concat(turn.steering, '\n') })
      turn.steering = {}
    end
    self:_send_request_updates(session_id, turn, message)
    self:_check_tool_loop(turn, history[#history - 1], message)
  elseif turn.stream then
    local context_window = self:_get_context_window(self.sessions[session_id])
    if message.usage and context_window then
      self:_update(session_id, {
        sessionUpdate = 'usage_update',
        used = message.usage.input_tokens + message.usage.output_tokens,
        size = context_window,
      })
    end
    if message.state == 'interrupted' then turn.stream:finish() end
    turn.stream = nil
  end
end

function Acp:_request_permission(session_id, tool_call_id, request, tool)
  request.toolCallId = tool_call_id
  request.status = 'pending'

  return suspend.wait(function(done)
    self.next_permission = self.next_permission + 1
    local id = 'permission-' .. self.next_permission

    self.permissions[id] = { done = done, session_id = session_id, tool = tool }
    self.send(jsonrpc.request(id, 'session/request_permission', {
      sessionId = session_id,
      toolCall = request,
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

function Acp:_generate_session_id()
  local session_id

  repeat
    session_id = string.format('tin-%x-%06x', os.time(), math.random(0, 0xffffff))
  until not self.sessions[session_id] and not store.has_session(session_id)

  return session_id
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

function Acp:_build_config(session)
  local config = {}
  local options = {}
  local models = session.models or self.models
  if session.model_id and not object.contains(models, session.model_id) then
    options[1] = { value = session.model_id, name = session.model_id }
  end
  for _, name in ipairs(models) do
    options[#options + 1] = { value = name, name = name }
  end
  if #options > 0 then
    config[#config + 1] = {
      id = 'model',
      category = 'model',
      type = 'select',
      name = 'Model',
      currentValue = session.model_id,
      options = options,
    }
  end
  config[#config + 1] = {
    id = 'mode',
    category = 'mode',
    type = 'select',
    name = 'Mode',
    currentValue = session.mode or self.default_mode,
    options = self:_get_mode_options(session),
  }
  return config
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
    local ok, err = async.pawait(task)
    self.pending_tasks[task] = nil
    if not ok and not self.closed then self.send(jsonrpc.error(id, -32603, tostring(err))) end
  end)
end

function Acp:_set_model(id, params)
  self:_run_request(id, function()
    local session = self.sessions[params.sessionId]
    if not session or session.turn then return self.send(jsonrpc.error(id, -32602, 'Expected an idle session')) end
    local name = params.modelId
    if type(name) ~= 'string' or name == '' then return self.send(jsonrpc.error(id, -32602, 'Invalid model')) end
    local cross_provider = false
    if self.normalize_model_id then
      name, cross_provider = self.normalize_model_id(name, session.model_id)
    end
    local models = cross_provider and {} or (session.models or self.models)
    if name == 'auto' then name = session.model_id or models[1] end
    if
      type(name) ~= 'string'
      or name == ''
      or (#models > 0 and name ~= self.model_id and name ~= session.model_id and not object.contains(models, name))
    then
      return self.send(jsonrpc.error(id, -32602, 'Invalid model'))
    end
    local model, err, discovered = self.model(name)
    if self.closed then return end
    if self.sessions[params.sessionId] ~= session or session.turn then
      return self.send(jsonrpc.error(id, -32602, 'Expected an idle session'))
    end
    if not model then return self.send(jsonrpc.error(id, -32000, err)) end
    if cross_provider then
      local provider_prefix = type(model.get_provider_name) == 'function' and model:get_provider_name() or nil
      if list.is_list(discovered) and #discovered > 0 then
        local prefix = provider_prefix and (provider_prefix .. '/') or nil
        session.models = object.map(function(item)
          if prefix and item:sub(1, #prefix) ~= prefix then return prefix .. item end
          return item
        end, discovered)
        if type(model.get_model_route) == 'function' then
          local route = model:get_model_route()
          if type(route) == 'string' and route ~= '' then name = route end
        end
      else
        session.models = nil
      end
    end
    session.model, session.model_id = model, name
    self.send(jsonrpc.result(id, { configOptions = self:_build_config(session) }))
  end)
end

function Acp:_resolve_tool_risk(tool)
  if tool.always_ask == true then return policy.RISK.destructive end
  if tool.risk == policy.RISK.read or tool.requires_approval == false then return policy.RISK.read end
  if tool.risk == policy.RISK.write then return policy.RISK.write end

  return policy.RISK.exec
end

function Acp:_evaluate_tool(tool, session)
  local effective = policy.get_effective(session.mode, session.ceiling)

  return policy.evaluate(effective, { risk = self:_resolve_tool_risk(tool) }).action
end

function Acp:_reconcile_permissions(session_id, session)
  local pending = {}
  for id, entry in pairs(self.permissions) do
    if entry.session_id == session_id then pending[#pending + 1] = { id = id, entry = entry } end
  end

  for _, item in ipairs(pending) do
    if self.permissions[item.id] == item.entry then
      local action = self:_evaluate_tool(item.entry.tool, session)
      if action == policy.ACTION.deny then
        self.permissions[item.id] = nil
        self.send(jsonrpc.notification('$/cancel_request', { requestId = item.id }))
        item.entry.done('plan_denied')
      elseif action == policy.ACTION.allow then
        self.permissions[item.id] = nil
        self.send(jsonrpc.notification('$/cancel_request', { requestId = item.id }))
        item.entry.done('allow')
      end
    end
  end
end

function Acp:_set_mode(id, params)
  local session = self.sessions[params.sessionId]
  if not session then return self.send(jsonrpc.error(id, -32602, 'Unknown session')) end

  local mode = params.modeId
  if not self:_is_valid_mode(mode) then return self.send(jsonrpc.error(id, -32602, 'Invalid mode')) end
  if not policy.can_use_mode(mode, session.ceiling) then
    return self.send(jsonrpc.error(id, -32602, 'Read-only session is locked to plan mode'))
  end

  session.mode = mode
  if session.turn then
    for _, tool in ipairs(session.turn.tools) do
      tool.requirement_kind = self:_evaluate_tool(tool, session) == policy.ACTION.ask and 'approval' or nil
    end
  end
  self:_update(params.sessionId, { sessionUpdate = 'current_mode_update', currentModeId = mode })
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

function Acp:_parse_session_meta(meta)
  if meta == nil then return { thinking = self.default_thinking } end
  if type(meta) ~= 'table' then return nil, 'Invalid _meta' end

  local read_only = meta.read_only
  if read_only ~= nil and type(read_only) ~= 'boolean' then return nil, 'Invalid _meta.read_only' end

  local allow_exec = meta.allow_exec
  if allow_exec ~= nil and type(allow_exec) ~= 'boolean' then return nil, 'Invalid _meta.allow_exec' end

  local ceiling = meta.ceiling
  if ceiling ~= nil and not policy.is_valid_policy(ceiling) then return nil, 'Invalid _meta.ceiling' end

  local mode = meta.mode
  if mode ~= nil and not self:_is_valid_mode(mode) then return nil, 'Invalid _meta.mode' end

  local thinking = meta.thinking
  if thinking == nil then thinking = self.default_thinking end
  if thinking ~= nil and type(thinking) ~= 'boolean' then return nil, 'Invalid _meta.thinking' end

  local allowed_tools = meta.tools
  if allowed_tools ~= nil then
    if not list.is_list(allowed_tools) then return nil, 'Invalid _meta.tools' end
    for _, name in ipairs(allowed_tools) do
      if type(name) ~= 'string' or name == '' then return nil, 'Invalid _meta.tools' end
    end
  end

  local output_schema = meta.output_schema
  if output_schema ~= nil and type(output_schema) ~= 'table' then return nil, 'Invalid _meta.output_schema' end

  return {
    read_only = read_only == true,
    allow_exec = allow_exec,
    ceiling = ceiling and object.deep_copy(ceiling) or nil,
    mode = mode,
    thinking = thinking,
    allowed_tools = allowed_tools and object.deep_copy(allowed_tools) or nil,
    output_schema = output_schema and object.deep_copy(output_schema) or nil,
  }
end

function Acp:_normalize_discovered_id(item, prefix)
  if not prefix or item:sub(1, #prefix) == prefix then return item end

  local collides = false
  if self.normalize_model_id then
    _, collides = self.normalize_model_id(item)
  end
  if collides then return prefix .. item end

  return item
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

  local system, problem = self:_resolve_prompt(params.systemPrompt)
  if problem then return self.send(jsonrpc.error(id, -32602, problem)) end
  local parsed_meta, meta_problem = self:_parse_session_meta(params._meta)
  if meta_problem then return self.send(jsonrpc.error(id, -32602, meta_problem)) end
  local name = self.model_id or self.models[1]
  local model, err, discovered = self.model(name)

  if self.closed then return end
  if not model then return self.send(jsonrpc.error(id, -32000, err)) end
  local resolved_id = name
  local session_models
  if list.is_list(discovered) and #discovered > 0 then
    local provider_prefix = type(model.get_provider_name) == 'function' and model:get_provider_name() or nil
    local prefix = provider_prefix and (provider_prefix .. '/') or nil
    if #self.models == 0 then
      session_models = object.map(function(item)
        return self:_normalize_discovered_id(item, prefix)
      end, discovered)
    end
    if (not resolved_id or resolved_id == 'auto') and type(model.get_model_name) == 'function' then
      resolved_id = self:_normalize_discovered_id(model:get_model_name(), prefix)
    end
  end

  local ceiling = parsed_meta.ceiling and policy.clip(policy.DEFAULT_CEILING, parsed_meta.ceiling)
    or policy.DEFAULT_CEILING
  if parsed_meta.read_only == true then ceiling = policy.clip(ceiling, policy.PRESETS.plan) end
  if parsed_meta.allow_exec == false then ceiling = policy.clip(ceiling, policy.PRESETS.accept_edits) end
  local locked_read_only = policy.is_read_only(ceiling)
  local mode = locked_read_only and policy.MODE.plan or parsed_meta.mode or self.default_mode

  return {
    model = model,
    model_id = resolved_id,
    models = session_models,
    system_prompt = system,
    read_only = locked_read_only,
    locked_read_only = locked_read_only,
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

function Acp:_guard(tool, session)
  local run = tool.run

  assert(tool.requirement_kind ~= 'external_result', 'Native ACP tools cannot require an external result')
  tool.sequential = true
  tool.requirement_kind = self:_evaluate_tool(tool, session) == policy.ACTION.ask and 'approval' or nil
  tool.run = function(arguments, call, context)
    local action = self:_evaluate_tool(tool, session)
    if action == policy.ACTION.deny then errors.raise('ToolDenied', tool.name .. ' is not allowed in plan mode') end
    local approved = session.turn and call and session.turn.approved_calls[call.tool_call_id] == true
    if not approved and action == policy.ACTION.ask then deferral.request_approval() end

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
  local session = self.sessions[session_id]
  local tool_opts = {
    read_only = session.read_only or session.mode == 'plan',
    tools = session.allowed_tools,
  }

  for _, tool in ipairs(self.tools and self.tools(session_id, session.cwd, tool_opts) or {}) do
    local guarded = self:_guard(object.deep_copy(tool), session)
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

  return SessionUpdateEncoder.describe_tool(tool, request)
end

function Acp:_collect_tool_resolutions(session_id, paused, tools)
  local session = self.sessions[session_id]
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
    local action = self:_evaluate_tool(tool, session)
    if action == policy.ACTION.deny then
      resolutions[call_id] = {
        kind = 'approval',
        approved = false,
        reason = tool.name .. ' is not allowed in plan mode',
      }
    elseif not request then
      resolutions[call_id] = { kind = 'approval', approved = false, reason = problem }
    elseif action == policy.ACTION.allow then
      if session.turn then session.turn.approved_calls[call_id] = true end
      resolutions[call_id] = { kind = 'approval', approved = true }
    else
      local decision
      repeat
        decision = self:_request_permission(session_id, call_id, request, tool)
      until decision ~= 'invalid'

      if decision == 'cancelled' then return end

      if decision == 'allow' and session.turn then session.turn.approved_calls[call_id] = true end
      resolutions[call_id] = {
        kind = 'approval',
        approved = decision == 'allow',
        reason = decision == 'plan_denied' and (tool.name .. ' is not allowed in plan mode')
          or decision == 'reject' and (tool.declined or (tool.name .. ' declined'))
          or nil,
      }
    end
  end

  return resolutions
end

function Acp:_create_turn(session_id)
  local tools, by_name = self:_build_tools(session_id)
  local turn = {
    tools = tools,
    by_name = by_name,
    approved_calls = {},
    steering = {},
    cancelled = false,
    initial_request = true,
    blocks = {},
    next_block = 0,
    encoder = SessionUpdateEncoder(by_name),
  }
  turn.text = TextBatch(function(chunk)
    self:_send_update(session_id, turn.encoder:build_text_chunk(turn.chunk_kind, chunk))
  end)

  return turn
end

function Acp:_build_run_options(session_id, session, turn)
  return {
    history = session.history,
    usage_limits = { request_limit = self.request_limit },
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

function Acp:_build_compacted_history(history, system, context_window)
  local limit = (context_window or self.context_window) * 0.8
  local empty = { blocks = {} }
  local overhead = tokens.estimate({}, empty).input_tokens
  local used = overhead + tokens.count_text(system)
  local first, round
  for i = #history, 1, -1 do
    local message = history[i]
    local usage = tokens.estimate({ message }, empty)
    used = used + usage.input_tokens + usage.output_tokens - overhead
    if used > limit and (first or round) then break end
    if message.kind == 'response' and history[i + 1] and history[i + 1].kind == 'request' then
      round = i
    elseif message.kind == 'request' then
      local block = message.blocks[1]
      if block and block.block_kind == 'prompt' then first = i end
    end
  end
  first = first or round
  if used <= limit or not first or first == 1 then return history end
  local blocks = {}
  if system then blocks[1] = SystemPromptBlock({ content = system }) end
  blocks[#blocks + 1] =
    CompactionBlock({ content = string.format('Earlier history omitted (%d messages).', first - 1) })
  if first == round then
    for i = first - 1, 1, -1 do
      local found = false
      for _, block in ipairs(history[i].blocks) do
        if block.block_kind == 'prompt' then
          blocks[#blocks + 1] = block
          found = true
        end
      end
      if found then break end
    end
  end
  local compact = { ModelRequest({ blocks = blocks }) }
  for i = first, #history do
    compact[#compact + 1] = history[i]
  end
  return compact
end

function Acp:_build_model(session, system_prompt)
  local model = session.model
  local prompt = system_prompt or session.system_prompt
  local context_window = self:_get_context_window(session)
  if not context_window and not prompt then return model end
  return setmetatable({
    begin = function()
      return model:begin()
    end,
    request = function(_, history, ...)
      local view = context_window and self:_build_compacted_history(history, prompt, context_window) or history
      local head = view[1]
      if prompt and head and head.kind == 'request' then
        local block = head.blocks[1]
        if not block or block.block_kind ~= 'system-prompt' or block.content ~= prompt then
          if view == history then
            local copied = {}
            for i = 1, #history do
              copied[i] = history[i]
            end
            view = copied
          end
          local request = object.deep_copy(head)
          if block and block.block_kind == 'system-prompt' then table.remove(request.blocks, 1) end
          table.insert(request.blocks, 1, SystemPromptBlock({ content = prompt }))
          view[1] = request
        end
      end
      return model:request(view, ...)
    end,
  }, { __index = model })
end

function Acp:_build_runtime_identity(session)
  local model = session.model
  if type(model) ~= 'table' or type(model.get_provider_name) ~= 'function' then return nil end

  local provider = model:get_provider_name()
  if type(provider) ~= 'string' or provider == '' then return nil end

  local route = type(model.get_model_route) == 'function' and model:get_model_route() or session.model_id or provider
  local is_local = type(model.is_local) == 'function' and model:is_local() == true
  local location = is_local and ('locally via ' .. provider) or ('via cloud provider ' .. provider)

  return string.format(
    'Runtime identity: you are the Neovim native agent, served %s (model: %s). Other Neovim sessions may run separate local or cloud agents.',
    location,
    tostring(route)
  )
end

function Acp:_build_turn_system_prompt(session)
  local parts = {}

  if type(session.system_prompt) == 'string' and session.system_prompt ~= '' then
    parts[#parts + 1] = session.system_prompt
  end

  if not session.output_schema then
    local identity = self:_build_runtime_identity(session)
    if identity then parts[#parts + 1] = identity end

    if session.mode == 'plan' then
      parts[#parts + 1] =
        'You are in plan mode (read-only). Inspect the workspace and propose a clear plan without modifying files or running commands.'
    end
  end

  if session.output_schema then
    parts[#parts + 1] = 'Respond with a single JSON value matching this JSON Schema:\n'
      .. json.encode(session.output_schema)
  end

  if #parts == 0 then return nil end

  return table.concat(parts, '\n\n')
end

function Acp:_build_turn_settings(session)
  local settings = {}

  if session.thinking ~= nil then
    settings.enable_thinking = session.thinking
    settings.chat_template_kwargs = { enable_thinking = session.thinking }
  end

  if next(settings) == nil then return nil end

  return settings
end

function Acp:_build_turn_output(session)
  if session.output_schema then return outputs.build_json_schema(session.output_schema, { allows_pause = true }) end

  return outputs.build_text({ allows_pause = true })
end

function Acp:_drive_turn(session_id, session, turn, text, paused)
  local tools, tools_by_name = turn.tools, turn.by_name
  local system_prompt = self:_build_turn_system_prompt(session)
  local agent = Agent({
    model = self:_build_model(session, system_prompt),
    system_prompt = system_prompt,
    tools = tools,
    settings = self:_build_turn_settings(session),
    output = self:_build_turn_output(session),
    max_retries = session.output_schema and { output = 1 } or nil,
  })
  local options = self:_build_run_options(session_id, session, turn)
  local result

  if paused then
    turn.initial_request = false
    result = self:_resume_pause(session_id, turn, paused, agent, tools_by_name, options)
  else
    result = agent:run(text, options)
  end

  while result and not result.error and not turn.cancelled do
    if result.status == 'paused' then
      self:_persist_pause(session_id, session, turn, result)
      result = self:_resume_pause(session_id, turn, result, agent, tools_by_name, options)
    elseif #turn.steering > 0 then
      local prompt = table.concat(turn.steering, '\n')
      turn.steering = {}
      options.history = turn.history
      result = agent:run(prompt, options)
    else
      break
    end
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

function Acp._extract_provider_body(detail)
  if type(detail) ~= 'string' then return nil end

  local body = detail:match(', body: (.+)$')
  if not body or body == '' or body == 'None' then return nil end

  local ok, decoded = pcall(json.decode, body)
  if ok and type(decoded) == 'table' then
    local inner = type(decoded.error) == 'table' and decoded.error.message
      or type(decoded.error) == 'string' and decoded.error
      or decoded.message
    if type(inner) == 'string' and inner ~= '' then body = inner end
  end

  local compact = str.clean_utf8(body):gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  if compact == '' then return nil end
  if #compact > 200 then
    local last = 197
    while last > 0 and compact:byte(last + 1) >= 128 and compact:byte(last + 1) < 192 do
      last = last - 1
    end
    compact = compact:sub(1, last) .. '...'
  end

  return compact
end

function Acp._is_client_request_error(err)
  return type(err) == 'table'
    and err.kind == 'ProviderRequestFailed'
    and type(err.status) == 'number'
    and err.status >= 400
    and err.status < 500
end

function Acp._format_error(err)
  local kind = err.kind
  if kind == 'ProviderRequestFailed' or kind == 'ProviderConnectionFailed' then
    local head = kind .. ': ' .. err.message
    local detail = Acp._extract_provider_body(err.detail)
    return detail and (head .. ' — ' .. detail) or head
  end

  if
    (kind == 'LimitExceeded' or kind == 'ProviderRateLimited')
    and type(err.message) == 'string'
    and err.message ~= ''
  then
    return kind .. ': ' .. err.message
  end

  return kind
end

function Acp:_finish_turn(id, session_id, session, turn, err, result)
  if turn.discard then
    turn.text:close()
  else
    turn.text:flush()
  end
  session.turn = nil

  local failed_request = not turn.cancelled and result and Acp._is_client_request_error(result.error)
  local history = turn.history
  if not turn.discard and not turn.waiting_on_pause and not failed_request and history then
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

  if result.error then return self:_reply_to_turn(id, session_id, nil, Acp._format_error(result.error)) end

  if result.output and result.output.kind == 'object' then
    self:_update(session_id, { sessionUpdate = 'structured_output', data = result.output.value })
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
  self:_run_request(id, function()
    local session_id = params.sessionId

    if type(session_id) ~= 'string' then return self.send(jsonrpc.error(id, -32602, 'sessionId is required')) end

    local session = self.sessions[session_id]
    local paused
    if session and params.systemPrompt ~= nil then
      local system, err = self:_resolve_prompt(params.systemPrompt)
      if err then return self.send(jsonrpc.error(id, -32602, err)) end
      session.system_prompt = system
    end

    if not session then
      session = self:_open(id, params)
      if not session or self.closed then return end

      local existing = self.sessions[session_id]
      if existing then
        session = existing
        if params.systemPrompt ~= nil then
          local system, err = self:_resolve_prompt(params.systemPrompt)
          if err then return self.send(jsonrpc.error(id, -32602, err)) end
          session.system_prompt = system
        end
        if session.stored and not session.turn then
          local history, problem, saved_pause = store.read_history(session_id)
          if not history then return self.send(jsonrpc.error(id, -32602, problem)) end

          session.history = history
          session.persisted_history_length = #history
          paused = saved_pause
        end
      else
        local meta, history, saved_pause = store.load_session(session_id, params.cwd)
        if not meta then return self.send(jsonrpc.error(id, -32602, history)) end

        session.history, session.stored, session.title = history, true, meta.title
        session.persisted_history_length = #history
        self.sessions[session_id] = session
        paused = saved_pause
      end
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
    result.configOptions = self:_build_config(session)
    self.send(jsonrpc.result(id, result))
    if paused and not client_continues then self:_start_turn(nil, session_id, session, turn, nil, paused) end
  end)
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
  local entry = self.permissions[id]
  if not entry then return end

  self.permissions[id] = nil
  local resolve = entry.done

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

function Acp:_steer(id, params)
  local session = self.sessions[params.sessionId]
  local turn = session and session.turn
  if not turn or turn.cancelled then return self.send(jsonrpc.result(id, { outcome = 'promptRequired' })) end
  local text = self:_extract_prompt_text(params.prompt)
  if not text then return self.send(jsonrpc.error(id, -32602, 'Expected text prompt blocks')) end
  turn.steering[#turn.steering + 1] = text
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
