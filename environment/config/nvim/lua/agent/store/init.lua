local fs = require('core.system.fs')
local messages = require('agent.messages')

local store = {}

store.DIR = 'tin/sessions'

store.PAGE = 50

store.TITLE_LONG = 60

local function get_dir(id)
  return fs.joinpath(store.get_root(), id)
end

local function get_meta_path(id)
  return fs.joinpath(get_dir(id), 'meta.json')
end

local function get_history_path(id)
  return fs.joinpath(get_dir(id), 'history.jsonl')
end

local function read_text(path)
  local lines = fs.read_file(path)

  return lines and table.concat(lines, '\n') or nil
end

local function put(path, text)
  local directory = fs.dirname(path)

  if not fs.is_dir(directory) then fs.make_dir(directory) end

  local temporary = path .. '.tmp'
  local fd = io.open(temporary, 'wb')

  if not fd then return nil, 'could not write ' .. temporary end

  fd:write(text)
  fd:close()

  if not os.rename(temporary, path) then
    os.remove(temporary)

    return nil, 'could not replace ' .. path
  end

  return true
end

local function append(path, text)
  local directory = fs.dirname(path)

  if not fs.is_dir(directory) then fs.make_dir(directory) end

  local fd = io.open(path, 'ab')

  if not fd then return nil, 'could not append to ' .. path end

  fd:write(text)
  fd:close()

  return true
end

function store.get_root()
  return fs.joinpath(fs.state_dir(), store.DIR)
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

local function find_prompt_title(blocks)
  for _, block in ipairs(type(blocks) == 'table' and blocks or {}) do
    if type(block) == 'table' and block.block_kind == 'prompt' and type(block.content) == 'string' then
      return store.make_title(block.content)
    end
  end
end

function store.has_conversation(id)
  return type(id) == 'string' and fs.is_dir(get_dir(id))
end

function store.is_taken(id)
  return store.has_conversation(id)
end

function store.read_meta(id)
  local text = read_text(get_meta_path(id))

  if not text then return nil end

  local ok, meta = pcall(vim.json.decode, text)

  if not ok or type(meta) ~= 'table' then return nil end

  return meta
end

function store.write_meta(id, meta)
  local ok, text = pcall(vim.json.encode, meta)

  if not ok then return nil, 'could not encode the session' end

  return put(get_meta_path(id), text)
end

function store.create(id, meta)
  if store.has_conversation(id) then return nil, 'the session already exists' end

  if not fs.make_dir(get_dir(id)) then return nil, 'could not create ' .. get_dir(id) end

  local ok, err = store.write_meta(id, meta)

  if not ok then return nil, err end

  return true
end

function store.touch(id, changes)
  local meta = store.read_meta(id)

  if not meta then return nil, 'no stored session ' .. tostring(id) end

  for key, value in pairs(changes) do
    meta[key] = value
  end

  return store.write_meta(id, meta)
end

function store.append(id, history, from)
  from = from or 0

  if type(history) ~= 'table' or #history <= from then return true end

  local kept = {}

  for index = from + 1, #history do
    kept[#kept + 1] = history[index]
  end

  local ok, text = pcall(messages.dump_json, kept)

  if not ok then return nil, 'could not encode the history' end

  return append(get_history_path(id), text .. '\n')
end

function store.read_history(id)
  local text = read_text(get_history_path(id))

  if not text then return nil, 'no history for ' .. tostring(id) end

  local history = {}

  for line in text:gmatch('[^\n]+') do
    local ok, parsed = pcall(messages.load_json, line)

    if ok and parsed then
      for _, message in ipairs(parsed) do
        history[#history + 1] = message
      end
    end
  end

  if #history == 0 then return nil, 'unreadable history for ' .. tostring(id) end

  return history
end

function store.load(id, cwd)
  local meta = store.read_meta(id)

  if not meta then return nil, 'no stored session ' .. tostring(id) end

  if cwd and meta.cwd ~= cwd then return nil, 'the session belongs to another directory' end

  local history, err = store.read_history(id)

  if not history then return nil, err end

  return meta, history
end

local function get_sort_key(entry)
  return tonumber(entry.updated_at) or 0
end

function store.find_conversations(cwd, cursor, page)
  page = page or store.PAGE
  cursor = math.max(tonumber(cursor) or 0, 0)

  local entries = {}

  for _, id in ipairs(fs.list_dir(store.get_root())) do
    local meta = store.read_meta(id)

    if meta and (cwd == nil or meta.cwd == cwd) then
      meta.id = id
      entries[#entries + 1] = meta
    end
  end

  table.sort(entries, function(a, b)
    local left, right = get_sort_key(a), get_sort_key(b)

    if left ~= right then return left > right end

    return a.id > b.id
  end)

  local out = {}

  for index = cursor + 1, math.min(cursor + page, #entries) do
    out[#out + 1] = entries[index]
  end

  return out, cursor + page < #entries and (cursor + page) or nil
end

function store.delete(id)
  if not store.has_conversation(id) then return nil, 'no stored session ' .. tostring(id) end

  if not fs.remove_dir(get_dir(id)) then return nil, 'could not remove ' .. get_dir(id) end

  return true
end

function store.find_title(history)
  for _, message in ipairs(type(history) == 'table' and history or {}) do
    local title = message and find_prompt_title(message.blocks)

    if title then return title end
  end
end

return store
