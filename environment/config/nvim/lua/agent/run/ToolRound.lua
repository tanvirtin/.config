local async = require('core.async')
local Object = require('core.Object')
local errors = require('agent.errors')
local suspend = require('agent.suspend')
local deadline = require('agent.run.deadline')
local status = require('agent.run.status')
local types = require('agent.schema.types')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')

local BUCKETS = { 'unapproved', 'external', 'question' }

---@class agent.run.ToolRound : core.Object
---@field run agent.run.Run
---@field calls table[]
---@field parts table[]
---@field kinds string[]
---@field resolutions? table<string, table>
---@field final? table
---@field externally boolean
---@field retry_wins boolean
---@field winning? table
---@field increment integer
---@field deferred table
---@field stop table
local ToolRound = Object:extend()

function ToolRound:constructor(run, calls, options)
  options = options or {}

  local kinds = {}

  for index, call in ipairs(calls) do
    kinds[index] = run.manager:get_tool_kind(call.tool_name)
  end

  return {
    run = run,
    calls = calls,
    parts = {},
    kinds = kinds,
    resolutions = options.resolutions,
    answered = options.answered or {},
    final = options.final,
    externally = options.final ~= nil,
    retry_wins = false,
    increment = 0,
    deferred = { unapproved = {}, external = {}, question = {}, metadata = {}, args = {} },
    stop = { stopped = false },
  }
end

function ToolRound:execute()
  local ok, err = pcall(self._process, self)

  if not ok then
    self.run:append_interrupted_request(self.parts)
    error(err, 0)
  end

  return { parts = self.parts, final = self.final }
end

function ToolRound:_is_eligible(index)
  if self.resolutions == nil then return true end

  return self.resolutions[self.calls[index].tool_call_id] ~= nil
end

function ToolRound:_is_function(index)
  local kind = self.kinds[index]
  local plain = kind == 'function' or kind == 'unknown'

  if self.resolutions then plain = plain or kind == 'external' or kind == 'unapproved' end

  return plain and self:_is_eligible(index) and not self:_is_answered(index)
end

function ToolRound:_is_answered(index)
  return self.answered[self.calls[index].tool_call_id] == true
end

function ToolRound:_is_output(index)
  return self.kinds[index] == 'output' and self:_is_eligible(index)
end

function ToolRound:_select_indices(predicate)
  local out = {}

  for index = 1, #self.calls do
    if predicate(self, index) then out[#out + 1] = index end
  end

  return out
end

function ToolRound:_process()
  local run = self.run

  self.functions = self:_select_indices(self._is_function)
  self.outputs = self:_select_indices(self._is_output)

  if #self.functions > 0 then run.limits:check_before_tool_calls(run.usage.tool_calls + #self.functions) end

  local strategy = run.agent.end_strategy

  if strategy == 'exhaustive' then
    self:_run_exhaustive()
  elseif strategy == 'early' then
    self:_run_early()
  else
    self:_run_graceful()
  end

  self:_apply_retry_wins()
  self:_finalize_deferred()

  if self.final and self.final.output.kind ~= 'deferred' then self:_apply_retry_wins() end
end

function ToolRound:_build_status(call, content)
  local block = ToolReturnBlock({
    tool_name = call.tool_name,
    content = content,
    tool_call_id = call.tool_call_id,
    tool_kind = call.tool_kind,
    timestamp = types.now(self.run.env),
  }, self.run.env)

  return block
end

function ToolRound:_skip_function(call)
  self.run:emit('function_tool_call', { block = call })
  local block = self:_build_status(call, status.TOOL_SKIPPED)
  self.parts[#self.parts + 1] = block
  self.run:emit('function_tool_result', { block = block })
end

function ToolRound:_mark_winner(call)
  self.winning = self:_build_status(call, status.FINAL_RESULT_PROCESSED)
  self.parts[#self.parts + 1] = self.winning
end

function ToolRound:_process_output_call(call)
  local run, manager = self.run, self.run.manager
  local budget = run.agent.retries.output
  local result = { call = call, args_valid = false }
  local ok, validated = pcall(manager.validate_output, manager, call)

  if not ok then
    if not (errors.is(validated) and validated.type == 'ModelMisbehavior') then error(validated, 0) end

    result.raise_exc = errors.new('ModelMisbehavior', string.format('Exceeded maximum output retries (%d)', budget))

    return result
  end

  if validated.failure then
    local cut = select(2, pcall(run.check_incomplete_call, run, call))

    if errors.is(cut) then
      result.raise_exc = cut

      return result
    end

    self.increment = self.increment + 1
    result.retry_part = validated.failure

    return result
  end

  result.args_valid = true

  local executed, output, retry = pcall(manager.execute_output, manager, validated, run)

  if not executed then
    if not (errors.is(output) and output.type == 'ModelMisbehavior') then error(output, 0) end

    result.raise_exc = errors.new('ModelMisbehavior', string.format('Exceeded maximum output retries (%d)', budget))

    return result
  end

  if retry then
    self.increment = self.increment + 1
    result.retry_part = retry

    return result
  end

  result.final = { output = output, tool_name = call.tool_name, tool_call_id = call.tool_call_id }

  return result
end

function ToolRound:_emit_settled(result, is_winner)
  self.run:emit('output_tool_call', { block = result.call, args_valid = result.args_valid })
  if result.final then
    if is_winner then
      self:_mark_winner(result.call)
    else
      self.parts[#self.parts + 1] = self:_build_status(result.call, status.OUTPUT_NOT_FINAL)
    end
  elseif result.retry_part then
    self.parts[#self.parts + 1] = result.retry_part
  else
    local message = result.args_valid and status.OUTPUT_EXECUTION_FAILED or status.OUTPUT_VALIDATION_FAILED

    self.parts[#self.parts + 1] = self:_build_status(result.call, message)
  end
  self.run:emit('output_tool_result', { block = self.parts[#self.parts] })
end

function ToolRound:_run_output(index)
  local call = self.calls[index]

  if self.final and self.final.tool_call_id == call.tool_call_id then
    self:_mark_winner(call)
  elseif self.final then
    self.run:emit('output_tool_call', { block = call })
    local block = self:_build_status(call, status.OUTPUT_SKIPPED)
    self.parts[#self.parts + 1] = block
    self.run:emit('output_tool_result', { block = block })
  else
    local result = self:_process_output_call(call)

    if result.raise_exc then
      self.run.output_retries_used = self.run.output_retries_used + self.increment
      self.run:check_incomplete_call(nil)
      error(result.raise_exc, 0)
    end

    if result.final then self.final = result.final end

    self:_emit_settled(result, result.final ~= nil)
  end
end

function ToolRound:_run_early()
  for _, index in ipairs(self.outputs) do
    self:_run_output(index)
  end

  self.run.output_retries_used = self.run.output_retries_used + self.increment

  if self.final then
    for _, index in ipairs(self.functions) do
      self:_skip_function(self.calls[index])
    end

    return
  end

  self:_run_function_calls(self.functions)
end

function ToolRound:_run_graceful()
  local pending = {}

  for index = 1, #self.calls do
    if self:_is_output(index) then
      local batch = pending

      pending = {}
      self:_run_function_calls(batch)
      self:_run_output(index)
    elseif self:_is_function(index) then
      pending[#pending + 1] = index
    end
  end

  self:_run_function_calls(pending)
  self.run.output_retries_used = self.run.output_retries_used + self.increment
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
  for _, index in ipairs(self.outputs) do
    if self.run.manager:is_output_args_valid(self.calls[index]) then return true end
  end

  return false
end

function ToolRound:_validate_function_calls(indices, validated)
  local duplicates = self:_find_duplicates(vim.tbl_map(function(index)
    return self.calls[index]
  end, indices))

  if #duplicates > 0 then
    local quoted = {}

    for position, id in ipairs(duplicates) do
      quoted[position] = vim.json.encode(id)
    end

    errors.raise(
      'ModelMisbehavior',
      'Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ['
        .. table.concat(quoted, ', ')
        .. ']'
    )
  end

  local run, manager = self.run, self.run.manager

  for _, index in ipairs(indices) do
    local call = self.calls[index]
    local resolution = self.resolutions and self.resolutions[call.tool_call_id]

    if not resolution or resolution.approved then
      local options = resolution and { approved = true, args = resolution.override_args } or nil
      local ok, result = pcall(manager.validate, manager, call, options)

      if not ok then
        run:emit('function_tool_call', { block = call, args_valid = false })
        run:check_incomplete_call(nil)
        error(result, 0)
      end

      if result.failure and not self.final and not self:_can_validate_output() then run:check_incomplete_call(call) end

      validated[call.tool_call_id] = result
      run:emit('function_tool_call', { block = call, args_valid = not result.failure })
    else
      run:emit('function_tool_call', { block = call })
    end
  end
end

function ToolRound:_run_function_calls(indices)
  if #indices == 0 then return end

  local validated = {}

  self:_validate_function_calls(indices, validated)

  local before = #self.parts

  self:_call_tools(indices, validated)

  for position = before + 1, #self.parts do
    local part = self.parts[position]

    if
      part.block_kind == 'tool-return'
      and part.outcome == 'retried'
      and self.run.manager:get_tool_kind(part.tool_name) == 'function'
    then
      self.retry_wins = true
    end
  end
end

function ToolRound:_is_barrier(index)
  return self.run.agent.parallel == 'sequential' or self.run.manager:is_sequential(self.calls[index].tool_name)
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
  local ok, parts, user = pcall(manager.call, manager, target, self.stop, resolution)

  if ok then return { parts = parts, user = user } end

  if errors.is(parts) and parts.type == 'Deferred' then return { deferral = parts } end

  return { error = errors.wrap(parts) }
end

function ToolRound:_settle_function(results, index, outcome)
  if results.settled[index] then return end

  results.settled[index] = true

  if outcome.deferral then
    results.deferrals[index] = outcome.deferral

    return
  end

  if not outcome.aborted then
    self.run:emit('function_tool_result', { block = outcome.parts[1], content = outcome.user and outcome.user.content })
  end
  results.returned[index] = outcome.parts
  results.extra[index] = outcome.user
end

function ToolRound:_create_results()
  return { returned = {}, extra = {}, settled = {}, deferrals = {}, outputs = {} }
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

function ToolRound:_process_segment(segment, runner, settle, pending, tasks)
  local scheduler = self.run.agent.scheduler
  local scope = deadline.get_current()
  local outcomes, order, waiter = {}, {}, nil

  local function wake()
    local resume = waiter

    waiter = nil

    if resume then resume() end
  end

  for _, index in ipairs(segment) do
    pending[index] = scheduler:schedule_after(0, function()
      pending[index] = nil
      tasks[#tasks + 1] = async.task(function()
        local ok, outcome = deadline.call(scope, runner, index)

        if not ok then outcome = { error = errors.wrap(outcome) } end

        if self.stop.stopped then return end

        outcomes[index] = outcome
        order[#order + 1] = index
        scheduler:schedule_after(0, wake)
      end)
    end)
  end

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

  if self.run.agent.parallel == 'ordered' then
    wait_for(#segment)

    for _, index in ipairs(segment) do
      local outcome = outcomes[index]

      if outcome.error then
        abort()
        error(outcome.error, 0)
      end

      settle(index, outcome)
    end

    return
  end

  for processed = 1, #segment do
    wait_for(processed)

    local index = order[processed]
    local outcome = outcomes[index]

    if outcome.error then
      abort()
      error(outcome.error, 0)
    end

    settle(index, outcome)
  end
end

function ToolRound:_append_remaining(results)
  local indexes = vim.tbl_keys(results.returned)

  table.sort(indexes)

  for _, index in ipairs(indexes) do
    vim.list_extend(self.parts, results.returned[index])
  end

  local extras = vim.tbl_keys(results.extra)

  table.sort(extras)

  for _, index in ipairs(extras) do
    if results.extra[index] then self.parts[#self.parts + 1] = results.extra[index] end
  end

  results.returned, results.extra = {}, {}
end

function ToolRound:_populate_deferred(results, validated)
  local indexes = vim.tbl_keys(results.deferrals)

  table.sort(indexes)

  for _, index in ipairs(indexes) do
    local deferral, call = results.deferrals[index], self.calls[index]
    local bucket = deferral.kind == 'approval' and 'unapproved' or deferral.kind

    table.insert(self.deferred[bucket], call)
    self.deferred.args[call.tool_call_id] = validated[call.tool_call_id].args

    if deferral.metadata ~= nil then self.deferred.metadata[call.tool_call_id] = deferral.metadata end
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

  self:_populate_deferred(results, validated)
end

function ToolRound:_run_exhaustive_call(index, validated)
  if self.kinds[index] == 'output' then return { output = self:_process_output_call(self.calls[index]) } end

  return self:_call(index, validated)
end

function ToolRound:_settle_exhaustive(results, index, outcome)
  if outcome.output then
    results.outputs[index] = outcome.output

    return
  end

  self:_settle_function(results, index, outcome)

  local part = outcome.parts and outcome.parts[1]

  if part and part.outcome == 'retried' and self.kinds[index] == 'function' then self.retry_wins = true end
end

function ToolRound:_pick_winner(executable, results)
  for _, index in ipairs(executable) do
    if self.kinds[index] == 'output' then
      local result = results.outputs[index]

      if result and result.final then
        self.final = result.final

        return
      end
    end
  end
end

function ToolRound:_settle_final(executable, results)
  if not self.final then self:_pick_winner(executable, results) end

  if self.final then return end

  for _, index in ipairs(self.outputs) do
    local result = results.outputs[index]

    if result and result.raise_exc then
      self.run.output_retries_used = self.run.output_retries_used + self.increment
      self.run:check_incomplete_call(nil)
      error(result.raise_exc, 0)
    end
  end
end

function ToolRound:_append_call(results, index)
  if self.kinds[index] == 'output' then
    local result = results.outputs[index]
    local is_winner = self.final ~= nil and result.call.tool_call_id == self.final.tool_call_id

    if is_winner and self.externally then
      self:_mark_winner(result.call)
    else
      self:_emit_settled(result, is_winner)
    end

    return
  end

  local parts = results.returned[index]

  if parts then
    results.returned[index] = nil
    vim.list_extend(self.parts, parts)
  end
end

function ToolRound:_run_exhaustive()
  local validated = {}

  self:_validate_function_calls(self.functions, validated)

  local executable = vim.list_extend(vim.list_slice(self.outputs), self.functions)

  table.sort(executable)

  local results = self:_create_results()
  local scheduled = {}

  for _, index in ipairs(executable) do
    local call = self.calls[index]

    if self.final and self.kinds[index] == 'output' and self.final.tool_call_id == call.tool_call_id then
      results.outputs[index] = { call = call, args_valid = true, final = self.final }
    else
      scheduled[#scheduled + 1] = index
    end
  end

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

  self:_populate_deferred(results, validated)
  self.run.output_retries_used = self.run.output_retries_used + self.increment
end

function ToolRound:_apply_retry_wins()
  if not (self.retry_wins and self.final and not self.externally) then return end

  self.winning.content = status.RETRY_WINS
  self.final = nil
end

function ToolRound:_collect_deferred_calls(kinds)
  local out = {}

  for _, kind in ipairs(kinds) do
    vim.list_extend(out, self.deferred[kind])
  end

  return out
end

function ToolRound:_has_deferred()
  for _, bucket in ipairs(BUCKETS) do
    if #self.deferred[bucket] > 0 then return true end
  end

  return false
end

function ToolRound:_collect_deferred()
  local manager = self.run.manager
  local calls = {}

  for _, kind in ipairs({ 'external', 'unapproved' }) do
    for index = 1, #self.calls do
      if self.kinds[index] == kind and self:_is_eligible(index) and not self:_is_answered(index) then
        calls[#calls + 1] = self.calls[index]
      end
    end
  end

  if self.final then
    for _, call in ipairs(calls) do
      self:_skip_function(call)
    end

    return
  end

  for _, call in ipairs(calls) do
    local ok, validated = pcall(manager.validate, manager, call)

    if not ok then
      self.run:check_incomplete_call(nil)
      error(validated, 0)
    end

    self.run:emit('function_tool_call', { block = call, args_valid = not validated.failure })
    if validated.failure then
      if not self:_can_validate_output() then self.run:check_incomplete_call(call) end

      self.parts[#self.parts + 1] = validated.failure
    else
      self:_route(call, validated)
    end
  end
end

function ToolRound:_route(call, validated)
  local deferral = validated.deferral
  local kind = deferral and (deferral.kind == 'approval' and 'unapproved' or deferral.kind)
    or (self.run.manager:get_tool_kind(call.tool_name))

  self.deferred.args[call.tool_call_id] = validated.args

  if deferral and deferral.metadata ~= nil then self.deferred.metadata[call.tool_call_id] = deferral.metadata end

  table.insert(self.deferred[kind], call)
end

function ToolRound:_sort_calls(calls)
  local position = {}

  for index, call in ipairs(self.calls) do
    position[call.tool_call_id] = index
  end

  table.sort(calls, function(a, b)
    return position[a.tool_call_id] < position[b.tool_call_id]
  end)

  return calls
end

function ToolRound:_resolve_deferred()
  local all = self:_collect_deferred_calls(BUCKETS)
  local duplicates = self:_find_duplicates(all)

  if #duplicates > 0 then
    errors.raise(
      'ModelMisbehavior',
      'Deferred tool calls must have unique tool_call_id values; duplicate ids: ' .. vim.json.encode(duplicates)
    )
  end

  if not self.run.agent.output.allows_deferred then
    errors.raise(
      'UserError',
      'A deferred tool call was present, but `DeferredToolRequests` is not among output types. '
        .. 'To resolve this, add `DeferredToolRequests` to the list of output types for this agent.'
    )
  end

  local kinds, questions = {}, {}

  for _, call in ipairs(self.deferred.question) do
    kinds[call.tool_call_id] = 'question'
    questions[#questions + 1] = call
  end

  local calls = self:_sort_calls(vim.list_extend(vim.list_slice(self.deferred.external), questions))

  self.final = {
    output = {
      kind = 'deferred',
      calls = calls,
      approvals = self.deferred.unapproved,
      metadata = self.deferred.metadata,
      validated_args = self.deferred.args,
      kinds = kinds,
    },
  }
end

function ToolRound:_close_deferred()
  local calls = self:_sort_calls(self:_collect_deferred_calls(BUCKETS))

  for _, call in ipairs(calls) do
    self.parts[#self.parts + 1] = self:_build_status(call, status.DEFERRED_CLOSED)
  end
end

function ToolRound:_finalize_deferred()
  if self.resolutions == nil then self:_collect_deferred() end

  if not self.final then
    if self:_has_deferred() then
      self:_resolve_deferred()
      self.run:emit('deferred_tool_requests', { requests = self.final.output })
    end
  else
    self:_close_deferred()
  end
end

return ToolRound
