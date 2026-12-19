local target = {}

function target.resolve(preferred, sessions)
  if preferred and preferred.state ~= 'closed' then return preferred end

  local choices = {}

  for _, session in ipairs(sessions) do
    if session.state ~= 'closed' and not session.parent then choices[#choices + 1] = session end
  end

  if #choices == 1 then return choices[1] end

  return nil, choices
end

return target
