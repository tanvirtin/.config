local async = require('core.async')
local Agent = require('agent.Agent')
local observe = require('agent.testing.observe')
local history = require('agent.testing.history')
local registry = require('agent.testing.outputs')
local scripted = require('agent.testing.scripted')
local FakeModel = require('agent.models.FakeModel')
local FallbackModel = require('agent.models.FallbackModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local testing = { validate_function_args = true }

local function build_model(spec, env)
  local script = { requests = 0 }
  local primary = FakeModel({ name = 'model-0', turns = spec.turns, script = script, leader = true, env = env })

  if not spec.fallback or #spec.fallback == 0 then return primary end

  local chain = { primary }

  for index, fallback in ipairs(spec.fallback) do
    chain[#chain + 1] = FakeModel({ name = 'model-' .. index, turns = fallback.turns, script = script, env = env })
  end

  return FallbackModel(chain, env)
end

local function build_agent(scenario, env, scheduler)
  local options = { scheduler = scheduler, env = env, validate = testing.validate_function_args }
  local config = scenario.agent
  local tools = {}

  for index, spec in ipairs(scenario.tools or {}) do
    tools[index] = scripted.build_tool(spec, options)
  end

  local validators = {}

  if config.validator then validators[1] = scripted.build_validator(config.validator) end

  return Agent({
    model = build_model(scenario.model, env),
    tools = tools,
    output = registry.build(config.output, env),
    output_validators = validators,
    instructions = config.instructions,
    system_prompt = config.system_prompt,
    end_strategy = config.end_strategy,
    parallel = config.parallel,
    retries = config.retries,
    tool_timeout = config.tool_timeout,
    scheduler = scheduler,
    env = env,
  })
end

local function run_options(spec, index, previous, env)
  local options = {
    run_id = 'run-' .. index,
    conversation_id = 'conv-1',
    usage = spec.usage,
    usage_limits = spec.usage_limits,
    deferred_results = spec.deferred_results,
  }

  if spec.history == 'previous' then
    options.history = previous or {}
  elseif spec.history then
    options.history = history.build(spec.history, env)
  end

  return options
end

function testing.play(scenario, env)
  local scheduler = VirtualScheduler()
  local agent = build_agent(scenario, env, scheduler)
  local runs, previous = {}, nil

  for index, spec in ipairs(scenario.runs) do
    local options = run_options(spec, index, previous, env)
    local events
    if spec.entry == 'stream' then
      events = {}
      options.on_event = function(event)
        events[#events + 1] = observe.dump_event(event)
      end
    end
    local task = async.run(function()
      local prompt = spec.prompt

      if prompt == vim.NIL then prompt = nil end

      return agent:run(prompt, options)
    end)

    scheduler:drive(task)

    local ok, result = task:pwait(0)

    if not ok then error(result, 0) end

    runs[index] = observe.run(result, events)
    previous = result.messages

    if result.error then break end
  end

  return runs
end

return testing
