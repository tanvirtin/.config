local capability_frame = {}

function capability_frame.is_valid_name(name)
  return type(name) == 'string'
    and name:match('^[a-z][a-z0-9_]*$') ~= nil
    and not name:find('__', 1, true)
    and name:sub(-1) ~= '_'
end

function capability_frame.is_valid_tag(name)
  return capability_frame.is_valid_name(name) and name ~= 'system' and name:sub(-5) ~= '_diff'
end

function capability_frame.count(text, needle)
  local total, start = 0, 1

  while true do
    local found, finish = text:find(needle, start, true)

    if not found then return total end

    total = total + 1
    start = finish + 1
  end
end

function capability_frame.get_kind_name(kind)
  return kind:match('[^.]*$')
end

return capability_frame
