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
    run_id = options.run_id or ('run-' .. tostring(agent.env.next_id())),
    conversation_id = options.conversation_id or ('conv-' .. tostring(agent.env.next_id())),
    output_retries_used = 0,
  }
end

function Run:emit(kind, event)
  if not self.on_event then return end
  event.event_kind = kind
  self.on_event(event)
end

function Run:_within_deadline()
  local parent = deadline.current()
  if self.timeout == nil and not (parent and parent.at) then
    local ok, output = deadline.call(parent or {}, self._main, self)
    if not ok then error(output, 0) end
    return output
  end

  local scheduler = parent and parent.scheduler or self.agent.scheduler
  local now = scheduler:time()
  local remaining = parent and parent.at and (parent.at - now) or math.huge
  local timeout = self.timeout or math.huge
  if math.min(timeout, remaining) <= 0 then errors.raise('RunTimedOut', 'The agent run timed out.') end
  if timeout >= remaining then return self:_main() end

  local scope = { scheduler = scheduler, at = now + timeout }
  local expired = false
  local ok, output = suspend.wait(function(done)
    local task
    local cancel = scheduler:after(timeout, function()
      expired = true
      task:close()
    end)
    task = async.task(function()
      return deadline.call(scope, self._main, self)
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

function Run:execute()
  local ok, output = pcall(self._within_deadline, self)

  if ok then return { messages = self.messages, output = output, usage = self.usage:snapshot() } end

  if not errors.is(output) then error(output, 0) end
  if output.type == 'RunTimedOut' and deadline.current() then error(output, 0) end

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

function Run:record_interrupted(parts)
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
  local last = self.messages[#self.messages]
  local block = last and last.kind == 'response' and last.blocks[#last.blocks]

  if not block or last.finish_reason ~= 'length' or block.block_kind ~= 'tool-call' then return end

  if call and call.tool_call_id ~= block.tool_call_id then return end

  local args = block.args

  if args and args ~= '' and not arguments.syntax_error(args) then return end

  errors.raise('ToolCallTruncated', CUT_OFF)
end

function Run:_new_request()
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

function Run:_last_response_index()
  for index = #self.messages, 1, -1 do
    if self.messages[index].kind == 'response' then return index end
  end
end

function Run:_tool_calls(response)
  local calls = {}

  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'tool-call' then calls[#calls + 1] = block end
  end

  return calls
end

function Run:_answered_ids(index)
  local answered = {}

  for position = index + 1, #self.messages do
    for _, block in ipairs(self.messages[position].blocks) do
      if block.block_kind == 'tool-return' then answered[block.tool_call_id] = true end
    end
  end

  return answered
end

function Run:_resolution(kind, value)
  if kind == 'approval' then
    if value == true then return { approved = true } end

    if value == false then return { denied = 'The tool call was denied.' } end

    if value.deny ~= nil then return { denied = value.deny } end

    if value.approve ~= nil then return { approved = true, override_args = value.approve.override_args } end

    errors.raise('UserError', 'Invalid approval result: expected a boolean, an approval or a denial')
  end

  if type(value) == 'table' and value.retry ~= nil then return { retry = value.retry } end

  if type(value) == 'table' and value.fail ~= nil then return { fail = value.fail } end

  return { value = value }
end

function Run:_resume(index)
  local response = self.messages[index]
  local calls = self:_tool_calls(response)

  if #calls == 0 then
    errors.raise(
      'UserError',
      'Tool call results were provided, but the message history does not contain any unprocessed tool calls.'
    )
  end

  local given = self.deferred_results
  local resolutions, answered = {}, self:_answered_ids(index)

  for id, value in pairs(given.approvals or {}) do
    resolutions[id] = self:_resolution('approval', value)
  end

  for id, value in pairs(given.calls or {}) do
    resolutions[id] = self:_resolution('call', value)
  end

  for id in pairs(answered) do
    if resolutions[id] then
      errors.raise(
        'UserError',
        string.format('Tool call %q was already executed and its result cannot be overridden.', id)
      )
    end
  end

  local wanted = {}

  for _, call in ipairs(calls) do
    local kind = self.manager:kind_of(call.tool_name)

    if kind ~= 'output' and not answered[call.tool_call_id] then wanted[#wanted + 1] = call.tool_call_id end
  end

  for _, id in ipairs(wanted) do
    if not resolutions[id] then
      errors.raise('UserError', 'Tool call results need to be provided for all deferred tool calls.')
    end
  end

  return { response = response, calls = calls, resolutions = resolutions, answered = answered }
end

function Run:_pause_answered(index)
  if index == #self.messages then return nil end

  for position = index + 1, #self.messages do
    local message = self.messages[position]
    local namespace = message.kind == 'request' and message.metadata and message.metadata['__agent__']

    if not (namespace and namespace.deferred_pause == true) then return nil end
  end

  local answered = self:_answered_ids(index)
  local pending = false

  for _, call in ipairs(self:_tool_calls(self.messages[index])) do
    pending = pending or not answered[call.tool_call_id]
  end

  return pending and answered or nil
end

function Run:_first_node()
  local last = self.messages[#self.messages]
  local index = self:_last_response_index()

  if self.deferred_results ~= nil then
    if not index then
      errors.raise(
        'UserError',
        'Tool call results were provided, but the message history does not contain a `ModelResponse`.'
      )
    end

    local resume = self:_resume(index)

    return { tools = resume.calls, response = resume.response, options = resume, prompt = self.prompt }
  end

  if index and self.prompt == nil then
    local answered = self:_pause_answered(index)

    if answered then
      local response = self.messages[index]

      return { tools = self:_tool_calls(response), response = response, options = { answered = answered } }
    end
  end

  if last and last.kind == 'request' and self.prompt == nil then
    table.remove(self.messages)

    return {
      request = ModelRequest({
        blocks = last.blocks,
        run_id = last.run_id,
        conversation_id = last.conversation_id,
        metadata = last.metadata,
      }, self.env),
    }
  end

  if last and last.kind == 'response' and self.prompt == nil then return { response = last } end

  return { request = self:_new_request() }
end

function Run:_main()
  local node = self:_first_node()

  while true do
    if node.request then
      node = { response = self:_send(node.request) }
    elseif node.tools then
      node = self:_tool_node(node.response, node.tools, node.options, node.prompt)
    elseif node.response then
      node = self:_handle(node.response)
    else
      return node.final
    end
  end
end

function Run:_send(request)
  local agent = self.agent

  request.timestamp = types.now(self.env)
  request.run_id = request.run_id or self.run_id
  request.conversation_id = request.conversation_id or self.conversation_id
  self.messages[#self.messages + 1] = request
  self.manager:advance()
  request.instructions = agent.instructions
  self.limits:check_before_request(self.usage)
  agent.model:begin()

  local sent = { unpack(self.messages) }
  local options = { tools = agent:declarations() }

  self.step = self.step + 1
  if not self.on_event then
    local ok, response = pcall(agent.model.request, agent.model, sent, agent.settings, options)
    if ok then return self:_accept(response) end

    local partial = errors.is_provider(response) and response.partial_response
    if partial then
      partial.run_id = self.run_id
      partial.conversation_id = self.conversation_id
      partial.state = 'interrupted'
      self.messages[#self.messages + 1] = partial
    end
    error(response, 0)
  end

  local stream = Stream(self)
  options.stream = stream
  local ok, response = pcall(agent.model.request, agent.model, sent, agent.settings, options)
  if not ok then
    stream.response.state = 'interrupted'
    self.messages[#self.messages + 1] = stream.response
    error(response, 0)
  end
  if response ~= stream.response then
    stream.response.usage = response.usage
    for _, block in ipairs(response.blocks) do
      stream:start(block)
    end
  end
  stream:finish()
  return self:_accept(response)
end

function Run:_accept(response)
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

function Run:_actionable(response)
  for _, block in ipairs(response.blocks) do
    if block.block_kind ~= 'thinking' and not (block.block_kind == 'text' and block.content == '') then return true end
  end

  return false
end

function Run:_gather(response)
  local text, calls, files = '', {}, {}

  for _, block in ipairs(response.blocks) do
    if block.block_kind == 'text' then
      text = text .. block.content
    elseif block.block_kind == 'tool-call' then
      calls[#calls + 1] = block
    elseif block.block_kind == 'file' then
      files[#files + 1] = block.content
    end
  end

  return text, calls, files
end

function Run:apply_validators(output)
  for _, validator in ipairs(self.agent.output_validators) do
    local ok, result = pcall(validator, output.value)

    if not ok then error(errors.is(result) and result or errors.wrap(result), 0) end

    output.value = result
  end

  return output
end

function Run:_retry(content, cause)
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
  return { request = ModelRequest({ blocks = { block } }, self.env) }
end

function Run:_validated(output)
  local ok, result = pcall(self.apply_validators, self, output)

  if ok then return { final = result } end

  if errors.is(result) and result.type == 'ModelRetry' then return self:_retry(result.message, 'model_retry') end

  error(result, 0)
end

function Run:_structured_text(response, text)
  local processor = self.agent.output.text
  local instance, details = processor:validate(text)

  if not instance then
    if response.finish_reason == 'length' then
      for _, detail in ipairs(details) do
        if detail.type == 'json_invalid' then errors.raise('OutputTruncated', CUT_OFF_OUTPUT) end
      end
    end

    return nil, self:_retry(details, 'validation_error')
  end

  return processor:execute(instance), nil
end

function Run:_image(files)
  for _, file in ipairs(files) do
    if file.media_type:match('^image/') then
      return { kind = 'image', media_type = file.media_type, data = vim.base64.encode(file.data) }
    end
  end
end

function Run:_non_tool(response, text, files)
  local schema = self.agent.output

  if schema.allows_image then
    local image = self:_image(files)

    if image then return self:_validated(image) end
  end

  if schema.text and text ~= '' then
    if schema:is_structured_text() then
      local output, retry = self:_structured_text(response, text)

      if retry then return retry end

      return self:_validated(output)
    end

    return self:_validated(schema.text:process(text))
  end

  return self:_retry(schema:no_output_text(self.manager:has_tools()), 'no_output')
end

function Run:_try_output(output)
  local ok, result = pcall(self.apply_validators, self, output)

  if ok then return { output = result } end

  if errors.is(result) and result.type == 'ModelRetry' then return nil end

  error(result, 0)
end

function Run:_response_output(text, files)
  local schema = self.agent.output

  if schema.allows_image then
    local image = self:_image(files)

    if image then return self:_try_output(image) end
  end

  if schema:is_structured_text() and text ~= '' then
    local instance = schema.text:validate(text)

    if instance then return self:_try_output(schema.text:execute(instance)) end
  end
end

function Run:_tool_node(response, calls, options, prompt)
  options = options or {}

  if self.agent.end_strategy == 'early' and not options.resolutions and not options.final then
    local text, _, files = self:_gather(response)
    local plain = true

    for _, call in ipairs(calls) do
      local kind = self.manager:kind_of(call.tool_name)

      plain = plain and (kind == 'function' or kind == 'unknown')
    end

    if plain then options.final = self:_response_output(text, files) end
  end

  local result = ToolRound(self, calls, options):execute()

  if result.final then return self:_conclude(result.final, result.parts) end

  local blocks = result.parts

  if prompt ~= nil then
    blocks[#blocks + 1] = PromptBlock({ content = prompt, timestamp = types.now(self.env) }, self.env)
  end

  return { request = ModelRequest({ blocks = blocks }, self.env) }
end

function Run:_conclude(final, parts)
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

  return { final = final.output }
end

function Run:_handle(response)
  local schema = self.agent.output

  if not self:_actionable(response) then
    if response.finish_reason == 'length' then errors.raise('OutputTruncated', TRUNCATED) end

    if response.finish_reason == 'content_filter' then errors.raise('ContentFiltered', 'Content filter triggered.') end

    if schema.allows_none then return self:_validated({ kind = 'none' }) end
  end

  local text, calls, files = self:_gather(response)

  if #calls > 0 then return self:_tool_node(response, calls, nil, nil) end

  return self:_non_tool(response, text, files)
end

return Run
