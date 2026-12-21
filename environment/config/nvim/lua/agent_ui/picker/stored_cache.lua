local fs = require('core.system.fs')
local json = require('core.utils.json')
local object = require('core.utils.object')

local stored_cache = {}

local by_dir = {}

function stored_cache.read(dir, agent)
  local path = fs.cache_path('agent-sessions', dir .. '\n' .. agent)
  local lines = fs.read_file(path)
  if not lines then return {} end
  local entries = json.decode(lines[1])
  for _, entry in ipairs(entries) do
    if
      entry.agent ~= agent
      or type(entry.id) ~= 'string'
      or (entry.title ~= nil and type(entry.title) ~= 'string')
      or (entry.updated_at ~= nil and type(entry.updated_at) ~= 'string')
    then
      return {}
    end
  end
  return entries
end

function stored_cache.save(dir, agent, entries)
  if not fs.is_dir(dir) then return end
  fs.write_cache(fs.cache_path('agent-sessions', dir .. '\n' .. agent), json.encode(entries))
end

function stored_cache.get(dir, names)
  by_dir[dir] = by_dir[dir] or {}
  local agents = by_dir[dir]
  local entries = {}

  for _, name in ipairs(names) do
    if not agents[name] then
      local ok, stored = pcall(stored_cache.read, dir, name)
      agents[name] = ok and stored or {}
    end
    for _, entry in ipairs(agents[name]) do
      entries[#entries + 1] = entry
    end
  end

  if #entries == 0 then return nil end

  return entries
end

function stored_cache.put(dir, agent, entries)
  by_dir[dir] = by_dir[dir] or {}
  if object.deep_equal(by_dir[dir][agent], entries) then return end
  by_dir[dir][agent] = entries
  pcall(stored_cache.save, dir, agent, entries)
end

function stored_cache.remove(dir, agent, id)
  local stored = by_dir[dir] and by_dir[dir][agent]

  if not stored then return end

  local kept = {}

  for _, entry in ipairs(stored) do
    if entry.id ~= id then kept[#kept + 1] = entry end
  end

  stored_cache.put(dir, agent, kept)
end

function stored_cache.clear()
  by_dir = {}
end

return stored_cache
