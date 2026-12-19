local async = require('core.async')
local Agent = require('agent.Agent')
local json = require('core.utils.json')
local observe = require('agent.testing.observe')
local history = require('agent.testing.history')
local registry = require('agent.testing.outputs')
local scripted = require('agent.testing.scripted')
local FakeModel = require('agent.models.FakeModel')
local FallbackModel = require('agent.models.FallbackModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local testing = { validate_function_args = true }

function testing._build_model(spec, env)
  local script = { requests = 0 }
  local primary = FakeModel({ name = 'model-0', turns = spec.turns, script = script, leader = true, env = env })

  if not spec.fallback or #spec.fallback == 0 then return primary end

  local chain = { primary }

  for index, fallback in ipairs(spec.fallback) do
    chain[#chain + 1] = FakeModel({ name = 'model-' .. index, turns = fallback.turns, script = script, env = env })
  end

  return FallbackModel(chain, env)
end

function testing._build_agent(scenario, env, scheduler, deferral_metadata)
  local options = {
    scheduler = scheduler,
    env = env,
    validate = testing.validate_function_args,
    deferral_metadata = deferral_metadata,
  }
  local config = scenario.agent
  local tools = {}

  for index, spec in ipairs(scenario.tools or {}) do
    tools[index] = scripted.build_tool(spec, options)
  end

  local validators = {}

  if config.validator then validators[1] = scripted.build_validator(config.validator) end

  return Agent({
    model = testing._build_model(scenario.model, env),
    tools = tools,
    output = registry.build(config.output, env),
    output_validators = validators,
    instructions = config.instructions,
    system_prompt = config.system_prompt,
    end_strategy = config.end_strategy,
    tool_execution_mode = config.parallel,
    max_retries = config.retries,
    tool_timeout = config.tool_timeout,
    scheduler = scheduler,
    env = env,
  })
end

function testing._run_options(spec, index, previous, env)
  local options = {
    run_id = 'run-' .. index,
    conversation_id = 'conv-1',
    usage = spec.usage,
    usage_limits = spec.usage_limits,
  }

  if spec.history == 'previous' then
    options.history = previous and previous.history or {}
  elseif spec.history then
    options.history = history.build(spec.history, env)
  end

  return options
end

function testing._convert_resolutions(deferred_results, pending)
  local resolutions, requirements = {}, {}

  for _, item in ipairs(pending) do
    requirements[item.tool_call_id] = item.requirement.kind
  end

  for id, value in pairs(deferred_results.approvals or {}) do
    if type(value) == 'boolean' then
      resolutions[id] = { kind = 'approval', approved = value }
    elseif value.deny ~= nil then
      resolutions[id] = { kind = 'approval', approved = false, reason = value.deny }
    elseif value.approve then
      resolutions[id] = { kind = 'approval', approved = true, arguments = value.approve.override_args }
    end
  end

  for id, value in pairs(deferred_results.calls or {}) do
    if type(value) == 'table' and value.retry ~= nil then
      resolutions[id] = { kind = 'retry', message = value.retry }
    elseif type(value) == 'table' and value.fail ~= nil then
      resolutions[id] = { kind = 'failure', message = value.fail }
    else
      resolutions[id] = { kind = requirements[id] or 'external_result', value = value }
    end
  end

  return resolutions
end

function testing.play(scenario, env)
  local scheduler = VirtualScheduler()
  local deferral_metadata = {}
  local agent = testing._build_agent(scenario, env, scheduler, deferral_metadata)
  local runs, previous = {}, nil
  local paused_records = {}

  for index, spec in ipairs(scenario.runs) do
    local options = testing._run_options(spec, index, previous, env)
    local events
    local calls_by_id = {}
    if spec.entry == 'stream' then
      events = {}
      options.on_event = function(event)
        events[#events + 1] = observe.dump_event(event, calls_by_id, deferral_metadata)
      end
    end
    local task = async.run(function()
      local prompt = spec.prompt

      if prompt == json.null then prompt = nil end

      if spec.deferred_results and previous and previous.pending_tool_calls then
        options.prompt = prompt
        local resolutions = testing._convert_resolutions(spec.deferred_results, previous.pending_tool_calls)
        return agent:resume(previous, resolutions, options)
      end
      return agent:run(prompt, options)
    end)

    scheduler:drive(task)

    local ok, result = task:pwait(0)

    if not ok then error(result, 0) end

    local preceding_usage = spec.deferred_results and previous and previous.pending_tool_calls and previous.usage
    runs[index] = observe.run(result, events, paused_records, preceding_usage, spec.usage, deferral_metadata)
    previous = result

    if result.error then break end
  end

  return runs
end

return testing
