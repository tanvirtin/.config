local stored_cache = {}

local by_dir = {}

local function agents_for(dir)
  by_dir[dir] = by_dir[dir] or {}

  return by_dir[dir]
end

function stored_cache.get(dir)
  local agents = by_dir[dir]

  if not agents then return nil end

  local entries = {}

  for _, stored in pairs(agents) do
    for _, entry in ipairs(stored) do
      entries[#entries + 1] = entry
    end
  end

  if #entries == 0 then return nil end

  return entries
end

function stored_cache.put(dir, agent, entries)
  agents_for(dir)[agent] = entries
end

function stored_cache.remove(dir, agent, id)
  local stored = by_dir[dir] and by_dir[dir][agent]

  if not stored then return end

  local kept = {}

  for _, entry in ipairs(stored) do
    if entry.id ~= id then kept[#kept + 1] = entry end
  end

  by_dir[dir][agent] = kept
end

function stored_cache.clear()
  by_dir = {}
end

return stored_cache
