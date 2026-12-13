local identifier = {}

function identifier.generate(prefix, env)
  return prefix .. string.format('%032x', env.generate_id())
end

return identifier
