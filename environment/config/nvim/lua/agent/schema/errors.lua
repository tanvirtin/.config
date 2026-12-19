local json = require('core.utils.json')

local errors = {}

function errors.add(list, path)
  local copy = {}

  for index, key in ipairs(path) do
    copy[index] = key
  end

  list[#list + 1] = copy
end

function errors.build_child_path(path, key)
  local out = {}

  for index, existing in ipairs(path) do
    out[index] = existing
  end

  out[#out + 1] = key

  return out
end

function errors.build_ancestor_path(path, up)
  local out = {}

  for index = 1, math.max(#path - (up or 0), 0) do
    out[index] = path[index]
  end

  return out
end

function errors.merge(into, from)
  for _, path in ipairs(from) do
    into[#into + 1] = path
  end
end

function errors.convert_paths(list)
  local seen, out = {}, {}

  for _, path in ipairs(list) do
    local converted = {}

    for index, key in ipairs(path) do
      converted[index] = type(key) == 'number' and key - 1 or key
    end

    local identity = json.encode(converted)

    if not seen[identity] then
      seen[identity] = true
      out[#out + 1] = converted
    end
  end

  return out
end

return errors
