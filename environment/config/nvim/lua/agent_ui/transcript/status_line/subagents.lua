local vex = require('ui.vex')
local theme = require('agent_ui.transcript.theme')

local subagents = { id = 'subagents', order = 40, exclusive = true }

function subagents.applies(state)
  return not state.running and next(state.active or {}) ~= nil
end

function subagents.lines(state, now)
  local count = 0

  for _ in pairs(state.active) do
    count = count + 1
  end

  local mod, err = vex.get_module('status_line')
  if err then error(err) end

  return vex.build_chunks(
    mod.build_tail(
      vex.build_spans(theme.working(now, nil, 'work', state.owner)),
      ' ' .. theme.plural(count, 'subagent') .. ' still working'
    )
  )
end

return subagents
