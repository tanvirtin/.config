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

  local plan, err = vex.render_view('agent_ui.transcript.status_line', 'TailStatus', {
    lead_spans = vex.build_spans(theme.working(now, nil, 'work', state.owner)),
    tail_text = ' ' .. theme.plural(count, 'subagent') .. ' still working',
  })
  if err then error(err) end

  return vex.build_chunks(plan)
end

return subagents
