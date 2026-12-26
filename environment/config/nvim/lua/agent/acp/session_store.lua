local list = require('core.utils.list')
local object = require('core.utils.object')
local policy = require('acp.policy')
local store = require('agent.store')

local session_store = {}

local LIST_CACHE_SIZE = 8

session_store.DEFAULT_MODE = 'ask'
session_store.MODES = {
  {
    value = 'ask',
    name = 'Ask',
    description = 'Ask before buffer edits, saves, shell commands, and Lua',
  },
  {
    value = 'accept_edits',
    name = 'Accept edits',
    description = 'Auto-approve buffer edits and saves; ask before shell and Lua',
  },
  {
    value = 'plan',
    name = 'Plan',
    description = 'Read-only inspection and planning; no edits or commands',
  },
  {
    value = 'auto',
    name = 'Auto',
    description = 'Auto-approve edits, saves, shell commands, and Lua',
  },
}

function session_store.get_mode_options(session)
  local options = {}

  for _, entry in ipairs(session_store.MODES) do
    if policy.can_use_mode(entry.value, session.ceiling) then
      options[#options + 1] = {
        value = entry.value,
        name = entry.name,
        description = entry.description,
      }
    end
  end

  return options
end

function session_store.parse_meta(meta, default_thinking)
  if meta == nil then return { thinking = default_thinking } end
  if type(meta) ~= 'table' then return nil, 'Invalid _meta' end

  local read_only = meta.read_only
  if read_only ~= nil and type(read_only) ~= 'boolean' then return nil, 'Invalid _meta.read_only' end

  local allow_exec = meta.allow_exec
  if allow_exec ~= nil and type(allow_exec) ~= 'boolean' then return nil, 'Invalid _meta.allow_exec' end

  local ceiling = meta.ceiling
  if ceiling ~= nil and not policy.is_valid_policy(ceiling) then return nil, 'Invalid _meta.ceiling' end

  local mode = meta.mode
  if mode ~= nil and not policy.is_valid_mode(mode) then return nil, 'Invalid _meta.mode' end

  local thinking = meta.thinking
  if thinking == nil then thinking = default_thinking end
  if thinking ~= nil and type(thinking) ~= 'boolean' then return nil, 'Invalid _meta.thinking' end

  local allowed_tools = meta.tools
  if allowed_tools ~= nil then
    if not list.is_list(allowed_tools) then return nil, 'Invalid _meta.tools' end
    for _, name in ipairs(allowed_tools) do
      if type(name) ~= 'string' or name == '' then return nil, 'Invalid _meta.tools' end
    end
  end

  local output_schema = meta.output_schema
  if output_schema ~= nil and type(output_schema) ~= 'table' then return nil, 'Invalid _meta.output_schema' end

  return {
    read_only = read_only == true,
    allow_exec = allow_exec,
    ceiling = ceiling and object.deep_copy(ceiling) or nil,
    mode = mode,
    thinking = thinking,
    allowed_tools = allowed_tools and object.deep_copy(allowed_tools) or nil,
    output_schema = output_schema and object.deep_copy(output_schema) or nil,
  }
end

function session_store.build_meta_fields(session)
  return {
    mode = session.mode,
    ceiling = session.ceiling,
    model_id = session.model_id,
    thinking = session.thinking,
    allowed_tools = session.allowed_tools,
    output_schema = session.output_schema,
  }
end

function session_store.sync_meta(session_id, session)
  if not session.stored then return end

  store.update_session_meta(session_id, session_store.build_meta_fields(session))
end

function session_store.restore_meta(session, meta)
  if type(meta) ~= 'table' then return end

  if policy.is_valid_policy(meta.ceiling) then session.ceiling = policy.clip(session.ceiling, meta.ceiling) end
  if policy.is_valid_mode(meta.mode) and policy.can_use_mode(meta.mode, session.ceiling) then
    session.mode = meta.mode
  elseif not policy.can_use_mode(session.mode, session.ceiling) then
    session.mode = policy.MODE.plan
  end
  if session.thinking == nil and type(meta.thinking) == 'boolean' then session.thinking = meta.thinking end
  if not session.allowed_tools and list.is_list(meta.allowed_tools) then
    session.allowed_tools = object.deep_copy(meta.allowed_tools)
  end
  if not session.output_schema and type(meta.output_schema) == 'table' then
    session.output_schema = object.deep_copy(meta.output_schema)
  end
end

function session_store.persist(session_id, session, paused)
  local now = os.time()

  if not session.stored then
    local initial_meta = object.extend(
      { cwd = session.cwd, created_at = now, updated_at = now, schema = 1 },
      session_store.build_meta_fields(session)
    )
    local created, err = store.create_session(session_id, initial_meta)
    if not created then return nil, err end

    session.stored = true
  end

  local saved, err
  if paused then
    saved, err = store.save_pause(session_id, paused, session.persisted_history_length)
  else
    saved, err = store.append_history(session_id, session.history, session.persisted_history_length)
  end
  if not saved then return nil, err end

  if paused then session.history = paused.history end
  session.persisted_history_length = #session.history
  session.title = session.title or store.find_title(session.history)

  return store.update_session_meta(
    session_id,
    object.extend({ updated_at = now, title = session.title }, session_store.build_meta_fields(session))
  )
end

function session_store.get_page(server, cwd, cursor)
  local listing_id, offset
  if type(cursor) == 'string' then
    listing_id, offset = cursor:match('^(%d+):(%d+)$')
  end

  if cursor ~= nil then
    local listing = server.listings[tonumber(listing_id)]
    if not listing or listing.cwd ~= cwd then return nil end

    local page = store.slice_sessions(listing.entries, offset)
    local entries, next_offset = page.entries, page.cursor
    return { entries = entries, cursor = next_offset and (listing_id .. ':' .. next_offset) or nil }
  end

  local listing = store.collect_sessions(cwd)
  local page = store.slice_sessions(listing)
  local entries, next_offset = page.entries, page.cursor
  if not next_offset then return { entries = entries } end

  server.next_listing = server.next_listing + 1
  server.listings[server.next_listing] = { cwd = cwd, entries = listing }
  server.listings[server.next_listing - LIST_CACHE_SIZE] = nil

  return { entries = entries, cursor = server.next_listing .. ':' .. next_offset }
end

return session_store
