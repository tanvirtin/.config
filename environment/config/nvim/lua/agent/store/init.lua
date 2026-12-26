local fs = require('core.system.fs')
local str = require('core.utils.str')
local json = require('core.utils.json')
local session_records = require('agent.store.session_records')
local process = require('core.system.process')

local store = {}

store.DIR = 'tin/sessions'

store.PAGE = 50

store.TITLE_LONG = 60

function store.get_root()
  return fs.joinpath(fs.state_dir(), store.DIR)
end

function store._is_valid_id(id)
  return type(id) == 'string' and id:match('^[%w_-]+$') ~= nil
end

function store._get_dir(id)
  return fs.joinpath(store.get_root(), id)
end

function store._get_meta_path(id)
  return fs.joinpath(store._get_dir(id), 'meta.json')
end

function store._get_history_path(id)
  return fs.joinpath(store._get_dir(id), 'history.jsonl')
end

function store._read_text(path)
  local fd = io.open(path, 'rb')
  if not fd then return nil end

  local text = fd:read('*a')
  fd:close()
  if not text then return nil end

  return (text:gsub('\n$', ''))
end

function store._put(path, text)
  local directory = fs.dirname(path)

  if not fs.is_dir(directory) then fs.make_dir(directory) end

  local temporary = path .. '.tmp'
  local fd = io.open(temporary, 'wb')

  if not fd then return nil, 'could not write ' .. temporary end

  local written = fd:write(text)
  local closed = fd:close()

  if not written or not closed then
    os.remove(temporary)

    return nil, 'could not write ' .. temporary
  end

  if not os.rename(temporary, path) then
    os.remove(temporary)

    return nil, 'could not replace ' .. path
  end

  return true
end

function store.make_title(text)
  if type(text) ~= 'string' then return nil end

  repeat
    local stripped = text
      :gsub('^%s*<agent%-instructions>.-</agent%-instructions>%s*', '')
      :gsub('^%s*<editor%-context>.-</editor%-context>%s*', '')
    if stripped == text then break end
    text = stripped
  until false

  text = str.trim((text:gsub('%s+', ' ')))

  if text == '' then return nil end

  if #text > store.TITLE_LONG then
    text = text:sub(1, store.TITLE_LONG)
    text = text:gsub('%s+%S*$', '')

    return text .. '...'
  end

  return text
end

function store._find_prompt_title(blocks)
  for _, block in ipairs(type(blocks) == 'table' and blocks or {}) do
    if type(block) == 'table' and block.block_kind == 'prompt' and type(block.content) == 'string' then
      return store.make_title(block.content)
    end
  end
end

function store.find_title(history)
  for _, message in ipairs(type(history) == 'table' and history or {}) do
    local title = message and store._find_prompt_title(message.blocks)

    if title then return title end
  end
end

function store._has_wrapper_prefix(text)
  return type(text) == 'string'
    and (text:match('^%s*<agent%-instructions>') ~= nil or text:match('^%s*<editor%-context>') ~= nil)
end

function store.has_session(id)
  return store._is_valid_id(id) and fs.is_dir(store._get_dir(id))
end

function store.read_session_meta(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local text = store._read_text(store._get_meta_path(id))

  if not text then return nil end

  local ok, meta = pcall(json.decode, text)

  if not ok or type(meta) ~= 'table' then return nil end
  if meta.schema ~= nil and meta.schema ~= 1 then return nil, 'unsupported session schema' end

  return meta
end

function store.write_session_meta(id, meta)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local ok, text = pcall(json.encode, meta)

  if not ok then return nil, 'could not encode the session' end

  return store._put(store._get_meta_path(id), text)
end

function store.create_session(id, meta)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  if store.has_session(id) then return nil, 'the session already exists' end

  if not fs.make_dir(store._get_dir(id)) then return nil, 'could not create ' .. store._get_dir(id) end

  local ok, err = store.write_session_meta(id, meta)

  if not ok then return nil, err end

  return true
end

function store.update_session_meta(id, changes)
  local meta = store.read_session_meta(id)

  if not meta then return nil, 'no stored session ' .. tostring(id) end

  for key, value in pairs(changes) do
    meta[key] = value
  end

  return store.write_session_meta(id, meta)
end

function store._get_legacy_pause_path(id)
  return fs.joinpath(store._get_dir(id), 'pause.json')
end

function store._read_records(id)
  local path = store._get_history_path(id)
  local snapshot, problem = session_records.load(store._read_text(path), id)
  if not snapshot then return nil, problem end
  if snapshot.has_pause_records then return snapshot end

  local legacy = store._read_text(store._get_legacy_pause_path(id))
  if legacy then
    local paused, pause_error = session_records.load_legacy_pause(legacy, snapshot.history, id)
    if not paused then return nil, pause_error end

    snapshot.paused = paused
    snapshot.legacy_pause = true
  end

  return snapshot
end

function store._write_records(id, snapshot, records)
  local lines = snapshot.text and { snapshot.text } or {}
  for _, record in ipairs(records) do
    local ok, text = pcall(json.encode, record)
    if not ok then return nil, 'could not encode a history record for ' .. id end

    lines[#lines + 1] = text
  end

  return store._put(store._get_history_path(id), table.concat(lines, '\n') .. '\n')
end

function store._run_with_session_lock(id, update)
  local lock = store._get_history_path(id) .. '.lock'
  if not fs.is_dir(store._get_dir(id)) then return nil, 'no stored session ' .. id end
  if not fs.make_dir(lock, true) then return nil, 'another process is updating history for ' .. id end

  local ok, value, problem = pcall(update)
  os.remove(lock)
  if not ok then error(value, 0) end

  return value, problem
end

function store._append_record(id, history, from, paused)
  local snapshot, problem = store._read_records(id)
  if not snapshot then return nil, problem end
  if snapshot.paused then return nil, 'a pause is already saved for ' .. id end
  if snapshot.claim and snapshot.claim.owner_pid ~= process.pid() then
    return nil, 'another process claimed the pause for ' .. id
  end

  local batch, batch_error = session_records.build_message_batch(history, snapshot.history, from)
  if not batch then
    if paused and batch_error == 'history has changed' then
      return nil, 'the pause does not match the stored history of ' .. id
    end

    return nil, batch_error
  end

  local valid, reference_error = session_records.validate_tool_references(history)
  if not valid then return nil, reference_error .. ' for ' .. id end

  local record = paused and session_records.build_pause_record(paused, batch)
    or { record_kind = session_records.RECORD.messages_appended, messages = batch }
  return store._write_records(id, snapshot, { record })
end

function store.append_history(id, history, from)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  from = from or 0
  if type(history) ~= 'table' or #history <= from then return true end

  return store._run_with_session_lock(id, function()
    return store._append_record(id, history, from)
  end)
end

function store._finalize_interrupted_run(id, expected_pause_id)
  local snapshot, problem = store._read_records(id)
  if not snapshot then return nil, problem end

  local claim = snapshot.claim
  if not claim then return snapshot end
  if expected_pause_id then
    if claim.owner_pid ~= process.pid() or claim.paused.resume_state.pause_id ~= expected_pause_id then
      return nil, 'the claimed pause changed for ' .. id
    end
  elseif claim.owner_pid and process.is_running(claim.owner_pid) then
    return snapshot
  end

  local record = session_records.build_interrupted_record(claim.paused)
  local saved, save_error = store._write_records(id, snapshot, { record })
  if not saved then return nil, save_error end

  return store._read_records(id)
end

function store.interrupt_pause(id, pause_id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  return store._run_with_session_lock(id, function()
    return store._finalize_interrupted_run(id, pause_id)
  end)
end

function store.read_history(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local snapshot, problem = store._read_records(id)
  if not snapshot then return nil, problem end
  if snapshot.claim and (not snapshot.claim.owner_pid or not process.is_running(snapshot.claim.owner_pid)) then
    snapshot, problem = store._run_with_session_lock(id, function()
      return store._finalize_interrupted_run(id)
    end)
    if not snapshot then return nil, problem end
  end
  if #snapshot.history == 0 then return nil, 'no history for ' .. id end

  return { history = snapshot.history, paused = snapshot.paused, claimed = snapshot.claim ~= nil }
end

function store._repair_title(id, meta, history)
  if not store._has_wrapper_prefix(meta.title) then return meta end

  local messages = history or (store.read_history(id) or {}).history
  local title = messages and store.find_title(messages) or nil

  if title == meta.title then return meta end

  meta.title = title
  store.write_session_meta(id, meta)

  return meta
end

function store.load_session(id, cwd)
  local meta, metadata_error = store.read_session_meta(id)

  if not meta then return nil, metadata_error or ('no stored session ' .. tostring(id)) end

  if cwd and meta.cwd ~= cwd then return nil, 'the session belongs to another directory' end

  local resolved_snapshot, err = store.read_history(id)
  local history, paused =
    resolved_snapshot and resolved_snapshot.history, resolved_snapshot and resolved_snapshot.paused
  if not history then return nil, err end

  store._repair_title(id, meta, history)

  return { meta = meta, history = history, paused = paused }
end

function store.save_pause(id, paused, from)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local valid, problem = session_records.validate_pause(paused)
  if not valid then return nil, problem end

  return store._run_with_session_lock(id, function()
    return store._append_record(id, paused.history, from or #paused.history, paused)
  end)
end

function store.read_pause(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local snapshot, problem = store._read_records(id)
  if not snapshot then return nil, problem end
  if not snapshot.paused then return nil, 'no pause for ' .. id end

  return snapshot.paused
end

function store.has_pause(id)
  if not store._is_valid_id(id) then return false, 'invalid session ID' end

  local snapshot, problem = store._read_records(id)
  return snapshot ~= nil and snapshot.paused ~= nil, problem
end

function store._take_saved_pause(id, expected_pause_id)
  local snapshot, problem = store._read_records(id)
  if not snapshot then return nil, problem end

  local paused = snapshot.paused
  if not paused then return nil, 'no pause for ' .. id end

  local pause_id = paused.resume_state.pause_id
  if expected_pause_id and pause_id ~= expected_pause_id then return nil, 'the saved pause changed for ' .. id end

  local records = {}
  if snapshot.legacy_pause then records[1] = session_records.build_pause_record(paused, {}) end
  records[#records + 1] = {
    record_kind = session_records.RECORD.pause_consumed,
    pause_id = pause_id,
    owner_pid = process.pid(),
  }

  local written, err = store._write_records(id, snapshot, records)
  if not written then return nil, err end
  if snapshot.legacy_pause then os.remove(store._get_legacy_pause_path(id)) end

  return paused
end

function store.take_pause(id, expected_pause_id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end
  if not store.has_session(id) then return nil, 'no pause for ' .. id end

  return store._run_with_session_lock(id, function()
    return store._take_saved_pause(id, expected_pause_id)
  end)
end

function store._get_sort_key(entry)
  return tonumber(entry.updated_at) or 0
end

function store.collect_sessions(cwd)
  local entries = {}

  for _, id in ipairs(fs.list_dir(store.get_root())) do
    local meta = store.read_session_meta(id)

    if meta and (cwd == nil or meta.cwd == cwd) then
      store._repair_title(id, meta)
      meta.id = id
      entries[#entries + 1] = meta
    end
  end

  table.sort(entries, function(a, b)
    local left, right = store._get_sort_key(a), store._get_sort_key(b)

    if left ~= right then return left > right end

    return a.id > b.id
  end)

  return entries
end

function store.slice_sessions(entries, cursor, page)
  page = page or store.PAGE
  cursor = math.floor(math.max(tonumber(cursor) or 0, 0))
  local out = {}

  for index = cursor + 1, math.min(cursor + page, #entries) do
    out[#out + 1] = entries[index]
  end

  return { entries = out, cursor = cursor + page < #entries and (cursor + page) or nil }
end

function store.find_sessions(cwd, cursor, page)
  return store.slice_sessions(store.collect_sessions(cwd), cursor, page)
end

function store.delete_session(id)
  if not store.has_session(id) then return nil, 'no stored session ' .. tostring(id) end

  if not fs.remove_dir(store._get_dir(id)) then return nil, 'could not remove ' .. store._get_dir(id) end

  return true
end

return store
