local fs = require('core.system.fs')
local messages = require('agent.messages')
local errors = require('agent.errors')
local pause = require('agent.run.pause')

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
  local lines = fs.read_file(path)

  return lines and table.concat(lines, '\n') or nil
end

function store._load_record(text)
  local ok, document = pcall(vim.json.decode, text)
  if not ok or not vim.islist(document) then return nil end

  for _, message in ipairs(document) do
    if type(message) ~= 'table' or not vim.islist(message.blocks) then return nil end

    for _, block in ipairs(message.blocks) do
      if type(block) ~= 'table' then return nil end

      if block.block_kind == 'tool-call' or block.block_kind == 'tool-return' then
        if type(block.tool_call_id) ~= 'string' or block.tool_call_id == '' then return nil end
      end
    end
  end

  return messages.load(document)
end

function store._validate_tool_references(history, from)
  local first = math.max(from or 0, 1)
  while first > 1 and history[first].kind ~= 'response' do
    first = first - 1
  end

  local pending = {}
  for index = first, #history do
    local message = history[index]
    for _, block in ipairs(message.blocks) do
      if block.block_kind == 'tool-call' then
        pending[block.tool_call_id] = block.tool_name
      elseif block.block_kind == 'tool-return' then
        if pending[block.tool_call_id] ~= block.tool_name then return nil, block.tool_call_id end
        pending[block.tool_call_id] = nil
      end
    end
  end

  return true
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

function store._append(path, text)
  local directory = fs.dirname(path)

  if not fs.is_dir(directory) then fs.make_dir(directory) end

  local fd = io.open(path, 'ab')

  if not fd then return nil, 'could not append to ' .. path end

  local written = fd:write(text)
  local closed = fd:close()

  if not written or not closed then return nil, 'could not append to ' .. path end

  return true
end

function store.make_title(text)
  if type(text) ~= 'string' then return nil end

  text = vim.trim((text:gsub('%s+', ' ')))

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

function store.has_session(id)
  return store._is_valid_id(id) and fs.is_dir(store._get_dir(id))
end

function store.read_session_meta(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local text = store._read_text(store._get_meta_path(id))

  if not text then return nil end

  local ok, meta = pcall(vim.json.decode, text)

  if not ok or type(meta) ~= 'table' then return nil end
  if meta.schema ~= nil and meta.schema ~= 1 then return nil, 'unsupported session schema' end

  return meta
end

function store.write_session_meta(id, meta)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local ok, text = pcall(vim.json.encode, meta)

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

function store.append_history(id, history, from)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  from = from or 0

  if type(history) ~= 'table' or #history <= from then return true end

  local kept = {}

  for index = from + 1, #history do
    kept[#kept + 1] = history[index]
  end

  local ok, text = pcall(messages.dump_json, kept)

  if not ok then return nil, 'could not encode the history' end
  if not store._load_record(text) then return nil, 'history does not match the session schema' end

  local valid, tool_call_id = store._validate_tool_references(history, from)
  if not valid then return nil, 'unmatched tool return ' .. tool_call_id .. ' for ' .. id end

  return store._append(store._get_history_path(id), text .. '\n')
end

function store.read_history(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local text = store._read_text(store._get_history_path(id))

  if not text then return nil, 'no history for ' .. tostring(id) end

  local history = {}

  local record = 0

  for line in (text .. '\n'):gmatch('(.-)\n') do
    record = record + 1
    local parsed = store._load_record(line)

    if not parsed then return nil, string.format('invalid history record %d for %s', record, id) end

    vim.list_extend(history, parsed)
  end

  if #history == 0 then return nil, 'unreadable history for ' .. tostring(id) end

  local valid, tool_call_id = store._validate_tool_references(history)
  if not valid then return nil, 'unmatched tool return ' .. tool_call_id .. ' for ' .. id end

  return history
end

function store.load_session(id, cwd)
  local meta, metadata_error = store.read_session_meta(id)

  if not meta then return nil, metadata_error or ('no stored session ' .. tostring(id)) end

  if cwd and meta.cwd ~= cwd then return nil, 'the session belongs to another directory' end

  local history, err = store.read_history(id)

  if not history then return nil, err end

  return meta, history
end

function store._get_pause_path(id)
  return fs.joinpath(store._get_dir(id), 'pause.json')
end

function store._check_pause(paused)
  local ok, problem = pcall(pause.validate, paused)

  if ok then return true end

  return nil, errors.is(problem) and problem.message or tostring(problem)
end

function store.save_pause(id, paused)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local valid, problem = store._check_pause(paused)
  if not valid then return nil, problem end

  local history = store.read_history(id)
  if not history or #history ~= #paused.history then
    return nil, 'the pause does not match the stored history of ' .. id
  end

  local ok, text = pcall(vim.json.encode, {
    history_length = #paused.history,
    pending_tool_calls = paused.pending_tool_calls,
    resume_state = paused.resume_state,
  })

  if not ok then return nil, 'could not encode the pause' end

  return store._put(store._get_pause_path(id), text)
end

function store.has_pause(id)
  return store._is_valid_id(id) and fs.exists(store._get_pause_path(id))
end

function store.take_pause(id)
  if not store._is_valid_id(id) then return nil, 'invalid session ID' end

  local path = store._get_pause_path(id)
  local text = store._read_text(path)

  if not text then return nil, 'no pause for ' .. id end

  local ok, stored = pcall(vim.json.decode, text)
  if not ok or type(stored) ~= 'table' or type(stored.resume_state) ~= 'table' then
    return nil, 'unreadable pause for ' .. id
  end

  local history, err = store.read_history(id)
  if not history then return nil, err end

  if #history ~= stored.history_length then return nil, 'the pause does not match the stored history of ' .. id end

  local resume_state = stored.resume_state
  resume_state.tools_failed_this_round = resume_state.tools_failed_this_round or resume_state.failed_tools
  resume_state.tools_succeeded_this_round = resume_state.tools_succeeded_this_round or resume_state.succeeded_tools
  resume_state.failed_tools, resume_state.succeeded_tools = nil, nil

  local paused = {
    status = 'paused',
    history = history,
    pending_tool_calls = stored.pending_tool_calls or stored.pending,
    resume_state = resume_state,
    usage = resume_state.usage,
  }

  local valid, problem = store._check_pause(paused)
  if not valid then return nil, problem end

  if not os.remove(path) then return nil, 'could not take the pause for ' .. id end

  return paused
end

function store._get_sort_key(entry)
  return tonumber(entry.updated_at) or 0
end

function store.collect_sessions(cwd)
  local entries = {}

  for _, id in ipairs(fs.list_dir(store.get_root())) do
    local meta = store.read_session_meta(id)

    if meta and (cwd == nil or meta.cwd == cwd) then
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

  return out, cursor + page < #entries and (cursor + page) or nil
end

function store.find_sessions(cwd, cursor, page)
  return store.slice_sessions(store.collect_sessions(cwd), cursor, page)
end

function store.delete_session(id)
  if not store.has_session(id) then return nil, 'no stored session ' .. tostring(id) end

  if not fs.remove_dir(store._get_dir(id)) then return nil, 'could not remove ' .. store._get_dir(id) end

  return true
end

function store.find_title(history)
  for _, message in ipairs(type(history) == 'table' and history or {}) do
    local title = message and store._find_prompt_title(message.blocks)

    if title then return title end
  end
end

return store
