local async = require('core.async')
local Object = require('core.Object')
local errors = require('agent.errors')
local suspend = require('agent.suspend')
local deadline = require('agent.run.deadline')
local types = require('agent.schema.types')
local render = require('agent.messages.render')
local arguments = require('agent.tools.arguments')
local ToolReturn = require('agent.tools.ToolReturn')
local PromptBlock = require('agent.messages.PromptBlock')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')
local ToolRetryInfo = require('agent.messages.retry').ToolRetryInfo

local TIMED_OUT = {}

---@class agent.tools.ToolManager : core.Object
---@field tools table<string, agent.tools.Tool>
---@field schema agent.output.Schema
---@field default_max_retries integer
---@field output_retries integer
---@field tool_timeout? number
---@field scheduler table
---@field usage agent.Usage
---@field env table
---@field retries table<string, integer>
---@field failed table<string, boolean>
---@field succeeded table<string, boolean>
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
    output_retries = options.output_retries or 1,
    tool_timeout = options.tool_timeout,
    scheduler = options.scheduler,
    usage = options.usage,
    env = options.env,
    retries = {},
    failed = {},
    succeeded = {},
  }
end

function ToolManager:has_tools()
  return next(self.tools) ~= nil
end

function ToolManager:get_tool_execution_kind(name)
  if self.schema.tools[name] then return 'output' end

  local tool = self.tools[name]

  if not tool then return 'unknown' end

  return tool:get_execution_kind()
end

function ToolManager:is_sequential(name)
  local tool = self.tools[name]

  return tool ~= nil and tool.sequential
end

function ToolManager:advance_tool_retry_state()
  local carried = {}

  for name, count in pairs(self.retries) do
    if not self.succeeded[name] then carried[name] = count end
  end

  for name in pairs(self.failed) do
    carried[name] = (self.retries[name] or 0) + 1
  end

  self.retries, self.failed, self.succeeded = carried, {}, {}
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
  if self.schema.tools[call.tool_name] then return self.output_retries end

  local tool = self.tools[call.tool_name]

  return tool and tool.max_retries or self.default_max_retries
end

function ToolManager:_handle_retry(call, content, cause)
  local name, budget = call.tool_name, self:_get_retry_limit(call)
  local used = self.retries[name] or 0

  if used >= budget then
    errors.raise('ModelMisbehavior', string.format('Tool \'%s\' exceeded max retries count of %d.', name, budget))
  end

  self.failed[name] = true

  local retry = ToolRetryInfo({ cause = cause, attempt = used + 1, max_retries = budget }, self.env)

  return self:_build_tool_return(call, 'retried', content, { retry = retry })
end

function ToolManager:_collect_available()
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

function ToolManager:_reject_unknown(call)
  local names = self:_collect_available()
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

function ToolManager:_decode(tool, raw)
  if tool.validator then return tool.validator:check(raw) end

  local args, detail = arguments.decode(raw)

  if args then return args, nil end

  return nil, { detail }
end

function ToolManager:validate(call, options)
  options = options or {}

  local tool = self.tools[call.tool_name]

  if not tool then
    return { call = call, failure = self:_handle_retry(call, self:_reject_unknown(call), 'unknown_tool') }
  end

  local raw = options.override_arguments
  local args, details = self:_decode(tool, raw == nil and call.args or raw)

  if not args then return { call = call, failure = self:_handle_retry(call, details, 'validation_error') } end

  local validated = { call = call, tool = tool, arguments = args }

  if tool.check then
    local ok, err = pcall(tool.check, args)

    if not ok then
      if errors.is(err) and err.type == 'ModelRetry' then
        return { call = call, failure = self:_handle_retry(call, err.message, 'model_retry') }
      end

      if errors.is(err) and err.type == 'Deferred' then
        validated.deferral = err
      else
        error(errors.wrap(err), 0)
      end
    end
  end

  return validated
end

function ToolManager:validate_output(call)
  local entry = self.schema.tools[call.tool_name]
  local semantic, details = entry.processor:validate(call.args == nil and {} or call.args)

  if not semantic then
    return { call = call, entry = entry, failure = self:_handle_retry(call, details, 'validation_error') }
  end

  return { call = call, entry = entry, value = semantic }
end

function ToolManager:is_output_args_valid(call)
  local entry = self.schema.tools[call.tool_name]

  return entry ~= nil and entry.processor:validate(call.args == nil and {} or call.args) ~= nil
end

function ToolManager:execute_output(validated, run)
  local call = validated.call
  local ok, result = pcall(function()
    return run:apply_output_validators(validated.entry.processor:execute(validated.value))
  end)

  if ok then
    self.succeeded[call.tool_name] = true

    return result, nil
  end

  if errors.is(result) and result.type == 'ModelRetry' then
    return nil, self:_handle_retry(call, result.message, 'model_retry')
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
  if resolution.denied then return { self:_build_tool_return(call, 'denied', resolution.denied) }, nil end

  if resolution.fail then return { self:_build_tool_return(call, 'failed', resolution.fail) }, nil end

  if resolution.retry then
    local retry = ToolRetryInfo({ cause = 'model_retry' }, self.env)

    return { self:_build_tool_return(call, 'retried', resolution.retry, { retry = retry }) }, nil
  end

  return { self:_build_tool_return(call, 'success', resolution.value) }, nil
end

function ToolManager:_mark_succeeded(call, value)
  self.usage.tool_calls = self.usage.tool_calls + 1
  self.succeeded[call.tool_name] = true

  if type(value) == 'table' and getmetatable(value) == ToolReturn then
    local block = self:_build_tool_return(call, 'success', value.value, { metadata = value.metadata })
    local user

    if value.content and value.content ~= '' then
      user = PromptBlock({ content = value.content, timestamp = types.now(self.env) }, self.env)
    end

    return { block }, user
  end

  return { self:_build_tool_return(call, 'success', value) }, nil
end

function ToolManager:call(validated, stop, resolution)
  if validated.failure then return { validated.failure }, nil end

  if resolution and not resolution.approved then return self:_apply_resolution(validated.call, resolution) end

  if validated.deferral then error(validated.deferral, 0) end

  local call, tool = validated.call, validated.tool
  local outcome = self:_execute(tool, validated)

  if stop and stop.stopped then return nil, nil end

  if outcome == TIMED_OUT then
    local message =
      string.format('Timed out after %s seconds.', self:_format_seconds(tool.timeout or self.tool_timeout))

    return { self:_handle_retry(call, message, 'model_retry') }, nil
  end

  if not outcome.ok then
    local err = outcome.value

    if errors.is(err) and err.type == 'ModelRetry' then
      return { self:_handle_retry(call, err.message, 'model_retry') }, nil
    end

    if errors.is(err) and err.type == 'ToolDenied' then
      return { self:_build_tool_return(call, 'denied', err.message) }, nil
    end

    if errors.is(err) and err.type == 'ToolFailed' then
      return { self:_build_tool_return(call, 'failed', err.message) }, nil
    end

    if errors.is(err) and err.type == 'RunTimedOut' then
      local message = 'The sub-agent run was cancelled: ' .. err.message
      return { self:_build_tool_return(call, 'failed', message) }, nil
    end

    error(errors.wrap(err), 0)
  end

  return self:_mark_succeeded(call, outcome.value)
end

return ToolManager
