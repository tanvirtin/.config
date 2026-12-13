local async = require('core.async')
local Usage = require('agent.Usage')
local Object = require('core.Object')
local errors = require('agent.errors')
local types = require('agent.schema.types')
local Stream = require('agent.run.Stream')
local suspend = require('agent.suspend')
local deadline = require('agent.run.deadline')
local ToolRound = require('agent.run.ToolRound')
local UsageLimits = require('agent.UsageLimits')
local arguments = require('agent.tools.arguments')
local ToolManager = require('agent.tools.ToolManager')
local PromptBlock = require('agent.messages.PromptBlock')
local ModelRequest = require('agent.messages.ModelRequest')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')
local RetryFeedbackBlock = require('agent.messages.RetryFeedbackBlock')
local FeedbackRetryInfo = require('agent.messages.retry').FeedbackRetryInfo

local TRUNCATED = 'Model token limit (provider default) exceeded before any response was generated. '
  .. 'Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response '
  .. 'that will fit within the limit.'

local CUT_OFF = 'Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. '
  .. 'Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.'

local CUT_OFF_OUTPUT = 'Model token limit (provider default) exceeded while generating structured output, resulting in incomplete JSON. '
  .. 'Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.'

---@enum agent.run.StateKind
local STATE = {
  MODEL_REQUEST = 'model_request',
  MODEL_RESPONSE = 'model_response',
  TOOL_ROUND = 'tool_round',
  FINAL_OUTPUT = 'final_output',
  AWAITING_TOOL_RESOLUTIONS = 'awaiting_tool_resolutions',
}

---@class agent.run.PendingToolCall
---@field tool_call_id string
---@field tool_name string
---@field requires 'approval'|'external_result'|'user_answer'
---@field arguments table
---@field details? any

---@alias agent.run.ToolResolution { decision: 'approve', arguments?: table }|{ decision: 'deny', reason?: string }|{ result: any }|{ answer: any }|{ retry: string }|{ failure: string }

---@class agent.run.Completed
---@field status 'completed'
---@field history agent.messages.Message[]
---@field output table
---@field usage table

---@class agent.run.AwaitingToolResolutions
---@field status 'awaiting_tool_resolutions'
---@field history agent.messages.Message[]
---@field pending agent.run.PendingToolCall[]
---@field usage table

---@class agent.run.Failed
---@field status 'failed'
---@field history agent.messages.Message[]
---@field error { type: string, message: string, failed_attempts?: agent.messages.ModelRequestAttempt[] }
---@field usage? table

---@alias agent.run.Result agent.run.Completed|agent.run.AwaitingToolResolutions|agent.run.Failed

---@class agent.run.Continuation
---@field history agent.messages.Message[]
---@field pending agent.run.PendingToolCall[]
---@field conversation_id string
---@field limits agent.UsageLimits
---@field manager agent.tools.ToolManager
---@field output_retries_used integer
---@field remaining_timeout? number
---@field consumed? boolean

---@class agent.run.Run : core.Object
---@field agent agent.Agent
---@field env table
---@field history table[]
---@field usage agent.Usage
---@field limits agent.UsageLimits
---@field manager agent.tools.ToolManager
---@field on_event? fun(event: table)
---@field on_message? fun(message: agent.messages.ModelRequest|agent.messages.ModelResponse)
---@field on_stream? fun(stream: agent.run.Stream)
---@field step integer
---@field timeout? number
---@field prompt? string
---@field continuation? agent.run.Continuation
---@field tool_resolutions? table
---@field run_id string
---@field conversation_id string
---@field output_retries_used integer
local Run = Object:extend()

function Run:constructor(agent, options)
  local continuation = options.continuation
  local usage = continuation and continuation.manager.usage or Usage(options.usage)
  local timeout = options.timeout
  if continuation then timeout = continuation.remaining_timeout end

  local history = {}

  for index, message in ipairs(options.history or {}) do
    history[index] = message
  end

  return {
    agent = agent,
    env = agent.env,
    history = history,
    usage = usage,
    limits = continuation and continuation.limits or UsageLimits(options.usage_limits),
    manager = continuation and continuation.manager or ToolManager({
      tools = agent.tools,
      schema = agent.output,
      default_max_retries = agent.retries.tools,
      output_retries = agent.retries.output,
      tool_timeout = agent.tool_timeout,
      scheduler = agent.scheduler,
      usage = usage,
      env = agent.env,
    }),
    prompt = options.prompt,
    on_event = options.on_event,
    on_message = options.on_message,
    on_stream = options.on_stream,
    timeout = timeout,
    step = 0,
    continuation = options.continuation,
    tool_resolutions = options.tool_resolutions,
    run_id = options.run_id or ('run-' .. tostring(agent.env.generate_id())),
    conversation_id = options.conversation_id or ('conv-' .. tostring(agent.env.generate_id())),
    output_retries_used = continuation and continuation.output_retries_used or 0,
  }
end

---@return agent.run.Continuation
function Run:capture_continuation(pending)
  return {
    history = vim.deepcopy(self.history),
    pending = vim.deepcopy(pending),
    conversation_id = self.conversation_id,
    limits = self.limits,
    manager = self.manager,
    output_retries_used = self.output_retries_used,
    remaining_timeout = self.timeout,
  }
end

function Run:emit(kind, event)
  if not self.on_event then return end
  event.event_kind = kind
  self.on_event(event)
end

function Run:_append_message(message)
  self.history[#self.history + 1] = message
  if self.on_message then self.on_message(message) end
end

function Run:append_interrupted_request(blocks)
  local request = ModelRequest({
    blocks = blocks,
    run_id = self.run_id,
    conversation_id = self.conversation_id,
    timestamp = types.now(self.env),
    state = 'interrupted',
  }, self.env)

  self:_append_message(request)
end

function Run:check_truncated_tool_call(call)
  local last_response = self.history[#self.history]
  if not last_response or last_response.kind ~= 'response' or last_response.finish_reason ~= 'length' then return end

  local block = last_response.blocks[#last_response.blocks]
  if not block or block.block_kind ~= 'tool-call' then return end

  if call and call.tool_call_id ~= block.tool_call_id then return end

  local args = block.args

  if args and args ~= '' and not arguments.find_syntax_error(args) then return end

  errors.raise('ToolCallTruncated', CUT_OFF)
end

function Run:_build_prompt_request()
  local blocks = {}
  local agent = self.agent

  if #self.history == 0 and agent.system_prompt then
    blocks[#blocks + 1] =
      SystemPromptBlock({ content = agent.system_prompt, timestamp = types.now(self.env) }, self.env)
  end

  if self.prompt ~= nil then
    blocks[#blocks + 1] = PromptBlock({ content = self.prompt, timestamp = types.now(self.env) }, self.env)
  end

  return ModelRequest({ blocks = blocks }, self.env)
end

function Run:_find_last_response_index()
  for index = #self.history, 1, -1 do
    if self.history[index].kind == 'response' then return index end
  end
end

function Run:_collect_tool_calls(response)
  local calls = {}

  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'tool-call' then calls[#calls + 1] = block end
  end

  return calls
end

function Run:_collect_answered_tool_call_ids(index)
  local answered = {}

  for position = index + 1, #self.history do
    for _, block in ipairs(self.history[position].blocks) do
      if block.block_kind == 'tool-return' then answered[block.tool_call_id] = true end
    end
  end

  return answered
end

function Run:_parse_tool_resolution(pending, resolution)
  if type(resolution) ~= 'table' then
    errors.raise('UserError', 'Tool call results need to be provided for all deferred tool calls.')
  end

  if pending.requires == 'approval' then
    if resolution.decision == 'approve' then return { approved = true, override_arguments = resolution.arguments } end
    if resolution.decision == 'deny' then return { denied = resolution.reason or 'The tool call was denied.' } end
  elseif resolution.retry ~= nil then
    return { retry = resolution.retry }
  elseif resolution.failure ~= nil then
    return { fail = resolution.failure }
  elseif pending.requires == 'user_answer' and resolution.answer ~= nil then
    return { value = resolution.answer }
  elseif pending.requires == 'external_result' and resolution.result ~= nil then
    return { value = resolution.result }
  end

  errors.raise(
    'UserError',
    'Invalid resolution for tool call ' .. pending.tool_call_id .. ' (' .. pending.requires .. ').'
  )
end

function Run:_resume_deferred_tools()
  local continuation = self.continuation
  if continuation.consumed then errors.raise('UserError', 'Expected an active pause from this agent.') end
  if type(self.tool_resolutions) ~= 'table' then
    errors.raise('UserError', 'Expected tool resolutions keyed by call ID.')
  end

  local index = self:_find_last_response_index()
  local response = self.history[index]
  local answered = self:_collect_answered_tool_call_ids(index)
  local resolutions = {}

  for _, pending in ipairs(continuation.pending) do
    local id = pending.tool_call_id
    resolutions[id] = self:_parse_tool_resolution(pending, self.tool_resolutions[id])
  end

  for id in pairs(self.tool_resolutions) do
    if answered[id] then
      errors.raise(
        'UserError',
        string.format('Tool call %q was already executed and its result cannot be overridden.', id)
      )
    end
    if not resolutions[id] then errors.raise('UserError', 'Tool call ' .. tostring(id) .. ' is not pending.') end
  end

  continuation.consumed = true

  return {
    kind = STATE.TOOL_ROUND,
    calls = self:_collect_tool_calls(response),
    response = response,
    options = { resolutions_by_call_id = resolutions, answered_call_ids = answered },
    prompt = self.prompt,
  }
end

function Run:_continue_from_history()
  local last = self.history[#self.history]

  if last and last.kind == 'request' then
    table.remove(self.history)

    return {
      kind = STATE.MODEL_REQUEST,
      request = ModelRequest({
        blocks = last.blocks,
        run_id = last.run_id,
        conversation_id = last.conversation_id,
        metadata = last.metadata,
      }, self.env),
    }
  end

  if last and last.kind == 'response' then return { kind = STATE.MODEL_RESPONSE, response = last } end
end

function Run:_accept_model_response(response)
  response.run_id = response.run_id or self.run_id
  response.conversation_id = response.conversation_id or self.conversation_id
  response.timestamp = response.timestamp or types.now(self.env)
  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'tool-call' and self.agent.output.tools[block.tool_name] then block.tool_kind = 'output' end
  end

  self.usage:add_response(response.usage)
  self.usage.requests = self.usage.requests + 1
  self:_append_message(response)

  local ok, err = pcall(function()
    self.limits:check_tokens(self.usage)
    self.limits:check_per_request_input_tokens(response.usage.input_tokens)
  end)

  if not ok then
    response.state = 'interrupted'
    error(err, 0)
  end

  return response
end

function Run:_send_model_request(request)
  local agent = self.agent

  request.timestamp = types.now(self.env)
  request.run_id = request.run_id or self.run_id
  request.conversation_id = request.conversation_id or self.conversation_id
  request.instructions = agent.instructions
  self:_append_message(request)
  self.manager:advance_tool_retry_state()
  self.limits:check_before_request(self.usage)
  agent.model:begin()

  local history = { unpack(self.history) }
  local tools = agent:collect_declarations()
  self.step = self.step + 1

  local stream = self.on_event and Stream(self) or nil
  if stream and self.on_stream then self.on_stream(stream) end

  local ok, response = pcall(agent.model.request, agent.model, history, agent.settings, {
    tools = tools,
    stream = stream,
  })

  if not ok then
    local partial
    if stream then
      partial = stream.response
    elseif errors.is_provider(response) then
      partial = response.partial_response
      if partial then
        partial.run_id = self.run_id
        partial.conversation_id = self.conversation_id
      end
    end

    if partial then
      partial.state = 'interrupted'
      self:_append_message(partial)
    end
    error(response, 0)
  end

  if stream then
    if response ~= stream.response then
      stream.response.usage = response.usage
      for _, block in ipairs(response.blocks) do
        stream:start(block)
      end
    end
    stream:finish()
  end

  return self:_accept_model_response(response)
end

function Run:_has_actionable_content(response)
  for _, block in ipairs(response.blocks) do
    if block.block_kind ~= 'thinking' and not (block.block_kind == 'text' and block.content == '') then return true end
  end

  return false
end

function Run:_collect_response_content(response)
  local text, calls, files = {}, {}, {}

  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'text' then
      text[#text + 1] = block.content
    elseif block.block_kind == 'tool-call' then
      calls[#calls + 1] = block
    elseif block.block_kind == 'file' then
      files[#files + 1] = block.content
    end
  end

  return { text = table.concat(text), tool_calls = calls, files = files }
end

function Run:apply_output_validators(output)
  for _, validator in ipairs(self.agent.output_validators) do
    local ok, result = pcall(validator, output.value)

    if not ok then error(errors.is(result) and result or errors.wrap(result), 0) end

    output.value = result
  end

  return output
end

function Run:_request_output_retry(content, cause)
  local budget = self.agent.retries.output

  self.output_retries_used = self.output_retries_used + 1

  local block = RetryFeedbackBlock({
    content = content,
    retry = FeedbackRetryInfo({ cause = cause, attempt = self.output_retries_used, max_retries = budget }, self.env),
    timestamp = types.now(self.env),
  }, self.env)

  local exceeded = self.output_retries_used > budget
  if exceeded then
    block.retry.attempt, block.retry.max_retries = nil, nil
  end
  self:emit(
    'model_response_rejected',
    { response = self.history[#self.history], reason = block, run_step = self.step, attempt = 1 }
  )
  if exceeded then errors.raise('ModelMisbehavior', string.format('Exceeded maximum output retries (%d)', budget)) end
  return { kind = STATE.MODEL_REQUEST, request = ModelRequest({ blocks = { block } }, self.env) }
end

function Run:_validate_final_output(output)
  local ok, result = pcall(self.apply_output_validators, self, output)

  if ok then return { kind = STATE.FINAL_OUTPUT, output = result } end

  if errors.is(result) and result.type == 'ModelRetry' then
    return self:_request_output_retry(result.message, 'model_retry')
  end

  error(result, 0)
end

function Run:_validate_structured_text(response, text)
  local processor = self.agent.output.text
  local instance, details = processor:validate(text)

  if not instance then
    if response.finish_reason == 'length' then
      for _, detail in ipairs(details) do
        if detail.type == 'json_invalid' then errors.raise('OutputTruncated', CUT_OFF_OUTPUT) end
      end
    end

    return nil, self:_request_output_retry(details, 'validation_error')
  end

  return processor:execute(instance), nil
end

function Run:_find_image_output(files)
  for _, file in ipairs(files) do
    if file.media_type:match('^image/') then
      return { kind = 'image', media_type = file.media_type, data = vim.base64.encode(file.data) }
    end
  end
end

function Run:_finish_response_without_tools(response, text, files)
  local schema = self.agent.output

  if schema.allows_image then
    local image = self:_find_image_output(files)

    if image then return self:_validate_final_output(image) end
  end

  if schema.text and text ~= '' then
    if schema:is_structured_text() then
      local output, retry = self:_validate_structured_text(response, text)

      if retry then return retry end

      return self:_validate_final_output(output)
    end

    return self:_validate_final_output(schema.text:process(text))
  end

  return self:_request_output_retry(schema:describe_missing_output(self.manager:has_tools()), 'no_output')
end

function Run:_validate_early_output(output)
  local ok, result = pcall(self.apply_output_validators, self, output)

  if ok then return { output = result } end

  if errors.is(result) and result.type == 'ModelRetry' then return nil end

  error(result, 0)
end

function Run:_find_early_output_candidate(text, files)
  local schema = self.agent.output

  if schema.allows_image then
    local image = self:_find_image_output(files)

    if image then return self:_validate_early_output(image) end
  end

  if schema:is_structured_text() and text ~= '' then
    local instance = schema.text:validate(text)

    if instance then return self:_validate_early_output(schema.text:execute(instance)) end
  end
end

function Run:_finish_tool_round(round)
  if #round.request_blocks > 0 then
    local request = ModelRequest({
      blocks = round.request_blocks,
      run_id = self.run_id,
      conversation_id = self.conversation_id,
      timestamp = types.now(self.env),
    }, self.env)

    self:_append_message(request)
  end

  if round.pending then return { kind = STATE.AWAITING_TOOL_RESOLUTIONS, pending = round.pending } end

  return { kind = STATE.FINAL_OUTPUT, output = round.selected_output.output }
end

function Run:_run_tools(response, calls, options, prompt)
  options = options or {}

  if self.agent.end_strategy == 'early' and not options.resolutions_by_call_id and not options.selected_output then
    local only_function_calls = true

    for _, call in ipairs(calls) do
      local kind = self.manager:get_tool_execution_kind(call.tool_name)
      if kind ~= 'function' and kind ~= 'unknown' then
        only_function_calls = false
        break
      end
    end

    if only_function_calls then
      local response_content = self:_collect_response_content(response)
      options.selected_output = self:_find_early_output_candidate(response_content.text, response_content.files)
    end
  end

  local result = ToolRound(self, calls, options):execute()

  if result.selected_output or result.pending then return self:_finish_tool_round(result) end

  local blocks = result.request_blocks

  if prompt ~= nil then
    blocks[#blocks + 1] = PromptBlock({ content = prompt, timestamp = types.now(self.env) }, self.env)
  end

  return { kind = STATE.MODEL_REQUEST, request = ModelRequest({ blocks = blocks }, self.env) }
end

function Run:_process_model_response(response)
  local schema = self.agent.output

  if not self:_has_actionable_content(response) then
    if response.finish_reason == 'length' then errors.raise('OutputTruncated', TRUNCATED) end

    if response.finish_reason == 'content_filter' then errors.raise('ContentFiltered', 'Content filter triggered.') end

    if schema.allows_none then return self:_validate_final_output({ kind = 'none' }) end
  end

  local response_content = self:_collect_response_content(response)

  if #response_content.tool_calls > 0 then return self:_run_tools(response, response_content.tool_calls) end

  return self:_finish_response_without_tools(response, response_content.text, response_content.files)
end

function Run:_run_loop()
  local state

  if self.continuation then
    state = self:_resume_deferred_tools()
  elseif self.prompt == nil then
    state = self:_continue_from_history()
  end

  state = state or { kind = STATE.MODEL_REQUEST, request = self:_build_prompt_request() }

  while true do
    if state.kind == STATE.MODEL_REQUEST then
      state = { kind = STATE.MODEL_RESPONSE, response = self:_send_model_request(state.request) }
    elseif state.kind == STATE.MODEL_RESPONSE then
      state = self:_process_model_response(state.response)
    elseif state.kind == STATE.TOOL_ROUND then
      state = self:_run_tools(state.response, state.calls, state.options, state.prompt)
    elseif state.kind == STATE.FINAL_OUTPUT or state.kind == STATE.AWAITING_TOOL_RESOLUTIONS then
      return state
    else
      error('unknown run state: ' .. tostring(state.kind), 0)
    end
  end
end

function Run:_run_with_timeout(scheduler, timeout, expires_at)
  local scope = { scheduler = scheduler, at = expires_at }
  local expired = false
  local ok, terminal_state = suspend.wait(function(done)
    local task
    local cancel = scheduler:schedule_after(timeout, function()
      expired = true
      task:close()
    end)
    task = async.task(function()
      return deadline.call(scope, self._run_loop, self)
    end)
    task:on_complete(function(err, succeeded, result)
      if err then
        done(false, err)
      else
        done(succeeded, result)
      end
    end)

    return {
      close = function(_, closed)
        cancel()
        task:close(closed)
      end,
    }
  end)

  if expired then errors.raise('RunTimedOut', 'The agent run timed out.') end
  if not ok then error(terminal_state, 0) end
  return terminal_state
end

function Run:_run_with_deadline()
  local parent = deadline.get_current()
  if self.timeout == nil and not (parent and parent.at) then
    local ok, terminal_state = deadline.call(parent or {}, self._run_loop, self)
    if not ok then error(terminal_state, 0) end
    return terminal_state
  end

  local scheduler = parent and parent.scheduler or self.agent.scheduler
  local now = scheduler:get_time()
  local remaining = parent and parent.at and (parent.at - now) or math.huge
  local timeout = self.timeout or math.huge
  if math.min(timeout, remaining) <= 0 then errors.raise('RunTimedOut', 'The agent run timed out.') end
  if timeout >= remaining then return self:_run_loop() end

  return self:_run_with_timeout(scheduler, timeout, now + timeout)
end

---@return agent.run.Result
function Run:execute()
  local start, scheduler
  if self.timeout then
    local parent = deadline.get_current()
    scheduler = parent and parent.scheduler or self.agent.scheduler
    start = scheduler:get_time()
  end

  local ok, outcome = pcall(self._run_with_deadline, self)

  if ok then
    local result = { history = self.history, usage = self.usage:snapshot() }
    if outcome.kind == STATE.AWAITING_TOOL_RESOLUTIONS then
      if start then self.timeout = math.max(0, self.timeout - (scheduler:get_time() - start)) end
      result.status = 'awaiting_tool_resolutions'
      result.pending = outcome.pending
    else
      result.status = 'completed'
      result.output = outcome.output
    end
    return result
  end

  if not errors.is(outcome) then error(outcome, 0) end
  if outcome.type == 'RunTimedOut' and deadline.get_current() then error(outcome, 0) end

  return {
    status = 'failed',
    history = self.history,
    error = {
      type = outcome.type,
      message = outcome.message:match('^[^\n]*'),
      failed_attempts = outcome.failed_attempts,
    },
    usage = outcome.type == 'RunTimedOut' and self.usage:snapshot() or nil,
  }
end

return Run
