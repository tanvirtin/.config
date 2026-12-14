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
local pause = require('agent.run.pause')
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
  PAUSED = 'paused',
}

---@class agent.run.PendingToolCall
---@field tool_call_id string
---@field requirement agent.tools.ToolRequirement
---@field arguments table

---@class agent.run.Completed
---@field status 'completed'
---@field history agent.messages.Message[]
---@field output table
---@field usage table

---@class agent.run.Paused
---@field status 'paused'
---@field history agent.messages.Message[]
---@field pending_tool_calls agent.run.PendingToolCall[]
---@field resume_state agent.run.ResumeState
---@field usage table

---@class agent.run.Failed
---@field status 'failed'
---@field history agent.messages.Message[]
---@field error { kind: string, message: string, failed_attempts?: agent.messages.ModelRequestAttempt[] }
---@field usage table

---@alias agent.run.Result agent.run.Completed|agent.run.Paused|agent.run.Failed

---@class agent.run.Run : core.Object
---@field agent agent.Agent
---@field env table
---@field history table[]
---@field usage agent.Usage
---@field limits agent.UsageLimits
---@field manager agent.tools.ToolManager
---@field on_event? fun(event: table)
---@field on_message? fun(message: agent.messages.ModelRequest|agent.messages.ModelResponse, history: table[])
---@field on_stream? fun(stream: agent.run.Stream)
---@field step integer
---@field timeout? number
---@field prompt? string
---@field resume? agent.run.ResumePlan
---@field run_id string
---@field conversation_id string
---@field output_retries_used integer
local Run = Object:extend()

function Run:constructor(agent, options)
  local resume = options.resume
  local state = resume and resume.paused.resume_state
  local resumed_run_id = resume and resume.response.run_id
  local run_id = options.run_id or resumed_run_id or ('run-' .. tostring(agent.env.generate_id()))
  local usage = Usage(resume and resume.paused.usage or options.usage)
  local timeout = options.timeout
  if state then timeout = state.remaining_timeout end
  local manager = ToolManager({
    tools = agent.tools,
    schema = agent.output,
    default_max_retries = agent.max_retries.tools,
    tool_timeout = agent.tool_timeout,
    scheduler = agent.scheduler,
    usage = usage,
    env = agent.env,
  })
  if state then manager:restore_retry_state(state) end

  local history = {}

  for index, message in ipairs(options.history or {}) do
    history[index] = message
  end

  return {
    agent = agent,
    env = agent.env,
    history = history,
    usage = usage,
    limits = UsageLimits(state and state.limits or options.usage_limits),
    manager = manager,
    prompt = options.prompt,
    on_event = options.on_event,
    on_message = options.on_message,
    on_stream = options.on_stream,
    timeout = timeout,
    step = state and resumed_run_id == run_id and state.run_step or 0,
    resume = resume,
    run_id = run_id,
    conversation_id = state and state.conversation_id or options.conversation_id or ('conv-' .. tostring(
      agent.env.generate_id()
    )),
    output_retries_used = state and state.output_retries_used or 0,
  }
end

---@return agent.run.ResumeState
function Run:capture_resume_state()
  local retry_state = self.manager:snapshot_retry_state()

  return {
    version = pause.VERSION,
    pause_id = 'pause-' .. tostring(self.env.generate_id()),
    conversation_id = self.conversation_id,
    run_step = self.step,
    limits = self.limits:snapshot(),
    tool_retries_used = retry_state.tool_retries_used,
    tools_failed_this_round = retry_state.tools_failed_this_round,
    tools_succeeded_this_round = retry_state.tools_succeeded_this_round,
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
  if self.on_message then self.on_message(message, self.history) end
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

  local args = block.raw_arguments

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

function Run:_collect_tool_calls(response)
  local calls = {}

  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'tool-call' then calls[#calls + 1] = block end
  end

  return calls
end

function Run:_resume_paused_round()
  local response = self.resume.response

  return {
    kind = STATE.TOOL_ROUND,
    calls = self:_collect_tool_calls(response),
    response = response,
    options = {
      resolutions = self.resume.resolutions,
      answered_call_ids = self.resume.answered_call_ids,
    },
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

function Run:_interrupt_model_request(err, stream)
  local partial = stream and stream.response

  if not stream and errors.is_provider(err) then
    partial = err.partial_response
    if partial then
      partial.run_id = self.run_id
      partial.conversation_id = self.conversation_id
    end
  end

  if partial then
    partial.state = 'interrupted'
    self:_append_message(partial)
  end

  error(err, 0)
end

function Run:_finish_model_stream(stream, response)
  if response ~= stream.response then
    stream.response.usage = response.usage
    for _, block in ipairs(response.blocks) do
      stream:start(block)
    end
  end

  stream:finish()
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

  if not ok then self:_interrupt_model_request(response, stream) end
  if stream then self:_finish_model_stream(stream, response) end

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

function Run:advance_output_retry()
  self.output_retries_used = self.output_retries_used + 1

  return self.output_retries_used, self.agent.max_retries.output
end

function Run:_request_output_retry(content, cause)
  local attempt, budget = self:advance_output_retry()
  local block = RetryFeedbackBlock({
    content = content,
    retry = FeedbackRetryInfo({ cause = cause, attempt = attempt, max_retries = budget }, self.env),
    timestamp = types.now(self.env),
  }, self.env)

  local exceeded = attempt > budget
  if exceeded then
    block.retry.attempt, block.retry.max_retries = nil, nil
  end
  self:emit(
    'model_response_rejected',
    { response = self.history[#self.history], reason = block, run_step = self.step, attempt = 1 }
  )
  if exceeded then errors.raise('ModelMisbehaved', string.format('Exceeded maximum output retries (%d)', budget)) end
  return { kind = STATE.MODEL_REQUEST, request = ModelRequest({ blocks = { block } }, self.env) }
end

function Run:_validate_final_output(output)
  local ok, result = pcall(self.apply_output_validators, self, output)

  if ok then return { kind = STATE.FINAL_OUTPUT, output = result } end

  if errors.is(result) and result.kind == 'RetryRequested' then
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

  if errors.is(result) and result.kind == 'RetryRequested' then return nil end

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

  if round.pending_tool_calls then return { kind = STATE.PAUSED, pending_tool_calls = round.pending_tool_calls } end

  return { kind = STATE.FINAL_OUTPUT, output = round.selected_output.output }
end

function Run:_select_early_output(response, calls, options)
  if self.agent.end_strategy ~= 'early' or options.resolutions or options.selected_output then return end

  for _, call in ipairs(calls) do
    local route = self.manager:get_tool_call_route(call.tool_name)
    if route ~= 'function' and route ~= 'unknown' then return end
  end

  local content = self:_collect_response_content(response)

  return self:_find_early_output_candidate(content.text, content.files)
end

function Run:_run_tools(response, calls, options, prompt)
  options = options or {}
  options.selected_output = options.selected_output or self:_select_early_output(response, calls, options)

  local result = ToolRound(self, calls, options):execute()

  if result.selected_output or result.pending_tool_calls then return self:_finish_tool_round(result) end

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

function Run:_get_initial_state()
  if self.resume then return self:_resume_paused_round() end

  local continuation = self.prompt == nil and self:_continue_from_history()

  return continuation or { kind = STATE.MODEL_REQUEST, request = self:_build_prompt_request() }
end

function Run:_run_loop()
  local state = self:_get_initial_state()

  while true do
    if state.kind == STATE.MODEL_REQUEST then
      state = { kind = STATE.MODEL_RESPONSE, response = self:_send_model_request(state.request) }
    elseif state.kind == STATE.MODEL_RESPONSE then
      state = self:_process_model_response(state.response)
    elseif state.kind == STATE.TOOL_ROUND then
      state = self:_run_tools(state.response, state.calls, state.options, state.prompt)
    elseif state.kind == STATE.FINAL_OUTPUT or state.kind == STATE.PAUSED then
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
    if outcome.kind == STATE.PAUSED then
      if start then self.timeout = math.max(0, self.timeout - (scheduler:get_time() - start)) end
      result.status = 'paused'
      result.history = vim.deepcopy(self.history)
      result.pending_tool_calls = vim.deepcopy(outcome.pending_tool_calls)
      result.resume_state = self:capture_resume_state()
    else
      result.status = 'completed'
      result.output = outcome.output
    end
    return result
  end

  if not errors.is(outcome) then error(outcome, 0) end
  if outcome.kind == 'RunTimedOut' and deadline.get_current() then error(outcome, 0) end

  return {
    status = 'failed',
    history = self.history,
    error = {
      kind = outcome.kind,
      message = outcome.message:match('^[^\n]*'),
      failed_attempts = outcome.failed_attempts,
    },
    usage = self.usage:snapshot(),
  }
end

return Run
