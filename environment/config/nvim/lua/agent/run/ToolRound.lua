local async = require('core.async')
local Object = require('core.Object')
local errors = require('agent.errors')
local suspend = require('agent.suspend')
local deadline = require('agent.run.deadline')
local status = require('agent.run.status')
local types = require('agent.schema.types')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')
local deferral = require('agent.tools.deferral')

---@class agent.run.ToolRound : core.Object
---@field run agent.run.Run
---@field calls table[]
---@field request_blocks table[]
---@field call_routes string[]
---@field resolutions? table<string, agent.tools.ToolResolution>
---@field selected_output? table
---@field has_preselected_output boolean
---@field has_function_tool_retry boolean
---@field selected_output_return_block? agent.messages.ToolReturnBlock
---@field output_retry_count integer
---@field pending_tool_calls? agent.run.PendingToolCall[]
---@field deferred_entries { call: agent.messages.ToolCallBlock, pending_tool_call: agent.run.PendingToolCall }[]
---@field stop table
local ToolRound = Object:extend()

function ToolRound:constructor(run, calls, options)
  options = options or {}

  local routes = {}

  for index, call in ipairs(calls) do
    routes[index] = run.manager:get_tool_call_route(call.tool_name)
  end

  return {
    run = run,
    calls = calls,
    request_blocks = {},
    call_routes = routes,
    resolutions = options.resolutions,
    answered_call_ids = options.answered_call_ids or {},
    selected_output = options.selected_output,
    has_preselected_output = options.selected_output ~= nil,
    has_function_tool_retry = false,
    output_retry_count = 0,
    deferred_entries = {},
    stop = { stopped = false },
  }
end

function ToolRound:_is_eligible(index)
  if self.resolutions == nil then return true end

  return self.resolutions[self.calls[index].tool_call_id] ~= nil
end

function ToolRound:_is_function(index)
  local route = self.call_routes[index]
  local can_execute = route == 'function' or route == 'unknown'

  if self.resolutions then can_execute = can_execute or route == 'external_result' or route == 'approval' end

  return can_execute and self:_is_eligible(index) and not self:_is_answered(index)
end

function ToolRound:_is_answered(index)
  return self.answered_call_ids[self.calls[index].tool_call_id] == true
end

function ToolRound:_is_output(index)
  return self.call_routes[index] == 'output' and self:_is_eligible(index)
end

function ToolRound:_select_indices(predicate)
  local out = {}

  for index = 1, #self.calls do
    if predicate(self, index) then out[#out + 1] = index end
  end

  return out
end

function ToolRound:_build_tool_return(call, content)
  local block = ToolReturnBlock({
    tool_name = call.tool_name,
    content = content,
    tool_call_id = call.tool_call_id,
    tool_kind = call.tool_kind,
    ui_visibility = call.ui_visibility,
    timestamp = types.now(self.run.env),
  }, self.run.env)

  return block
end

function ToolRound:_skip_function(call)
  self.run:emit('function_tool_called', { block = call })
  local block = self:_build_tool_return(call, status.TOOL_SKIPPED)
  self.request_blocks[#self.request_blocks + 1] = block
  self.run:emit('function_tool_returned', { block = block })
end

function ToolRound:_mark_winner(call)
  self.selected_output_return_block = self:_build_tool_return(call, status.FINAL_RESULT_PROCESSED)
  self.request_blocks[#self.request_blocks + 1] = self.selected_output_return_block
end

function ToolRound:_process_output_call(call)
  local run, manager = self.run, self.run.manager
  local budget = run.agent.max_retries.output
  local result = { call = call, args_valid = false }
  local ok, validated = pcall(manager.validate_output, manager, call)

  if not ok then
    if not (errors.is(validated) and validated.kind == 'ModelMisbehaved') then error(validated, 0) end

    result.error = errors.new('ModelMisbehaved', string.format('Exceeded maximum output retries (%d)', budget))

    return result
  end

  if validated.failure then
    local truncation_error = select(2, pcall(run.check_truncated_tool_call, run, call))

    if errors.is(truncation_error) then
      result.error = truncation_error

      return result
    end

    self.output_retry_count = self.output_retry_count + 1
    result.retry_block = validated.failure

    return result
  end

  result.args_valid = true

  local executed, output, retry = pcall(manager.execute_output, manager, validated, run)

  if not executed then
    if not (errors.is(output) and output.kind == 'ModelMisbehaved') then error(output, 0) end

    result.error = errors.new('ModelMisbehaved', string.format('Exceeded maximum output retries (%d)', budget))

    return result
  end

  if retry then
    self.output_retry_count = self.output_retry_count + 1
    result.retry_block = retry

    return result
  end

  result.selected_output = { output = output, tool_name = call.tool_name, tool_call_id = call.tool_call_id }

  return result
end

function ToolRound:_emit_settled(result, is_winner)
  self.run:emit('output_tool_called', { block = result.call, args_valid = result.args_valid })
  if result.selected_output then
    if is_winner then
      self:_mark_winner(result.call)
    else
      self.request_blocks[#self.request_blocks + 1] = self:_build_tool_return(result.call, status.OUTPUT_NOT_FINAL)
    end
  elseif result.retry_block then
    self.request_blocks[#self.request_blocks + 1] = result.retry_block
  else
    local message = result.args_valid and status.OUTPUT_EXECUTION_FAILED or status.OUTPUT_VALIDATION_FAILED

    self.request_blocks[#self.request_blocks + 1] = self:_build_tool_return(result.call, message)
  end
  self.run:emit('output_tool_returned', { block = self.request_blocks[#self.request_blocks] })
end

function ToolRound:_run_output(index)
  local call = self.calls[index]

  if self.selected_output and self.selected_output.tool_call_id == call.tool_call_id then
    self:_mark_winner(call)
  elseif self.selected_output then
    self.run:emit('output_tool_called', { block = call })
    local block = self:_build_tool_return(call, status.OUTPUT_SKIPPED)
    self.request_blocks[#self.request_blocks + 1] = block
    self.run:emit('output_tool_returned', { block = block })
  else
    local result = self:_process_output_call(call)

    if result.error then
      self.run.output_retries_used = self.run.output_retries_used + self.output_retry_count
      self.run:check_truncated_tool_call(nil)
      error(result.error, 0)
    end

    if result.selected_output then self.selected_output = result.selected_output end

    self:_emit_settled(result, result.selected_output ~= nil)
  end
end

function ToolRound:_run_early()
  for _, index in ipairs(self.output_call_indices) do
    self:_run_output(index)
  end

  self.run.output_retries_used = self.run.output_retries_used + self.output_retry_count

  if self.selected_output then
    for _, index in ipairs(self.function_call_indices) do
      self:_skip_function(self.calls[index])
    end

    return
  end

  self:_run_function_calls(self.function_call_indices)
end

function ToolRound:_run_graceful()
  local function_call_batch = {}

  for index = 1, #self.calls do
    if self:_is_output(index) then
      local batch = function_call_batch

      function_call_batch = {}
      self:_run_function_calls(batch)
      self:_run_output(index)
    elseif self:_is_function(index) then
      function_call_batch[#function_call_batch + 1] = index
    end
  end

  self:_run_function_calls(function_call_batch)
  self.run.output_retries_used = self.run.output_retries_used + self.output_retry_count
end

function ToolRound:_find_duplicates(calls)
  local seen, found = {}, {}

  for _, call in ipairs(calls) do
    local id = call.tool_call_id

    if seen[id] and not vim.tbl_contains(found, id) then found[#found + 1] = id end

    seen[id] = true
  end

  return found
end

function ToolRound:_can_validate_output()
  for _, index in ipairs(self.output_call_indices) do
    if self.run.manager:is_output_args_valid(self.calls[index]) then return true end
  end

  return false
end

function ToolRound:_check_function_call_ids(indices)
  local duplicates = self:_find_duplicates(vim.tbl_map(function(index)
    return self.calls[index]
  end, indices))
  if #duplicates == 0 then return end

  local quoted = vim.tbl_map(vim.json.encode, duplicates)
  errors.raise(
    'ModelMisbehaved',
    'Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ['
      .. table.concat(quoted, ', ')
      .. ']'
  )
end

function ToolRound:_validate_function_calls(indices, validated)
  self:_check_function_call_ids(indices)

  local run, manager = self.run, self.run.manager

  for _, index in ipairs(indices) do
    local call = self.calls[index]
    local resolution = self.resolutions and self.resolutions[call.tool_call_id]

    if not resolution or deferral.is_approved(resolution) then
      local options = resolution and { approved = true, override_arguments = resolution.arguments } or nil
      local ok, result = pcall(manager.validate, manager, call, options)

      if not ok then
        run:emit('function_tool_called', { block = call, args_valid = false })
        run:check_truncated_tool_call(nil)
        error(result, 0)
      end

      if result.failure and not self.selected_output and not self:_can_validate_output() then
        run:check_truncated_tool_call(call)
      end

      validated[call.tool_call_id] = result
      run:emit('function_tool_called', { block = call, args_valid = not result.failure })
    else
      run:emit('function_tool_called', { block = call })
    end
  end
end

function ToolRound:_run_function_calls(indices)
  if #indices == 0 then return end

  local validated = {}

  self:_validate_function_calls(indices, validated)

  local before = #self.request_blocks

  self:_call_tools(indices, validated)

  for position = before + 1, #self.request_blocks do
    local part = self.request_blocks[position]

    if
      part.block_kind == 'tool-return'
      and part.outcome == 'retried'
      and self.run.manager:get_tool_call_route(part.tool_name) == 'function'
    then
      self.has_function_tool_retry = true
    end
  end
end

function ToolRound:_is_barrier(index)
  return self.run.agent.tool_execution_mode == 'sequential'
    or self.run.manager:is_sequential(self.calls[index].tool_name)
end

function ToolRound:_split_segments(indices)
  local segments, current = {}, {}

  for _, index in ipairs(indices) do
    if self:_is_barrier(index) then
      if #current > 0 then
        segments[#segments + 1] = current
        current = {}
      end

      segments[#segments + 1] = { index }
    else
      current[#current + 1] = index
    end
  end

  if #current > 0 then segments[#segments + 1] = current end

  return segments
end

function ToolRound:_call(index, validated)
  local manager = self.run.manager
  local call = self.calls[index]
  local resolution = self.resolutions and self.resolutions[call.tool_call_id]
  local target = validated[call.tool_call_id] or { call = call }
  local ok, request_blocks, prompt_block = pcall(manager.call, manager, target, self.stop, resolution)

  if ok then return { request_blocks = request_blocks, prompt_block = prompt_block } end

  if errors.is(request_blocks) and request_blocks.kind == 'Deferred' then return { deferral = request_blocks } end

  return { error = errors.wrap(request_blocks) }
end

function ToolRound:_settle_function(results, index, outcome)
  if results.settled[index] then return end

  results.settled[index] = true

  if outcome.deferral then
    results.deferrals[index] = outcome.deferral

    return
  end

  if not outcome.aborted then
    self.run:emit(
      'function_tool_returned',
      { block = outcome.request_blocks[1], content = outcome.prompt_block and outcome.prompt_block.content }
    )
  end
  results.request_blocks_by_index[index] = outcome.request_blocks
  results.prompt_blocks_by_index[index] = outcome.prompt_block
end

function ToolRound:_create_results()
  return { request_blocks_by_index = {}, prompt_blocks_by_index = {}, settled = {}, deferrals = {}, outputs = {} }
end

function ToolRound:_cancel_segment(pending, tasks, closed)
  self.stop.stopped = true
  for _, cancel in pairs(pending) do
    cancel()
  end

  local remaining = #tasks
  if remaining == 0 then return closed() end

  for _, task in ipairs(tasks) do
    task:close(function()
      remaining = remaining - 1
      if remaining == 0 then closed() end
    end)
  end
end

function ToolRound:_run_segment(segment, runner, settle)
  local pending, tasks = {}, {}
  local ok, err = pcall(self._process_segment, self, segment, runner, settle, pending, tasks)
  if ok then return end

  if not self.stop.stopped then self:_cancel_segment(pending, tasks, function() end) end
  error(err, 0)
end

function ToolRound:_schedule_segment(segment, runner, pending, tasks, on_outcome)
  local scheduler = self.run.agent.scheduler
  local scope = deadline.get_current()

  for _, index in ipairs(segment) do
    pending[index] = scheduler:schedule_after(0, function()
      pending[index] = nil
      tasks[#tasks + 1] = async.task(function()
        local ok, outcome = deadline.call(scope, runner, index)
        if not ok then outcome = { error = errors.wrap(outcome) } end

        if not self.stop.stopped then on_outcome(index, outcome) end
      end)
    end)
  end
end

function ToolRound:_process_segment(segment, runner, settle, pending, tasks)
  local scheduler = self.run.agent.scheduler
  local outcomes, order, waiter = {}, {}, nil

  local function wake()
    local resume = waiter

    waiter = nil

    if resume then resume() end
  end

  self:_schedule_segment(segment, runner, pending, tasks, function(index, outcome)
    outcomes[index] = outcome
    order[#order + 1] = index
    scheduler:schedule_after(0, wake)
  end)

  local function wait_for(count)
    while #order < count do
      suspend.wait(function(done)
        waiter = done
        return {
          close = function(_, closed)
            if waiter ~= done then return closed() end

            waiter = nil
            self:_cancel_segment(pending, tasks, closed)
          end,
        }
      end)
    end
  end

  local function abort()
    for _, index in ipairs(segment) do
      local outcome = outcomes[index]

      if outcome and not outcome.error then
        outcome.aborted = true
        settle(index, outcome)
      end
    end
  end

  local ordered = self.run.agent.tool_execution_mode == 'ordered'
  if ordered then wait_for(#segment) end

  for position = 1, #segment do
    if not ordered then wait_for(position) end

    local index = ordered and segment[position] or order[position]
    local outcome = outcomes[index]

    if outcome.error then
      abort()
      error(outcome.error, 0)
    end

    settle(index, outcome)
  end
end

function ToolRound:_append_remaining(results)
  local indexes = vim.tbl_keys(results.request_blocks_by_index)

  table.sort(indexes)

  for _, index in ipairs(indexes) do
    vim.list_extend(self.request_blocks, results.request_blocks_by_index[index])
  end

  local prompt_indices = vim.tbl_keys(results.prompt_blocks_by_index)

  table.sort(prompt_indices)

  for _, index in ipairs(prompt_indices) do
    self.request_blocks[#self.request_blocks + 1] = results.prompt_blocks_by_index[index]
  end

  results.request_blocks_by_index, results.prompt_blocks_by_index = {}, {}
end

function ToolRound:_append_pending_call(call, validated, raised)
  local requirement = raised and deferral.validate_requirement(raised.requirement)
    or deferral.build_declared_requirement(self.run.manager:get_tool_call_route(call.tool_name))
  self.deferred_entries[#self.deferred_entries + 1] = {
    call = call,
    pending_tool_call = {
      tool_call_id = call.tool_call_id,
      tool_name = call.tool_name,
      requirement = requirement,
      arguments = validated.arguments,
    },
  }
end

function ToolRound:_append_execution_deferrals(results, validated)
  local indexes = vim.tbl_keys(results.deferrals)

  table.sort(indexes)

  for _, index in ipairs(indexes) do
    local raised, call = results.deferrals[index], self.calls[index]
    self:_append_pending_call(call, validated[call.tool_call_id], raised)
  end
end

function ToolRound:_call_tools(indices, validated)
  local results = self:_create_results()

  local ok, err = pcall(function()
    for _, segment in ipairs(self:_split_segments(indices)) do
      self:_run_segment(segment, function(index)
        return self:_call(index, validated)
      end, function(index, outcome)
        self:_settle_function(results, index, outcome)
      end)
    end
  end)

  self:_append_remaining(results)

  if not ok then error(err, 0) end

  self:_append_execution_deferrals(results, validated)
end

function ToolRound:_run_exhaustive_call(index, validated)
  if self.call_routes[index] == 'output' then return { output = self:_process_output_call(self.calls[index]) } end

  return self:_call(index, validated)
end

function ToolRound:_settle_exhaustive(results, index, outcome)
  if outcome.output then
    results.outputs[index] = outcome.output

    return
  end

  self:_settle_function(results, index, outcome)

  local part = outcome.request_blocks and outcome.request_blocks[1]

  if part and part.outcome == 'retried' and self.call_routes[index] == 'function' then
    self.has_function_tool_retry = true
  end
end

function ToolRound:_pick_winner(executable, results)
  for _, index in ipairs(executable) do
    if self.call_routes[index] == 'output' then
      local result = results.outputs[index]

      if result and result.selected_output then
        self.selected_output = result.selected_output

        return
      end
    end
  end
end

function ToolRound:_settle_final(executable, results)
  if not self.selected_output then self:_pick_winner(executable, results) end

  if self.selected_output then return end

  for _, index in ipairs(self.output_call_indices) do
    local result = results.outputs[index]

    if result and result.error then
      self.run.output_retries_used = self.run.output_retries_used + self.output_retry_count
      self.run:check_truncated_tool_call(nil)
      error(result.error, 0)
    end
  end
end

function ToolRound:_append_call(results, index)
  if self.call_routes[index] == 'output' then
    local result = results.outputs[index]
    local is_winner = self.selected_output ~= nil and result.call.tool_call_id == self.selected_output.tool_call_id

    if is_winner and self.has_preselected_output then
      self:_mark_winner(result.call)
    else
      self:_emit_settled(result, is_winner)
    end

    return
  end

  local request_blocks = results.request_blocks_by_index[index]

  if request_blocks then
    results.request_blocks_by_index[index] = nil
    vim.list_extend(self.request_blocks, request_blocks)
  end
end

function ToolRound:_select_exhaustive_calls(executable, results)
  local scheduled = {}
  local selected = self.selected_output

  for _, index in ipairs(executable) do
    local call = self.calls[index]
    if selected and self.call_routes[index] == 'output' and selected.tool_call_id == call.tool_call_id then
      results.outputs[index] = { call = call, args_valid = true, selected_output = selected }
    else
      scheduled[#scheduled + 1] = index
    end
  end

  return scheduled
end

function ToolRound:_run_exhaustive()
  local validated = {}

  self:_validate_function_calls(self.function_call_indices, validated)

  local executable = vim.list_extend(vim.list_slice(self.output_call_indices), self.function_call_indices)

  table.sort(executable)

  local results = self:_create_results()
  local scheduled = self:_select_exhaustive_calls(executable, results)

  local ok, err = pcall(function()
    for _, segment in ipairs(self:_split_segments(scheduled)) do
      self:_run_segment(segment, function(index)
        return self:_run_exhaustive_call(index, validated)
      end, function(index, outcome)
        self:_settle_exhaustive(results, index, outcome)
      end)
    end

    self:_settle_final(executable, results)

    for _, index in ipairs(executable) do
      self:_append_call(results, index)
    end
  end)

  self:_append_remaining(results)

  if not ok then error(err, 0) end

  self:_append_execution_deferrals(results, validated)
  self.run.output_retries_used = self.run.output_retries_used + self.output_retry_count
end

function ToolRound:_prefer_function_tool_retry()
  if not (self.has_function_tool_retry and self.selected_output and not self.has_preselected_output) then return end

  self.selected_output_return_block.content = status.RETRY_WINS
  self.selected_output = nil
end

function ToolRound:_collect_declared_deferrals()
  local manager = self.run.manager
  local calls = {}

  for _, route in ipairs({ 'external_result', 'approval' }) do
    for index = 1, #self.calls do
      if self.call_routes[index] == route and self:_is_eligible(index) and not self:_is_answered(index) then
        calls[#calls + 1] = self.calls[index]
      end
    end
  end

  if self.selected_output then
    for _, call in ipairs(calls) do
      self:_skip_function(call)
    end

    return
  end

  for _, call in ipairs(calls) do
    local ok, validated = pcall(manager.validate, manager, call)

    if not ok then
      self.run:check_truncated_tool_call(nil)
      error(validated, 0)
    end

    self.run:emit('function_tool_called', { block = call, args_valid = not validated.failure })
    if validated.failure then
      if not self:_can_validate_output() then self.run:check_truncated_tool_call(call) end

      self.request_blocks[#self.request_blocks + 1] = validated.failure
    else
      self:_append_pending_call(call, validated, validated.deferral)
    end
  end
end

function ToolRound:_sort_pending_calls()
  local position = {}

  for index, call in ipairs(self.calls) do
    position[call.tool_call_id] = index
  end

  table.sort(self.deferred_entries, function(a, b)
    return position[a.call.tool_call_id] < position[b.call.tool_call_id]
  end)
end

function ToolRound:_build_pending_calls()
  local calls = vim.tbl_map(function(entry)
    return entry.call
  end, self.deferred_entries)
  local duplicates = self:_find_duplicates(calls)

  if #duplicates > 0 then
    errors.raise(
      'ModelMisbehaved',
      'Deferred tool calls must have unique tool_call_id values; duplicate ids: ' .. vim.json.encode(duplicates)
    )
  end

  if not self.run.agent.output.allows_pause then
    errors.raise(
      'InputRejected',
      'A tool call needs a resolution, but this agent cannot pause for one. '
        .. 'To resolve this, build its output with `allows_pause = true`.'
    )
  end

  self.pending_tool_calls = vim.tbl_map(function(entry)
    return entry.pending_tool_call
  end, self.deferred_entries)
end

function ToolRound:_close_pending_calls()
  for _, entry in ipairs(self.deferred_entries) do
    self.request_blocks[#self.request_blocks + 1] = self:_build_tool_return(entry.call, status.DEFERRED_CLOSED)
  end
end

function ToolRound:_finalize_pending_calls()
  if self.resolutions == nil then self:_collect_declared_deferrals() end
  if #self.deferred_entries == 0 then return end

  self:_sort_pending_calls()
  if self.selected_output then
    self:_close_pending_calls()
  else
    self:_build_pending_calls()
    self.run:emit('tool_resolutions_requested', { pending_tool_calls = self.pending_tool_calls })
  end
end

function ToolRound:_process()
  local run = self.run

  self.function_call_indices = self:_select_indices(self._is_function)
  self.output_call_indices = self:_select_indices(self._is_output)

  if #self.function_call_indices > 0 then
    run.limits:check_before_tool_calls(run.usage.tool_calls + #self.function_call_indices)
  end

  local strategy = run.agent.end_strategy

  if strategy == 'exhaustive' then
    self:_run_exhaustive()
  elseif strategy == 'early' then
    self:_run_early()
  else
    self:_run_graceful()
  end

  self:_prefer_function_tool_retry()
  self:_finalize_pending_calls()

  self:_prefer_function_tool_retry()
end

function ToolRound:execute()
  local ok, err = pcall(self._process, self)

  if not ok then
    self.run:append_interrupted_request(self.request_blocks)
    error(err, 0)
  end

  return {
    request_blocks = self.request_blocks,
    selected_output = self.selected_output,
    pending_tool_calls = self.pending_tool_calls,
  }
end

return ToolRound
