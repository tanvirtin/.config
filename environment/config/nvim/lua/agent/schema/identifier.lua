local identifier = {}

function identifier.generate(prefix, env)
  return prefix .. string.format('%032x', env.next_id())
end

return identifier
