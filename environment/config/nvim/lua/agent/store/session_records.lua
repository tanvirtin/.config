local errors = require('agent.errors')
local list = require('core.utils.list')
local messages = require('agent.messages')
local pause = require('agent.run.pause')
local object = require('core.utils.object')
local json = require('core.utils.json')
local ModelRequest = require('agent.messages.ModelRequest')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')

local session_records = {}

session_records.RECORD = {
  messages_appended = 'messages_appended',
  run_paused = 'run_paused',
  pause_consumed = 'pause_consumed',
  run_interrupted = 'run_interrupted',
}

function session_records._load_messages(document)
  if not list.is_list(document) then return nil end

  for _, message in ipairs(document) do
    if type(message) ~= 'table' or not list.is_list(message.blocks) then return nil end

    for _, block in ipairs(message.blocks) do
      if type(block) ~= 'table' then return nil end
      if block.block_kind == 'tool-call' or block.block_kind == 'tool-return' then
        if type(block.tool_call_id) ~= 'string' or block.tool_call_id == '' then return nil end
      end
    end
  end

  return messages.load(document)
end

function session_records.validate_tool_references(history)
  local pending = {}

  for _, message in ipairs(history) do
    for _, block in ipairs(message.blocks) do
      if block.block_kind == 'tool-call' then
        pending[block.tool_call_id] = block.tool_name
      elseif block.block_kind == 'tool-return' then
        if pending[block.tool_call_id] ~= block.tool_name then
          return nil, 'unmatched tool return ' .. block.tool_call_id
        end
        pending[block.tool_call_id] = nil
      end
    end
  end

  return true
end

function session_records.validate_pause(paused)
  local ok, problem = pcall(pause.validate, paused)
  if ok then return true end

  local message = errors.is(problem) and problem.message or tostring(problem)
  return nil, message
end

function session_records._normalize_pending_tool_calls(history, pending_tool_calls)
  if not list.is_list(pending_tool_calls) then return nil, 'unreadable pending tool calls' end

  local last_response = pause.find_last_response(history)
  local response = last_response and last_response.response
  if not response then return nil, 'a pause needs a model response in its history' end

  local calls = pause.collect_tool_calls(response)
  for _, pending in ipairs(pending_tool_calls) do
    if type(pending) ~= 'table' then return nil, 'unreadable pending tool call' end
    if pending.tool_name ~= nil then
      local call = calls[pending.tool_call_id]
      if not call or call.tool_name ~= pending.tool_name then return nil, 'saved tool name does not match the call' end
      pending.tool_name = nil
    end
  end

  return pending_tool_calls
end

function session_records._restore_pause(history, pending_tool_calls, resume_state, usage)
  if type(resume_state) ~= 'table' then return nil, 'unreadable pause' end

  local pending, problem = session_records._normalize_pending_tool_calls(history, pending_tool_calls)
  if not pending then return nil, problem end

  usage = usage or resume_state.usage
  resume_state.usage = nil
  local paused = {
    status = 'paused',
    history = history,
    pending_tool_calls = pending,
    resume_state = resume_state,
    usage = usage,
  }
  local valid, validation_error = session_records.validate_pause(paused)
  if not valid then return nil, validation_error end

  return paused
end

function session_records.load_legacy_pause(text, history, id)
  local ok, record = pcall(json.decode, text)
  if not ok or type(record) ~= 'table' or type(record.resume_state) ~= 'table' then
    return nil, 'unreadable pause for ' .. id
  end

  if record.history_length ~= #history then return nil, 'the pause does not match the stored history of ' .. id end

  local state = record.resume_state
  state.tools_failed_this_round = state.tools_failed_this_round or state.failed_tools
  state.tools_succeeded_this_round = state.tools_succeeded_this_round or state.succeeded_tools
  state.failed_tools, state.succeeded_tools = nil, nil

  return session_records._restore_pause(history, record.pending_tool_calls or record.pending, state)
end

function session_records._apply_record(snapshot, record)
  if type(record) ~= 'table' then return false end
  if list.is_list(record) then
    record = { record_kind = session_records.RECORD.messages_appended, messages = record }
  end

  local kind = record.record_kind
  if kind == session_records.RECORD.pause_consumed then
    if not snapshot.paused or record.pause_id ~= snapshot.paused.resume_state.pause_id then return false end

    local pid = record.owner_pid
    if pid ~= nil and (type(pid) ~= 'number' or pid < 1 or pid % 1 ~= 0) then return false end

    snapshot.claim = { paused = snapshot.paused, owner_pid = pid }
    snapshot.paused = nil
    return true
  end

  if kind == session_records.RECORD.run_interrupted then
    if not snapshot.claim or record.pause_id ~= snapshot.claim.paused.resume_state.pause_id then return false end
  elseif
    snapshot.paused or (kind ~= session_records.RECORD.messages_appended and kind ~= session_records.RECORD.run_paused)
  then
    return false
  end

  local loaded = session_records._load_messages(record.messages)
  if not loaded then return false end

  list.extend(snapshot.history, loaded)
  snapshot.claim = nil
  if kind == session_records.RECORD.run_paused then
    local paused =
      session_records._restore_pause(snapshot.history, record.pending_tool_calls, record.resume_state, record.usage)
    if not paused then return false end

    snapshot.paused = paused
    snapshot.has_pause_records = true
  end

  return true
end

function session_records.load(text, id)
  local snapshot = { history = {}, text = text }
  if not text then return snapshot end

  local index = 0
  for line in (text .. '\n'):gmatch('(.-)\n') do
    index = index + 1
    local ok, record = pcall(json.decode, line)
    if not ok or not session_records._apply_record(snapshot, record) then
      return nil, string.format('invalid history record %d for %s', index, id)
    end
  end

  if #snapshot.history == 0 then return nil, 'unreadable history for ' .. id end

  local valid, reference_error = session_records.validate_tool_references(snapshot.history)
  if not valid then return nil, reference_error .. ' for ' .. id end

  return snapshot
end

function session_records.build_message_batch(history, stored_history, from)
  if from ~= #stored_history or from > #history then return nil, 'history has changed' end

  local stored, new = {}, {}
  for index, message in ipairs(history) do
    local batch = index <= from and stored or new
    batch[#batch + 1] = message
  end

  local ok, document = pcall(messages.dump, new)
  if not ok then return nil, 'could not encode the history' end
  if not session_records._load_messages(document) then return nil, 'history does not match the session schema' end
  if not object.deep_equal(messages.dump(stored), messages.dump(stored_history)) then
    return nil, 'history has changed'
  end

  return document
end

function session_records.build_pause_record(paused, batch)
  return {
    record_kind = session_records.RECORD.run_paused,
    messages = batch,
    pending_tool_calls = paused.pending_tool_calls,
    resume_state = paused.resume_state,
    usage = paused.usage,
  }
end

function session_records.build_interrupted_record(paused)
  local last_response = pause.find_last_response(paused.history)
  local response = last_response and last_response.response
  local calls = pause.collect_tool_calls(response)
  local blocks = {}
  for _, pending in ipairs(paused.pending_tool_calls) do
    local call = calls[pending.tool_call_id]
    blocks[#blocks + 1] = ToolReturnBlock({
      tool_call_id = call.tool_call_id,
      tool_name = call.tool_name,
      ui_visibility = call.ui_visibility,
      outcome = 'failed',
      content = 'The session was interrupted after approval. The tool outcome is unknown.',
    })
  end

  return {
    record_kind = session_records.RECORD.run_interrupted,
    pause_id = paused.resume_state.pause_id,
    messages = messages.dump({
      ModelRequest({
        blocks = blocks,
        state = 'interrupted',
        run_id = response.run_id,
        conversation_id = response.conversation_id,
      }),
    }),
  }
end

return session_records
