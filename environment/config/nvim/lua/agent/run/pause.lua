local errors = require('agent.errors')
local deferral = require('agent.tools.deferral')

---@class agent.run.ResumeState
---@field version integer
---@field pause_id string
---@field conversation_id string
---@field run_step? integer
---@field limits table<string, integer>
---@field tool_retries_used table<string, integer>
---@field tools_failed_this_round table<string, boolean>
---@field tools_succeeded_this_round table<string, boolean>
---@field output_retries_used integer
---@field remaining_timeout? number

---@class agent.run.ResumePlan
---@field paused agent.run.Paused
---@field response agent.messages.ModelResponse
---@field resolutions table<string, agent.tools.ToolResolution>
---@field answered_call_ids table<string, boolean>

local pause = {}

pause.VERSION = 1

function pause._reject(message)
  errors.raise('InputRejected', message)
end

function pause.find_last_response(history)
  for index = #history, 1, -1 do
    if history[index].kind == 'response' then return { index = index, response = history[index] } end
  end
end

function pause._collect_answered_call_ids(history, index)
  local answered = {}

  for position = index + 1, #history do
    for _, block in ipairs(history[position].blocks or {}) do
      if block.block_kind == 'tool-return' then answered[block.tool_call_id] = true end
    end
  end

  return answered
end

function pause.collect_tool_calls(response)
  local calls = {}

  for _, block in ipairs(response.blocks or {}) do
    if block.block_kind == 'tool-call' then calls[block.tool_call_id] = block end
  end

  return calls
end

function pause._validate_resume_state(state)
  if type(state) ~= 'table' then pause._reject('A pause needs its resume_state.') end

  if state.version ~= pause.VERSION then
    pause._reject(string.format('Unsupported pause version %s; expected %d.', tostring(state.version), pause.VERSION))
  end

  for _, field in ipairs({ 'pause_id', 'conversation_id' }) do
    if type(state[field]) ~= 'string' or state[field] == '' then pause._reject('A pause needs a ' .. field .. '.') end
  end

  for _, field in ipairs({
    'limits',
    'tool_retries_used',
    'tools_failed_this_round',
    'tools_succeeded_this_round',
  }) do
    if type(state[field]) ~= 'table' then pause._reject('A pause needs its ' .. field .. '.') end
  end

  local step = state.run_step
  if step ~= nil and (type(step) ~= 'number' or step < 0 or step % 1 ~= 0) then
    pause._reject('Invalid pause run step.')
  end
  if type(state.output_retries_used) ~= 'number' then pause._reject('A pause needs its output_retries_used.') end
end

function pause._validate_pending_call(pending, calls, answered)
  if type(pending) ~= 'table' or type(pending.tool_call_id) ~= 'string' then
    pause._reject('Each pending tool call needs a tool_call_id.')
  end
  if type(pending.arguments) ~= 'table' then pause._reject('Each pending tool call needs validated arguments.') end

  local ok, problem = pcall(deferral.validate_requirement, pending.requirement)
  if not ok then pause._reject('Pending tool call ' .. pending.tool_call_id .. ': ' .. tostring(problem)) end

  local call = calls[pending.tool_call_id]
  if not call then
    pause._reject('Pending tool call ' .. pending.tool_call_id .. ' is not in the last model response.')
  end

  if answered[pending.tool_call_id] then
    pause._reject('Pending tool call ' .. pending.tool_call_id .. ' already has a result in history.')
  end
end

function pause._validate_usage(usage)
  if type(usage) ~= 'table' then pause._reject('A pause needs its usage.') end

  for _, field in ipairs({ 'requests', 'tool_calls', 'input_tokens', 'output_tokens' }) do
    local count = usage[field]
    if type(count) ~= 'number' or count < 0 or count % 1 ~= 0 then
      pause._reject('Invalid pause usage count for ' .. field .. '.')
    end
  end
end

function pause.validate(paused)
  if type(paused) ~= 'table' or paused.status ~= 'paused' then pause._reject('Expected a paused run.') end

  if
    type(paused.history) ~= 'table'
    or type(paused.pending_tool_calls) ~= 'table'
    or #paused.pending_tool_calls == 0
  then
    pause._reject('A pause needs its history and at least one pending tool call.')
  end

  pause._validate_resume_state(paused.resume_state)
  pause._validate_usage(paused.usage)

  local last_response = pause.find_last_response(paused.history)
  local index, response = last_response and last_response.index, last_response and last_response.response
  if not index then pause._reject('A pause needs a model response in its history.') end

  local calls, answered = pause.collect_tool_calls(response), pause._collect_answered_call_ids(paused.history, index)

  local seen = {}
  for _, pending in ipairs(paused.pending_tool_calls) do
    pause._validate_pending_call(pending, calls, answered)
    local call_id = pending.tool_call_id
    if seen[call_id] then pause._reject('Duplicate pending tool call ' .. call_id .. '.') end
    seen[call_id] = true
  end

  return { response = response, calls = calls, answered = answered }
end

function pause.prepare_resume(paused, resolutions, tool_names)
  local pending_state = pause.validate(paused)
  local response, calls, answered = pending_state.response, pending_state.calls, pending_state.answered

  if type(resolutions) ~= 'table' then pause._reject('Expected tool resolutions keyed by call ID.') end

  for _, pending in ipairs(paused.pending_tool_calls) do
    local tool_name = calls[pending.tool_call_id].tool_name
    if not tool_names[tool_name] then
      pause._reject('This agent has no tool named ' .. tool_name .. ' to resume the pause with.')
    end
  end

  local validated = {}
  for _, pending in ipairs(paused.pending_tool_calls) do
    local id = pending.tool_call_id
    validated[id] = deferral.validate_resolution(pending, resolutions[id])
  end

  for id in pairs(resolutions) do
    if answered[id] then
      pause._reject(string.format('Tool call %q was already executed and its result cannot be overridden.', id))
    end

    if not validated[id] then pause._reject('Tool call ' .. tostring(id) .. ' is not pending.') end
  end

  return { paused = paused, response = response, resolutions = validated, answered_call_ids = answered }
end

return pause
