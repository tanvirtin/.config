local json = require('core.utils.json')
local str = require('core.utils.str')
local object = require('core.utils.object')
local async = require('core.async')
local Object = require('core.Object')
local TextBatch = require('core.TextBatch')
local jsonrpc = require('acp.jsonrpc')
local policy = require('acp.policy')
local Agent = require('agent.Agent')
local errors = require('agent.errors')
local outputs = require('agent.output')
local pause = require('agent.run.pause')
local store = require('agent.store')
local ModelRequest = require('agent.messages.ModelRequest')
local PromptBlock = require('agent.messages.PromptBlock')
local RetryFeedbackBlock = require('agent.messages.RetryFeedbackBlock')
local FeedbackRetryInfo = require('agent.messages.retry').FeedbackRetryInfo
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')
local compaction = require('agent.acp.compaction')
local tool_guard = require('agent.acp.tool_guard')
local session_store = require('agent.acp.session_store')

local TurnRunner = Object:extend()

TurnRunner.STATE = {
  running = 'running',
  awaiting_approval = 'awaiting_approval',
  resuming = 'resuming',
  paused = 'paused',
  finished = 'finished',
  cancelled = 'cancelled',
  discarded = 'discarded',
}

function TurnRunner.extract_provider_body(detail, response_body)
  local body = type(response_body) == 'string' and response_body ~= '' and response_body
    or (type(detail) == 'string' and detail:match(', body: (.+)$'))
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

function TurnRunner.is_client_request_error(err)
  return type(err) == 'table'
    and err.kind == 'ProviderRequestFailed'
    and type(err.status) == 'number'
    and err.status >= 400
    and err.status < 500
end

function TurnRunner.format_error(err)
  local kind = err.kind
  if kind == 'ProviderRequestFailed' or kind == 'ProviderConnectionFailed' then
    local head = kind .. ': ' .. err.message
    local detail = TurnRunner.extract_provider_body(err.detail, err.response_body)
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

function TurnRunner:constructor(session_id, session, server)
  local tools, by_name = tool_guard.build_tools(server.tools, session_id, session)
  local encoder = SessionUpdateEncoder(by_name, server:get_context_window(session))
  local instance = {
    session_id = session_id,
    session = session,
    server = server,
    state = TurnRunner.STATE.running,
    pending_pause_id = nil,
    pause_claim = nil,
    tools = tools,
    by_name = by_name,
    approved_calls = {},
    steering = {},
    initial_request = true,
    blocks = {},
    next_block = 0,
    encoder = encoder,
  }
  instance.text = TextBatch(function(chunk)
    server:send_update(session_id, encoder:build_text_chunk(instance.chunk_kind, chunk))
  end)

  return instance
end

function TurnRunner:is_cancelled()
  return self.state == TurnRunner.STATE.cancelled or self.state == TurnRunner.STATE.discarded
end

function TurnRunner:is_discarded()
  return self.state == TurnRunner.STATE.discarded
end

function TurnRunner:is_awaiting()
  return self.state == TurnRunner.STATE.awaiting_approval or self.state == TurnRunner.STATE.paused
end

function TurnRunner:can_steer()
  return self.state == TurnRunner.STATE.running or self.state == TurnRunner.STATE.resuming
end

function TurnRunner:enqueue_steer(text)
  self.steering[#self.steering + 1] = text
end

function TurnRunner:sync_tools()
  tool_guard.sync_requirements(self.tools, self.session)
end

function TurnRunner:_send_request_updates(request)
  self.blocks, self.next_block = {}, 0

  for _, block in ipairs(request.blocks) do
    if not self.initial_request or block.block_kind ~= 'prompt' then
      local update = self.encoder:encode_block(block)
      if update then self.server:update(self.session_id, update) end
    end
  end

  self.initial_request = false
end

function TurnRunner:_drain_stream()
  while self.blocks[self.next_block] do
    local entry = self.blocks[self.next_block]
    local update = entry.update

    if entry.parts then
      if #entry.parts > 0 then
        local text = table.concat(entry.parts)
        entry.parts = {}
        if self.chunk_kind ~= entry.chunk_kind then
          self.text:flush()
          self.chunk_kind = entry.chunk_kind
        end
        self.text:push(text)
      end
    elseif update and entry.complete then
      self.server:update(self.session_id, update)
    end

    if not entry.complete then return end

    self.blocks[self.next_block] = nil
    self.next_block = self.next_block + 1
  end
end

function TurnRunner:_handle_stream_event(event)
  if self:is_cancelled() or event.index == nil then return end

  local index = event.index
  local kind = event.event_kind
  if kind == 'block_started' then
    local block = event.block
    local block_kind = block.block_kind
    local chunk_kind = self.encoder:get_text_chunk_kind(block_kind)
    self.blocks[index] = {
      chunk_kind = chunk_kind,
      parts = chunk_kind and (block.content ~= '' and { block.content } or {}) or nil,
      complete = not chunk_kind and block_kind ~= 'tool-call',
    }
  elseif self.blocks[index] then
    local entry = self.blocks[index]
    if kind == 'block_ended' then
      if not entry.parts then entry.update = self.encoder:encode_block(event.block) end
      entry.complete = true
    elseif kind == 'block_updated' and entry.parts and event.delta.content_delta then
      entry.parts[#entry.parts + 1] = event.delta.content_delta
    end
  end

  self:_drain_stream()
end

function TurnRunner._decode_args(raw)
  if type(raw) == 'table' then return raw end
  if type(raw) ~= 'string' or raw == '' then return nil end

  local ok, decoded = pcall(json.decode, raw)
  return ok and type(decoded) == 'table' and decoded or raw
end

function TurnRunner._normalize_target(args)
  if type(args) ~= 'table' then return nil end

  if type(args.path) == 'string' and args.path ~= '' then return 'path:' .. args.path end
  if type(args.bufnr) == 'number' then return 'buf:' .. tostring(args.bufnr) end
  if type(args.command) == 'string' and args.command ~= '' then
    local normalized = args.command:gsub('%d+,%d+p', '<range>'):gsub('%-%d+', '-<n>'):gsub('%s+', ' '):sub(1, 64)
    return 'cmd:' .. normalized
  end

  return nil
end

function TurnRunner._build_pattern(round)
  local pattern = {}

  for index, call in ipairs(round) do
    local target = TurnRunner._normalize_target(call.args)
    if not target then return nil end
    pattern[index] = call.name .. ':' .. target
  end

  return table.concat(pattern, '|')
end

function TurnRunner._append_nudge(request, message)
  request.blocks[#request.blocks + 1] = RetryFeedbackBlock({
    content = message,
    retry = FeedbackRetryInfo({ cause = 'model_retry' }),
  })
end

function TurnRunner:_check_tool_loop(response, request)
  local round = {}
  if response and response.kind == 'response' then
    for _, block in ipairs(response.blocks) do
      if block.block_kind == 'tool-call' then
        round[#round + 1] = { name = block.tool_name, args = TurnRunner._decode_args(block.raw_arguments) }
      end
    end
  end

  local returns = {}
  for _, block in ipairs(request.blocks) do
    if block.block_kind == 'tool-return' then returns[#returns + 1] = block end
  end

  if #round == 0 or #round ~= #returns then
    self.last_round = nil
    self.last_pattern = nil
    return
  end

  for index, block in ipairs(returns) do
    round[index].content = block.content
    round[index].outcome = block.outcome
  end

  self.repetitions = object.deep_equal(round, self.last_round) and self.repetitions + 1 or 1
  self.last_round = round
  if self.repetitions >= 4 then
    errors.raise(
      'LimitExceeded',
      'Stopped after four identical tool rounds with unchanged results (' .. round[1].name .. ').'
    )
  end
  if self.repetitions == 2 then
    TurnRunner._append_nudge(
      request,
      'You repeated the exact same '
        .. round[1].name
        .. ' call with unchanged output. Do not repeat it; act on the result, change approach, or answer the user.'
    )
    return
  end

  local pattern = TurnRunner._build_pattern(round)
  if not pattern then
    self.last_pattern = nil
    return
  end

  self.pattern_repetitions = pattern == self.last_pattern and (self.pattern_repetitions or 0) + 1 or 1
  self.last_pattern = pattern
  if self.pattern_repetitions >= 8 then
    errors.raise(
      'LimitExceeded',
      'Stopped after repeated ' .. round[1].name .. ' calls on the same target without progress.'
    )
  end
  if self.pattern_repetitions == 4 then
    TurnRunner._append_nudge(
      request,
      'You have called '
        .. round[1].name
        .. ' on the same target four times in a row. Stop re-reading small slices; read the needed range once, make the edit, or report your findings.'
    )
  end
end

function TurnRunner:_capture_message(message, history)
  if self:is_discarded() then return end

  self.history = history
  if self:is_cancelled() then return end

  if message.kind == 'request' then
    if message.state ~= 'interrupted' and self:can_steer() and #self.steering > 0 then
      message.blocks[#message.blocks + 1] = PromptBlock({ content = table.concat(self.steering, '\n') })
      self.steering = {}
    end
    self:_send_request_updates(message)
    self:_check_tool_loop(history[#history - 1], message)
  elseif self.stream then
    local context_window = self.server:get_context_window(self.session)
    if message.usage and context_window then
      self.server:update(self.session_id, {
        sessionUpdate = 'usage_update',
        used = message.usage.input_tokens + message.usage.output_tokens,
        size = context_window,
      })
    end
    if message.state == 'interrupted' then self.stream:finish() end
    self.stream = nil
  end
end

function TurnRunner:build_run_options()
  return {
    history = self.session.history,
    usage_limits = { request_limit = self.server.request_limit },
    conversation_id = self.session_id,
    on_event = function(event)
      self:_handle_stream_event(event)
    end,
    on_message = function(message, history)
      self:_capture_message(message, history)
    end,
    on_stream = function(stream)
      self.stream = stream
    end,
  }
end

function TurnRunner:_collect_tool_resolutions(paused)
  local _, response = pause.find_last_response(paused.history)
  local calls = pause.collect_tool_calls(response)
  local resolutions = {}

  for _, pending in ipairs(paused.pending_tool_calls) do
    local call_id = pending.tool_call_id
    local call = calls[call_id]
    local tool = self.by_name[call.tool_name]
    if not tool or pending.requirement.kind ~= 'approval' then
      errors.raise('InputRejected', 'Cannot resolve the saved call to ' .. call.tool_name)
    end

    local request, problem = tool_guard.build_permission_details(tool, pending, call)
    local action = tool_guard.evaluate(tool, self.session)
    if action == policy.ACTION.deny then
      resolutions[call_id] = {
        kind = 'approval',
        approved = false,
        reason = tool_guard.describe_denial(tool, self.session),
      }
    elseif not request then
      resolutions[call_id] = { kind = 'approval', approved = false, reason = problem }
    elseif action == policy.ACTION.allow then
      self.approved_calls[call_id] = true
      resolutions[call_id] = { kind = 'approval', approved = true }
    else
      local decision
      repeat
        decision = self.server:request_permission(self.session_id, call_id, request, tool)
      until decision ~= 'invalid'

      if decision == 'cancelled' then return end

      if decision == 'allow' then self.approved_calls[call_id] = true end
      resolutions[call_id] = {
        kind = 'approval',
        approved = decision == 'allow',
        reason = decision == 'denied' and tool_guard.describe_denial(tool, self.session)
          or decision == 'reject' and (tool.declined or (tool.name .. ' declined'))
          or nil,
      }
    end
  end

  return resolutions
end

function TurnRunner:_persist_pause(paused)
  self.history = nil
  self.pending_pause_id = paused.resume_state and paused.resume_state.pause_id or nil
  self.pause_claim = nil
  self.state = TurnRunner.STATE.paused

  local saved, problem = session_store.persist(self.session_id, self.session, paused)
  if not saved then errors.raise('PausePersistenceFailed', problem) end
end

function TurnRunner:_resume_pause(paused, agent, options)
  self.pending_pause_id = paused.resume_state and paused.resume_state.pause_id or nil
  self.state = TurnRunner.STATE.awaiting_approval
  local resolutions = self:_collect_tool_resolutions(paused)
  if not resolutions then return end

  local resume_options = object.extend(options, {
    consume_pause = function(pause_id)
      local claimed, problem = store.take_pause(self.session_id, pause_id)
      if not claimed then errors.raise('PausePersistenceFailed', problem) end
      self.pending_pause_id = nil
      self.pause_claim = pause_id
      self.state = TurnRunner.STATE.resuming
    end,
  })

  return agent:resume(paused, resolutions, resume_options)
end

function TurnRunner:_build_runtime_identity()
  local model = self.session.model
  if type(model) ~= 'table' or type(model.get_provider_name) ~= 'function' then return nil end

  local provider = model:get_provider_name()
  if type(provider) ~= 'string' or provider == '' then return nil end

  local route = type(model.get_model_route) == 'function' and model:get_model_route()
    or self.session.model_id
    or provider
  local is_local = type(model.is_local) == 'function' and model:is_local() == true
  local location = is_local and ('locally via ' .. provider) or ('via cloud provider ' .. provider)

  return string.format(
    'Runtime identity: you are the Neovim native agent, served %s (model: %s). Other Neovim sessions may run separate local or cloud agents.',
    location,
    tostring(route)
  )
end

function TurnRunner:_build_system_prompt()
  local parts = {}

  if type(self.session.system_prompt) == 'string' and self.session.system_prompt ~= '' then
    parts[#parts + 1] = self.session.system_prompt
  end

  if not self.session.output_schema then
    local identity = self:_build_runtime_identity()
    if identity then parts[#parts + 1] = identity end

    if self.session.mode == policy.MODE.plan then
      parts[#parts + 1] =
        'You are in plan mode (read-only). Inspect the workspace and propose a clear plan without modifying files or running commands.'
    end
  end

  if self.session.output_schema then
    parts[#parts + 1] = 'Respond with a single JSON value matching this JSON Schema:\n'
      .. json.encode(self.session.output_schema)
  end

  if #parts == 0 then return nil end

  return table.concat(parts, '\n\n')
end

function TurnRunner:_build_settings(thinking_override)
  local settings = {}
  local thinking = thinking_override
  if thinking == nil then thinking = self.session.thinking end

  if thinking ~= nil then
    settings.enable_thinking = thinking
    settings.chat_template_kwargs = { enable_thinking = thinking }
  end

  if next(settings) == nil then return nil end

  return settings
end

function TurnRunner:_build_output()
  if self.session.output_schema then
    return outputs.build_json_schema(self.session.output_schema, { allows_pause = true })
  end

  return outputs.build_text({ allows_pause = true })
end

function TurnRunner:_build_agent(system_prompt, context_window, thinking_override)
  return Agent({
    model = compaction.wrap_model(self.session.model, system_prompt or self.session.system_prompt, context_window),
    system_prompt = system_prompt,
    tools = self.tools,
    settings = self:_build_settings(thinking_override),
    output = self:_build_output(),
    max_retries = self.session.output_schema and { output = 1 } or nil,
  })
end

function TurnRunner:_has_actionable_block(message)
  for _, block in ipairs(message and message.blocks or {}) do
    if block.block_kind ~= 'thinking' and not (block.block_kind == 'text' and block.content == '') then return true end
  end

  return false
end

function TurnRunner:_prepare_truncation_recovery(history)
  local recovered = {}
  for index, message in ipairs(history or self.history or {}) do
    recovered[index] = message
  end

  local tail = recovered[#recovered]
  if tail and tail.kind == 'response' and tail.finish_reason == 'length' and not self:_has_actionable_block(tail) then
    recovered[#recovered] = nil
  end

  local feedback = RetryFeedbackBlock({
    content = 'Your previous response hit the output token limit while reasoning. Respond concisely now with the required tool call or final answer.',
    retry = FeedbackRetryInfo({ cause = 'no_output' }),
  })
  local last = recovered[#recovered]
  if last and last.kind == 'request' then
    local blocks = {}
    for index, block in ipairs(last.blocks or {}) do
      blocks[index] = block
    end
    blocks[#blocks + 1] = feedback
    recovered[#recovered] = ModelRequest({
      blocks = blocks,
      run_id = last.run_id,
      conversation_id = last.conversation_id,
      metadata = last.metadata,
    })
  else
    recovered[#recovered + 1] = ModelRequest({ blocks = { feedback } })
  end

  self.history = recovered
  return recovered
end

function TurnRunner:_drive(text, paused)
  local system_prompt = self:_build_system_prompt()
  local context_window = self.server:get_context_window(self.session)
  local agent = self:_build_agent(system_prompt, context_window)
  local options = self:build_run_options()
  local recovered_truncation = false
  local result

  if paused then
    self.initial_request = false
    result = self:_resume_pause(paused, agent, options)
  else
    result = agent:run(text, options)
  end

  while result and not self:is_cancelled() do
    if not result.error and result.status == 'paused' then
      self:_persist_pause(result)
      result = self:_resume_pause(result, agent, options)
    elseif result.error and result.error.kind == 'OutputTruncated' and not recovered_truncation then
      recovered_truncation = true
      self.initial_request = false
      options.history = self:_prepare_truncation_recovery(result.history)
      local recovery_agent = self:_build_agent(system_prompt, context_window, false)
      result = recovery_agent:run(nil, options)
    elseif not result.error and #self.steering > 0 then
      local prompt = table.concat(self.steering, '\n')
      self.steering = {}
      self.state = TurnRunner.STATE.running
      options.history = self.history
      result = agent:run(prompt, options)
    else
      break
    end
  end

  return result
end

function TurnRunner:_reply(id, stop_reason, problem)
  if id ~= nil then
    local reply = problem and jsonrpc.error(id, -32603, problem) or jsonrpc.result(id, { stopReason = stop_reason })
    return self.server.send(reply)
  end

  if problem then
    local update = SessionUpdateEncoder():build_text_chunk('agent_message_chunk', problem)
    self.server:update(self.session_id, update)
  end
end

function TurnRunner:_finalize_interrupted_history(history, persisted_history_length)
  local partial = self.stream and self.stream.response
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

function TurnRunner:_has_tool_return(message)
  for _, block in ipairs(type(message) == 'table' and message.blocks or {}) do
    if block.block_kind == 'tool-return' then return true end
  end

  return false
end

function TurnRunner:_trim_failed_request(history, persisted_history_length)
  while #history > persisted_history_length do
    local last = history[#history]
    if last.kind == 'response' and #(last.blocks or {}) == 0 then
      history[#history] = nil
    elseif last.kind == 'request' and not self:_has_tool_return(last) then
      history[#history] = nil
      break
    else
      break
    end
  end
end

function TurnRunner:_finish(id, err, result)
  local discarded = self:is_discarded()
  local cancelled = self:is_cancelled()
  local awaiting = self:is_awaiting()

  if discarded then
    self.text:close()
  else
    self.text:flush()
  end
  self.session.turn = nil

  local failed_request = not cancelled and result and TurnRunner.is_client_request_error(result.error)
  local history = self.history
  if not discarded and not awaiting and history then
    local persisted = self.session.persisted_history_length
    if failed_request then self:_trim_failed_request(history, persisted) end
    if cancelled then self:_finalize_interrupted_history(history, persisted) end
    if #history > persisted then
      self.session.history = history
      local saved, save_error = session_store.persist(self.session_id, self.session)
      if not saved then return self:_reply(id, nil, save_error) end
      self.pause_claim = nil
    end
  end

  if cancelled and not discarded and not failed_request and self.pending_pause_id and not self.pause_claim then
    local pause_id = self.pending_pause_id
    self.pending_pause_id = nil
    local claimed = store.take_pause(self.session_id, pause_id)
    if claimed then self.pause_claim = pause_id end
  end

  if self.pause_claim and not discarded and not awaiting and not failed_request then
    local claim = self.pause_claim
    self.pause_claim = nil
    local snapshot, problem = store.interrupt_pause(self.session_id, claim)
    if not snapshot then return self:_reply(id, nil, problem) end
    if #snapshot.history > self.session.persisted_history_length then
      local request = snapshot.history[#snapshot.history]
      for _, block in ipairs(request.blocks) do
        local update = self.encoder:encode_block(block)
        if update then self.server:update(self.session_id, update) end
      end
      self.session.history = snapshot.history
      self.session.persisted_history_length = #snapshot.history
    end
  end

  if not cancelled then self.state = TurnRunner.STATE.finished end

  if cancelled then return self:_reply(id, 'cancelled') end
  if err then
    local message = errors.is(err) and err.message or 'Agent run failed'
    return self:_reply(id, nil, message)
  end

  if not result then return self:_reply(id, 'cancelled') end

  if result.error then return self:_reply(id, nil, TurnRunner.format_error(result.error)) end

  if result.output and result.output.kind == 'object' then
    self.server:update(self.session_id, { sessionUpdate = 'structured_output', data = result.output.value })
  end

  self:_reply(id, 'end_turn')
end

function TurnRunner:start(id, text, paused)
  self.session.turn = self
  self.task = async.task(function()
    return self:_drive(text, paused)
  end)
  local task = self.task
  async.run(function()
    local ok, result = async.pawait(task)
    if not ok then return self:_finish(id, result) end

    self:_finish(id, nil, result)
  end)
end

function TurnRunner:cancel(discard)
  local already_cancelled = self:is_cancelled()
  if discard then
    self.state = TurnRunner.STATE.discarded
    self.text:close()
  end

  if already_cancelled then return end

  if not discard then
    if not self:is_awaiting() and self.stream then self.stream:finish() end
    self.state = TurnRunner.STATE.cancelled
  end

  self.task:close()
end

return TurnRunner
