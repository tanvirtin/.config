local errors = require('agent.errors')
local Tool = require('agent.tools.Tool')
local types = require('agent.schema.types')
local Model = require('agent.schema.Model')
local json = require('core.utils.json')
local Validator = require('agent.tools.Validator')
local ToolReturn = require('agent.tools.ToolReturn')
local deferral = require('agent.tools.deferral')

local scripted = {}

local FIELD_TYPES = { int = types.int, str = types.str, float = types.float, bool = types.bool }

function scripted._pick(list, index)
  if not list or #list == 0 then return nil end

  return list[math.min(index, #list)]
end

function scripted.build_model(schema)
  local class = Model:extend()
  local fields = {}

  for name, kind in pairs(schema or {}) do
    fields[name] = FIELD_TYPES[kind]
  end

  class.fields = fields

  return class
end

function scripted._raise_deferral(kind, metadata, call, options)
  if options.deferral_metadata then options.deferral_metadata[call.tool_call_id] = metadata end

  if kind == 'approval' then deferral.request_approval() end

  if kind == 'external' then deferral.request_external_result() end

  if kind == 'question' then deferral.request_user_answer(json.encode(metadata or json.empty_object())) end

  error('Unknown scripted deferral kind: ' .. tostring(kind), 0)
end

function scripted._apply_behavior(behavior, call, options)
  if behavior['retry'] ~= nil then errors.raise('RetryRequested', behavior.retry) end

  if behavior['fail'] ~= nil then errors.raise('ToolFailed', behavior.fail) end

  if behavior['raise'] ~= nil then errors.raise('ToolRaised', behavior.raise) end

  if behavior['defer'] ~= nil then
    scripted._raise_deferral(behavior.defer.kind or 'external', behavior.defer.metadata, call, options)
  end

  if behavior['approval'] ~= nil then scripted._raise_deferral('approval', behavior.approval, call, options) end

  if behavior.content ~= nil or behavior.metadata ~= nil then
    return ToolReturn({ value = behavior['return'], content = behavior.content, metadata = behavior.metadata })
  end

  return behavior['return']
end

function scripted._build_args_check(spec, options)
  local check = spec.args_check

  if not check then return nil end

  local when = check.when or 99

  return function(args, call)
    if args.a ~= when then return end

    if check.retry then errors.raise('RetryRequested', check.retry) end

    if check.approval ~= nil then scripted._raise_deferral('approval', check.approval, call, options) end

    if check.defer ~= nil then scripted._raise_deferral('external', check.defer, call, options) end
  end
end

function scripted.build_tool(spec, options)
  local started = 0
  local validator

  if options.validate and spec.schema then validator = Validator(scripted.build_model(spec.schema), options.env) end

  return Tool({
    name = spec.name,
    max_retries = spec.max_retries,
    sequential = spec.sequential,
    requires_approval = spec.requires_approval,
    timeout = spec.timeout,
    check = scripted._build_args_check(spec, options),
    validator = validator,
    run = function(_, call)
      started = started + 1

      local index = started
      local ticks = scripted._pick(spec.ticks, index) or 0

      options.scheduler:sleep(ticks)

      return scripted._apply_behavior(scripted._pick(spec.calls, index) or {}, call, options)
    end,
  })
end

function scripted.build_validator(steps)
  local attempt = 0

  return function(value)
    attempt = attempt + 1

    local step = scripted._pick(steps, attempt) or 'accept'

    if type(step) == 'table' and step.retry then errors.raise('RetryRequested', step.retry) end

    if type(step) == 'table' and step['raise'] then errors.raise('ToolRaised', step['raise']) end

    return value
  end
end

function scripted.describe_x(instance)
  if instance.x == 13 then errors.raise('RetryRequested', 'unlucky number') end

  return 'got ' .. tostring(instance.x)
end

return scripted
