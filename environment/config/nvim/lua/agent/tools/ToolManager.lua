local async = require('core.async')
local Object = require('core.Object')
local errors = require('agent.errors')
local suspend = require('agent.suspend')
local deadline = require('agent.run.deadline')
local types = require('agent.schema.types')
local render = require('agent.messages.render')
local arguments = require('agent.tools.arguments')
local deferral = require('agent.tools.deferral')
local ToolReturn = require('agent.tools.ToolReturn')
local PromptBlock = require('agent.messages.PromptBlock')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')
local ToolRetryInfo = require('agent.messages.retry').ToolRetryInfo

local TIMED_OUT = {}

---@class agent.tools.ToolManager : core.Object
---@field tools table<string, agent.tools.Tool>
---@field schema agent.output.Schema
---@field default_max_retries integer
---@field tool_timeout? number
---@field scheduler table
---@field usage agent.Usage
---@field env table
---@field tool_retries_used table<string, integer>
---@field tools_failed_this_round table<string, boolean>
---@field tools_succeeded_this_round table<string, boolean>
local ToolManager = Object:extend()

function ToolManager:constructor(options)
  local tools = {}

  for _, tool in ipairs(options.tools or {}) do
    tools[tool.name] = tool
  end

  return {
    tools = tools,
    schema = options.schema or { tools = {} },
    default_max_retries = options.default_max_retries or 1,
    tool_timeout = options.tool_timeout,
    scheduler = options.scheduler,
    usage = options.usage,
    env = options.env,
    tool_retries_used = {},
    tools_failed_this_round = {},
    tools_succeeded_this_round = {},
  }
end

function ToolManager:snapshot_retry_state()
  return {
    tool_retries_used = vim.deepcopy(self.tool_retries_used),
    tools_failed_this_round = vim.deepcopy(self.tools_failed_this_round),
    tools_succeeded_this_round = vim.deepcopy(self.tools_succeeded_this_round),
  }
end

function ToolManager:restore_retry_state(state)
  self.tool_retries_used = vim.deepcopy(state.tool_retries_used)
  self.tools_failed_this_round = vim.deepcopy(state.tools_failed_this_round)
  self.tools_succeeded_this_round = vim.deepcopy(state.tools_succeeded_this_round)
end

function ToolManager:has_tools()
  return next(self.tools) ~= nil
end

function ToolManager:get_tool_call_route(name)
  if self.schema.tools[name] then return 'output' end

  local tool = self.tools[name]

  if not tool then return 'unknown' end

  return tool:get_required_resolution_kind() or 'function'
end

function ToolManager:is_sequential(name)
  local tool = self.tools[name]

  return tool ~= nil and tool.sequential
end

function ToolManager:advance_tool_retry_state()
  local carried = {}

  for name, count in pairs(self.tool_retries_used) do
    if not self.tools_succeeded_this_round[name] then carried[name] = count end
  end

  for name in pairs(self.tools_failed_this_round) do
    carried[name] = (self.tool_retries_used[name] or 0) + 1
  end

  self.tool_retries_used, self.tools_failed_this_round, self.tools_succeeded_this_round = carried, {}, {}
end

function ToolManager:_build_tool_return(call, outcome, content, extra)
  local block = {
    tool_name = call.tool_name,
    content = content,
    tool_call_id = call.tool_call_id,
    tool_kind = call.tool_kind,
    ui_visibility = call.ui_visibility,
    outcome = outcome,
    timestamp = types.now(self.env),
  }

  for key, value in pairs(extra or {}) do
    block[key] = value
  end

  return ToolReturnBlock(block, self.env)
end

function ToolManager:_get_retry_limit(call)
  local tool = self.tools[call.tool_name]

  return tool and tool.max_retries or self.default_max_retries
end

function ToolManager:_handle_retry(call, content, cause)
  local name, budget = call.tool_name, self:_get_retry_limit(call)
  local used = self.tool_retries_used[name] or 0

  if used >= budget then
    errors.raise('ModelMisbehaved', string.format('Tool \'%s\' exceeded max retries count of %d.', name, budget))
  end

  self.tools_failed_this_round[name] = true

  local retry = ToolRetryInfo({ cause = cause, attempt = used + 1, max_retries = budget }, self.env)

  return self:_build_tool_return(call, 'retried', content, { retry = retry })
end

function ToolManager:_collect_available_tool_names()
  local names = {}

  for name in pairs(self.tools) do
    names[#names + 1] = name
  end

  for name in pairs(self.schema.tools) do
    names[#names + 1] = name
  end

  table.sort(names)

  return names
end

function ToolManager:_describe_unknown_tool(call)
  local names = self:_collect_available_tool_names()
  local available = 'No tools available.'

  if #names > 0 then
    local quoted = {}

    for index, name in ipairs(names) do
      quoted[index] = '\'' .. name .. '\''
    end

    available = 'Available tools: ' .. table.concat(quoted, ', ')
  end

  return string.format('Unknown tool name: \'%s\'. %s', call.tool_name, available)
end

function ToolManager:_validate_arguments(tool, raw_arguments)
  if tool.validator then return tool.validator:check(raw_arguments) end

  local decoded, detail = arguments.decode(raw_arguments)

  if decoded then return decoded, nil end

  return nil, { detail }
end

function ToolManager:validate(call, options)
  options = options or {}

  local tool = self.tools[call.tool_name]

  if not tool then
    local message = self:_describe_unknown_tool(call)
    return { call = call, failure = self:_handle_retry(call, message, 'unknown_tool') }
  end

  local approved_arguments = options.approved_arguments
  local raw_arguments = approved_arguments and vim.deepcopy(approved_arguments) or options.override_arguments
  if raw_arguments == nil then raw_arguments = call.raw_arguments end
  local validated_arguments, details = self:_validate_arguments(tool, raw_arguments)

  if not validated_arguments then
    return { call = call, failure = self:_handle_retry(call, details, 'validation_error') }
  end

  local validated = { call = call, tool = tool, arguments = validated_arguments }

  if tool.check then
    local ok, err = pcall(tool.check, validated_arguments, call)

    if not ok then
      if errors.is(err) and err.kind == 'RetryRequested' then
        return { call = call, failure = self:_handle_retry(call, err.message, 'model_retry') }
      end

      if errors.is(err) and err.kind == 'Deferred' then
        validated.deferral = err
      else
        error(errors.wrap(err), 0)
      end
    end
  end

  if approved_arguments and not vim.deep_equal(approved_arguments, validated_arguments) then
    local message = 'Tool arguments changed after approval. Request approval again.'
    return { call = call, failure = self:_build_tool_return(call, 'denied', message) }
  end

  return validated
end

function ToolManager:_build_output_retry(run, call, content, cause)
  local attempt, budget = run:advance_output_retry()
  if attempt > budget then
    errors.raise('ModelMisbehaved', string.format('Exceeded maximum output retries (%d)', budget))
  end

  local retry = ToolRetryInfo({ cause = cause, attempt = attempt, max_retries = budget }, self.env)
  return self:_build_tool_return(call, 'retried', content, { retry = retry })
end

function ToolManager:validate_output(call, run)
  local entry = self.schema.tools[call.tool_name]
  local semantic, details = entry.processor:validate(call.raw_arguments == nil and {} or call.raw_arguments)

  if not semantic then
    return { call = call, entry = entry, failure = self:_build_output_retry(run, call, details, 'validation_error') }
  end

  return { call = call, entry = entry, value = semantic }
end

function ToolManager:is_output_args_valid(call)
  local entry = self.schema.tools[call.tool_name]

  return entry ~= nil and entry.processor:validate(call.raw_arguments == nil and {} or call.raw_arguments) ~= nil
end

function ToolManager:execute_output(validated, run)
  local call = validated.call
  local ok, result = pcall(function()
    return run:apply_output_validators(validated.entry.processor:execute(validated.value))
  end)

  if ok then return result, nil end

  if errors.is(result) and result.kind == 'RetryRequested' then
    return nil, self:_build_output_retry(run, call, result.message, 'model_retry')
  end

  error(result, 0)
end

function ToolManager:_call_protected(tool, validated, scope)
  scope = scope or deadline.get_current()
  local ok, value = deadline.call(scope, tool.run, validated.arguments, validated.call, deadline.build_context(scope))

  return { ok = ok, value = value }
end

function ToolManager:_call_raced(tool, validated, timeout)
  local scope = deadline.get_current()
  return suspend.wait(function(done)
    local settled, cancel_timer, task = false, nil, nil

    local function finish(outcome)
      if settled then return end

      settled = true

      done(outcome)
    end

    local cancel_start = self.scheduler:schedule_after(0, function()
      task = async.task(function()
        return self:_call_protected(tool, validated, scope)
      end)
      task:on_complete(function(err, outcome)
        task = nil
        if not err then finish(outcome) end
      end)

      if not settled then
        cancel_timer = self.scheduler:schedule_after(timeout, function()
          finish(TIMED_OUT)
        end)
      end
    end)

    return {
      close = function(_, closed)
        settled = true
        cancel_start()
        if cancel_timer then cancel_timer() end
        if task then return task:close(closed) end
        closed()
      end,
    }
  end)
end

function ToolManager:_format_seconds(value)
  if value % 1 == 0 then return string.format('%d.0', value) end

  return render.format_number(value)
end

function ToolManager:_execute(tool, validated)
  local timeout = tool.timeout or self.tool_timeout

  if not timeout then return self:_call_protected(tool, validated) end

  return self:_call_raced(tool, validated, timeout)
end

function ToolManager:_apply_resolution(call, resolution)
  local kind = resolution.kind

  if kind == 'approval' then
    return { self:_build_tool_return(call, 'denied', resolution.reason or deferral.DENIED) }, nil
  end

  if kind == 'failure' then return { self:_build_tool_return(call, 'failed', resolution.message) }, nil end

  if kind == 'retry' then
    local retry = ToolRetryInfo({ cause = 'model_retry' }, self.env)

    return { self:_build_tool_return(call, 'retried', resolution.message, { retry = retry }) }, nil
  end

  return { self:_build_tool_return(call, 'success', resolution.value) }, nil
end

function ToolManager:_mark_succeeded(call, value)
  self.usage.tool_calls = self.usage.tool_calls + 1
  self.tools_succeeded_this_round[call.tool_name] = true

  if type(value) == 'table' and getmetatable(value) == ToolReturn then
    local block = self:_build_tool_return(call, 'success', value.value, { metadata = value.metadata })
    local prompt_block

    if value.content and value.content ~= '' then
      prompt_block = PromptBlock({ content = value.content, timestamp = types.now(self.env) }, self.env)
    end

    return { block }, prompt_block
  end

  return { self:_build_tool_return(call, 'success', value) }, nil
end

function ToolManager:_handle_execution_error(call, err)
  local kind = errors.is(err) and err.kind

  if kind == 'RetryRequested' then return { self:_handle_retry(call, err.message, 'model_retry') }, nil end
  if kind == 'ToolDenied' then return { self:_build_tool_return(call, 'denied', err.message) }, nil end
  if kind == 'ToolFailed' then return { self:_build_tool_return(call, 'failed', err.message) }, nil end

  if kind == 'RunTimedOut' then
    local message = 'The sub-agent run was cancelled: ' .. err.message

    return { self:_build_tool_return(call, 'failed', message) }, nil
  end

  error(errors.wrap(err), 0)
end

function ToolManager:call(validated, stop, resolution)
  if validated.failure then return { validated.failure }, nil end

  if resolution and not deferral.is_approved(resolution) then
    return self:_apply_resolution(validated.call, resolution)
  end

  if validated.deferral then error(validated.deferral, 0) end

  local call, tool = validated.call, validated.tool
  local outcome = self:_execute(tool, validated)

  if stop and stop.stopped then return nil, nil end

  if outcome == TIMED_OUT then
    local message =
      string.format('Timed out after %s seconds.', self:_format_seconds(tool.timeout or self.tool_timeout))

    return { self:_handle_retry(call, message, 'model_retry') }, nil
  end

  if not outcome.ok then return self:_handle_execution_error(call, outcome.value) end

  return self:_mark_succeeded(call, outcome.value)
end

return ToolManager
