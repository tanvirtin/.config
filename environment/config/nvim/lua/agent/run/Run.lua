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

local PAUSE = { ['__agent__'] = { deferred_pause = true } }

---@enum agent.run.StateKind
local STATE = {
  MODEL_REQUEST = 'model_request',
  MODEL_RESPONSE = 'model_response',
  TOOL_ROUND = 'tool_round',
  FINAL_OUTPUT = 'final_output',
}

---@class agent.run.Run : core.Object
---@field agent agent.Agent
---@field env table
---@field messages table[]
---@field usage agent.Usage
---@field limits agent.UsageLimits
---@field manager agent.tools.ToolManager
---@field on_event? fun(event: table)
---@field step integer
---@field timeout? number
---@field prompt? string
---@field deferred_results? table
---@field run_id string
---@field conversation_id string
---@field output_retries_used integer
local Run = Object:extend()

function Run:constructor(agent, options)
  local usage = Usage(options.usage)
  local messages = {}

  for index, message in ipairs(options.history or {}) do
    messages[index] = message
  end

  return {
    agent = agent,
    env = agent.env,
    messages = messages,
    usage = usage,
    limits = UsageLimits(options.usage_limits),
    manager = ToolManager({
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
    timeout = options.timeout,
    step = 0,
    deferred_results = options.deferred_results,
    run_id = options.run_id or ('run-' .. tostring(agent.env.generate_id())),
    conversation_id = options.conversation_id or ('conv-' .. tostring(agent.env.generate_id())),
    output_retries_used = 0,
  }
end

function Run:emit(kind, event)
  if not self.on_event then return end
  event.event_kind = kind
  self.on_event(event)
end

function Run:append_interrupted_request(parts)
  local request = ModelRequest({
    blocks = parts,
    run_id = self.run_id,
    conversation_id = self.conversation_id,
    timestamp = types.now(self.env),
    state = 'interrupted',
  }, self.env)

  self.messages[#self.messages + 1] = request
end

function Run:check_incomplete_call(call)
  local last_response = self.messages[#self.messages]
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

  if #self.messages == 0 and agent.system_prompt then
    blocks[#blocks + 1] =
      SystemPromptBlock({ content = agent.system_prompt, timestamp = types.now(self.env) }, self.env)
  end

  if self.prompt ~= nil then
    blocks[#blocks + 1] = PromptBlock({ content = self.prompt, timestamp = types.now(self.env) }, self.env)
  end

  return ModelRequest({ blocks = blocks }, self.env)
end

function Run:_find_last_response_index()
  for index = #self.messages, 1, -1 do
    if self.messages[index].kind == 'response' then return index end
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

  for position = index + 1, #self.messages do
    for _, block in ipairs(self.messages[position].blocks) do
      if block.block_kind == 'tool-return' then answered[block.tool_call_id] = true end
    end
  end

  return answered
end

function Run:_parse_tool_approval(value)
  if value == true then return { approved = true } end
  if value == false then return { denied = 'The tool call was denied.' } end
  if value.deny ~= nil then return { denied = value.deny } end
  if value.approve ~= nil then return { approved = true, override_args = value.approve.override_args } end

  errors.raise('UserError', 'Invalid approval result: expected a boolean, an approval or a denial')
end

function Run:_parse_external_tool_result(value)
  if type(value) == 'table' then
    if value.retry ~= nil then return { retry = value.retry } end
    if value.fail ~= nil then return { fail = value.fail } end
  end

  return { value = value }
end

function Run:_resolve_deferred_tool_results(index)
  local response = self.messages[index]
  local calls = self:_collect_tool_calls(response)

  if #calls == 0 then
    errors.raise(
      'UserError',
      'Tool call results were provided, but the message history does not contain any unprocessed tool calls.'
    )
  end

  local given = self.deferred_results
  local resolutions, answered = {}, self:_collect_answered_tool_call_ids(index)

  for id, value in pairs(given.approvals or {}) do
    resolutions[id] = self:_parse_tool_approval(value)
  end

  for id, value in pairs(given.calls or {}) do
    resolutions[id] = self:_parse_external_tool_result(value)
  end

  for id in pairs(answered) do
    if resolutions[id] then
      errors.raise(
        'UserError',
        string.format('Tool call %q was already executed and its result cannot be overridden.', id)
      )
    end
  end

  for _, call in ipairs(calls) do
    local id = call.tool_call_id
    local requires_result = self.manager:get_tool_kind(call.tool_name) ~= 'output' and not answered[id]

    if requires_result and not resolutions[id] then
      errors.raise('UserError', 'Tool call results need to be provided for all deferred tool calls.')
    end
  end

  return { response = response, calls = calls, resolutions = resolutions, answered = answered }
end

function Run:_find_answered_calls_in_paused_round(index)
  if index == #self.messages then return nil end

  for position = index + 1, #self.messages do
    local message = self.messages[position]
    local namespace = message.kind == 'request' and message.metadata and message.metadata['__agent__']

    if not (namespace and namespace.deferred_pause == true) then return nil end
  end

  local answered = self:_collect_answered_tool_call_ids(index)

  for _, call in ipairs(self:_collect_tool_calls(self.messages[index])) do
    if not answered[call.tool_call_id] then return answered end
  end
end

function Run:_resume_deferred_tools()
  local index = self:_find_last_response_index()

  if not index then
    errors.raise(
      'UserError',
      'Tool call results were provided, but the message history does not contain a `ModelResponse`.'
    )
  end

  local resolved = self:_resolve_deferred_tool_results(index)

  return {
    kind = STATE.TOOL_ROUND,
    calls = resolved.calls,
    response = resolved.response,
    options = resolved,
    prompt = self.prompt,
  }
end

function Run:_continue_from_history()
  local last = self.messages[#self.messages]
  local index = self:_find_last_response_index()
  local answered = index and self:_find_answered_calls_in_paused_round(index)

  if answered then
    local response = self.messages[index]

    return {
      kind = STATE.TOOL_ROUND,
      calls = self:_collect_tool_calls(response),
      response = response,
      options = { answered = answered },
    }
  end

  if last and last.kind == 'request' then
    table.remove(self.messages)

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
  self.messages[#self.messages + 1] = response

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
  self.messages[#self.messages + 1] = request
  self.manager:advance()
  request.instructions = agent.instructions
  self.limits:check_before_request(self.usage)
  agent.model:begin()

  local history = { unpack(self.messages) }
  local tools = agent:collect_declarations()
  self.step = self.step + 1

  local stream = self.on_event and Stream(self) or nil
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
      self.messages[#self.messages + 1] = partial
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

function Run:_collect_response_parts(response)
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

  return { text = table.concat(text), calls = calls, files = files }
end

function Run:apply_validators(output)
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
    { response = self.messages[#self.messages], reason = block, run_step = self.step, attempt = 1 }
  )
  if exceeded then errors.raise('ModelMisbehavior', string.format('Exceeded maximum output retries (%d)', budget)) end
  return { kind = STATE.MODEL_REQUEST, request = ModelRequest({ blocks = { block } }, self.env) }
end

function Run:_validate_final_output(output)
  local ok, result = pcall(self.apply_validators, self, output)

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
  local ok, result = pcall(self.apply_validators, self, output)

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

function Run:_finish_tool_round(final, parts)
  if #parts > 0 then
    local request = ModelRequest({
      blocks = parts,
      run_id = self.run_id,
      conversation_id = self.conversation_id,
      timestamp = types.now(self.env),
      metadata = final.output.kind == 'deferred' and vim.deepcopy(PAUSE) or nil,
    }, self.env)

    self.messages[#self.messages + 1] = request
  end

  return { kind = STATE.FINAL_OUTPUT, output = final.output }
end

function Run:_run_tools(response, calls, options, prompt)
  options = options or {}

  if self.agent.end_strategy == 'early' and not options.resolutions and not options.final then
    local only_function_calls = true

    for _, call in ipairs(calls) do
      local kind = self.manager:get_tool_kind(call.tool_name)
      if kind ~= 'function' and kind ~= 'unknown' then
        only_function_calls = false
        break
      end
    end

    if only_function_calls then
      local parts = self:_collect_response_parts(response)
      options.final = self:_find_early_output_candidate(parts.text, parts.files)
    end
  end

  local result = ToolRound(self, calls, options):execute()

  if result.final then return self:_finish_tool_round(result.final, result.parts) end

  local blocks = result.parts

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

  local parts = self:_collect_response_parts(response)

  if #parts.calls > 0 then return self:_run_tools(response, parts.calls) end

  return self:_finish_response_without_tools(response, parts.text, parts.files)
end

function Run:_run_loop()
  local state

  if self.deferred_results ~= nil then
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
    elseif state.kind == STATE.FINAL_OUTPUT then
      return state.output
    else
      error('unknown run state: ' .. tostring(state.kind), 0)
    end
  end
end

function Run:_run_with_timeout(scheduler, timeout, expires_at)
  local scope = { scheduler = scheduler, at = expires_at }
  local expired = false
  local ok, output = suspend.wait(function(done)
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
  if not ok then error(output, 0) end
  return output
end

function Run:_run_with_deadline()
  local parent = deadline.get_current()
  if self.timeout == nil and not (parent and parent.at) then
    local ok, output = deadline.call(parent or {}, self._run_loop, self)
    if not ok then error(output, 0) end
    return output
  end

  local scheduler = parent and parent.scheduler or self.agent.scheduler
  local now = scheduler:get_time()
  local remaining = parent and parent.at and (parent.at - now) or math.huge
  local timeout = self.timeout or math.huge
  if math.min(timeout, remaining) <= 0 then errors.raise('RunTimedOut', 'The agent run timed out.') end
  if timeout >= remaining then return self:_run_loop() end

  return self:_run_with_timeout(scheduler, timeout, now + timeout)
end

function Run:execute()
  local ok, output = pcall(self._run_with_deadline, self)

  if ok then return { messages = self.messages, output = output, usage = self.usage:snapshot() } end

  if not errors.is(output) then error(output, 0) end
  if output.type == 'RunTimedOut' and deadline.get_current() then error(output, 0) end

  return {
    messages = self.messages,
    error = {
      type = output.type,
      message = output.message:match('^[^\n]*'),
      failed_attempts = output.failed_attempts,
    },
    usage = output.type == 'RunTimedOut' and self.usage:snapshot() or nil,
  }
end

return Run
