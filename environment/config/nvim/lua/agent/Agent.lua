local async = require('core.async')
local Run = require('agent.run.Run')
local Object = require('core.Object')
local outputs = require('agent.output')
local Scheduler = require('agent.Scheduler')
local default_env = require('agent.schema.env')

---@class agent.Agent : core.Object
---@field model agent.models.Model
---@field tools agent.tools.Tool[]
---@field output agent.output.Schema
---@field output_validators function[]
---@field instructions? string
---@field system_prompt? string
---@field end_strategy 'graceful'|'early'|'exhaustive'
---@field parallel 'parallel'|'sequential'|'ordered'
---@field retries { tools: integer, output: integer }
---@field tool_timeout? number
---@field scheduler agent.Scheduler
---@field settings? table
---@field env table
---@field _continuations table<table, table>
local Agent = Object:extend()

function Agent:constructor(options)
  local retries = options.retries or {}

  return {
    model = options.model,
    tools = options.tools or {},
    output = options.output or outputs.build_text(),
    output_validators = options.output_validators or {},
    instructions = options.instructions,
    system_prompt = options.system_prompt,
    end_strategy = options.end_strategy or 'graceful',
    parallel = options.parallel or 'parallel',
    retries = { tools = retries.tools or 1, output = retries.output or 1 },
    tool_timeout = options.tool_timeout,
    scheduler = options.scheduler or Scheduler(),
    settings = options.settings,
    env = options.env or default_env,
    _continuations = setmetatable({}, { __mode = 'k' }),
  }
end

function Agent:collect_declarations()
  local out = {}

  for _, tool in ipairs(self.tools) do
    if tool.declaration ~= nil then out[#out + 1] = tool.declaration end
  end

  return out
end

function Agent:_execute_run(options)
  local run = Run(self, options)
  local result = run:execute()

  if result.status == 'awaiting_tool_resolutions' then
    self._continuations[result] = run:capture_continuation(result.pending)
  end

  return result
end

function Agent:run(prompt, options)
  local settings = vim.tbl_extend('force', {}, options or {})
  settings.prompt = prompt
  settings.continuation = nil
  settings.tool_resolutions = nil

  return self:_execute_run(settings)
end

---@param paused agent.run.AwaitingToolResolutions
---@param resolutions table<string, agent.run.ToolResolution>
---@return agent.run.Result
function Agent:resume(paused, resolutions, options)
  local continuation = self._continuations[paused]
  if not continuation or continuation.consumed then
    return {
      status = 'failed',
      history = {},
      error = { type = 'UserError', message = 'Expected an active pause from this agent.' },
    }
  end

  local settings = vim.tbl_extend('force', {}, options or {}, {
    continuation = continuation,
    tool_resolutions = resolutions or {},
    history = continuation.history,
    conversation_id = continuation.conversation_id,
  })
  return self:_execute_run(settings)
end

function Agent:start(prompt, options, callback)
  return async.run(function()
    return self:run(prompt, options)
  end, callback)
end

return Agent
