local async = require('core.async')
local Run = require('agent.run.Run')
local Usage = require('agent.Usage')
local Object = require('core.Object')
local outputs = require('agent.output')
local object = require('core.utils.object')
local Scheduler = require('agent.Scheduler')
local default_env = require('agent.schema.env')
local errors = require('agent.errors')
local pause = require('agent.run.pause')
local ToolManager = require('agent.tools.ToolManager')

---@class agent.Agent : core.Object
---@field model agent.models.Model
---@field tools agent.tools.Tool[]
---@field output agent.output.Schema
---@field output_validators function[]
---@field instructions? string
---@field system_prompt? string
---@field end_strategy 'graceful'|'early'|'exhaustive'
---@field tool_execution_mode 'parallel'|'sequential'|'ordered'
---@field max_retries { tools: integer, output: integer }
---@field tool_timeout? number
---@field scheduler agent.Scheduler
---@field settings? table
---@field env table
---@field _resumed_pause_ids table<string, boolean>
local Agent = Object:extend()

function Agent:constructor(options)
  local max_retries = options.max_retries or {}
  local registry = ToolManager.build_index(options.tools)
  local tools = registry.ordered

  return {
    model = options.model,
    tools = tools,
    output = options.output or outputs.build_text(),
    output_validators = options.output_validators or {},
    instructions = options.instructions,
    system_prompt = options.system_prompt,
    end_strategy = options.end_strategy or 'graceful',
    tool_execution_mode = options.tool_execution_mode or options.tool_execution or 'parallel',
    max_retries = { tools = max_retries.tools or 1, output = max_retries.output or 1 },
    tool_timeout = options.tool_timeout,
    scheduler = options.scheduler or Scheduler(),
    settings = options.settings,
    env = options.env or default_env,
    _resumed_pause_ids = {},
  }
end

function Agent:collect_declarations()
  local registry = ToolManager.build_index(self.tools)
  local tools = registry.ordered
  local out = {}

  for _, tool in ipairs(tools) do
    if tool.declaration ~= nil then out[#out + 1] = tool.declaration end
  end

  return out
end

function Agent:run(prompt, options)
  local run_options = object.extend({}, options or {})
  run_options.prompt = prompt
  run_options.resume = nil

  return Run(self, run_options):execute()
end

function Agent:_collect_tool_names()
  local by_name = ToolManager.build_index(self.tools).by_name
  local names = {}

  for name in pairs(by_name) do
    names[name] = true
  end

  return names
end

function Agent:_build_failed_resume(paused, message)
  local history = type(paused) == 'table' and type(paused.history) == 'table' and paused.history or {}

  local carried_usage = type(paused) == 'table' and paused.usage
  local usage = Usage(type(carried_usage) == 'table' and carried_usage or nil):snapshot()

  return { status = 'failed', history = history, usage = usage, error = { kind = 'InputRejected', message = message } }
end

---@param paused agent.run.Paused
---@param resolutions table<string, agent.tools.ToolResolution>
---@return agent.run.Result
function Agent:resume(paused, resolutions, options)
  local ok, plan = pcall(pause.prepare_resume, paused, resolutions or {}, self:_collect_tool_names())

  if not ok then
    if not errors.is(plan) then error(plan, 0) end

    return self:_build_failed_resume(paused, plan.message)
  end

  local pause_id = paused.resume_state.pause_id
  if self._resumed_pause_ids[pause_id] then
    return self:_build_failed_resume(paused, 'This pause was already resumed.')
  end
  self._resumed_pause_ids[pause_id] = true
  if options and options.consume_pause then
    local consumed, problem = pcall(options.consume_pause, pause_id)
    if not consumed then
      self._resumed_pause_ids[pause_id] = nil
      error(problem, 0)
    end
  end

  local run_options = object.extend({}, options or {}, { resume = plan, history = paused.history })
  run_options.consume_pause = nil

  return Run(self, run_options):execute()
end

function Agent:start(prompt, options, callback)
  return async.run(function()
    return self:run(prompt, options)
  end, callback)
end

return Agent
