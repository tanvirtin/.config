local errors = require('agent.errors')
local Tool = require('agent.tools.Tool')
local types = require('agent.schema.types')
local Model = require('agent.schema.Model')
local Validator = require('agent.tools.Validator')
local ToolReturn = require('agent.tools.ToolReturn')

local scripted = {}

local FIELD_TYPES = { int = types.int, str = types.str, float = types.float, bool = types.bool }

local function pick(list, index)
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

local function raise_deferral(kind, metadata)
  errors.raise('Deferred', 'deferred', { kind = kind, metadata = metadata })
end

local function apply_behavior(behavior)
  if behavior['retry'] ~= nil then errors.raise('ModelRetry', behavior.retry) end

  if behavior['fail'] ~= nil then errors.raise('ToolFailed', behavior.fail) end

  if behavior['raise'] ~= nil then errors.raise('ToolRaised', behavior.raise) end

  if behavior['defer'] ~= nil then raise_deferral(behavior.defer.kind or 'external', behavior.defer.metadata) end

  if behavior['approval'] ~= nil then raise_deferral('approval', behavior.approval) end

  if behavior.content ~= nil or behavior.metadata ~= nil then
    return ToolReturn({ value = behavior['return'], content = behavior.content, metadata = behavior.metadata })
  end

  return behavior['return']
end

local function build_args_check(spec)
  local check = spec.args_check

  if not check then return nil end

  local when = check.when or 99

  return function(args)
    if args.a ~= when then return end

    if check.retry then errors.raise('ModelRetry', check.retry) end

    if check.approval ~= nil then raise_deferral('approval', check.approval) end

    if check.defer ~= nil then raise_deferral('external', check.defer) end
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
    check = build_args_check(spec),
    validator = validator,
    run = function()
      started = started + 1

      local index = started
      local ticks = pick(spec.ticks, index) or 0

      options.scheduler:sleep(ticks)

      return apply_behavior(pick(spec.calls, index) or {})
    end,
  })
end

function scripted.build_validator(steps)
  local attempt = 0

  return function(value)
    attempt = attempt + 1

    local step = pick(steps, attempt) or 'accept'

    if type(step) == 'table' and step.retry then errors.raise('ModelRetry', step.retry) end

    if type(step) == 'table' and step['raise'] then errors.raise('ToolRaised', step['raise']) end

    return value
  end
end

function scripted.describe_x(instance)
  if instance.x == 13 then errors.raise('ModelRetry', 'unlucky number') end

  return 'got ' .. tostring(instance.x)
end

return scripted
