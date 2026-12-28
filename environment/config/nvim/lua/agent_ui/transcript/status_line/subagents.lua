local pact_render = require('ui.pact.render')
local theme = require('agent_ui.transcript.theme')
local status_view = require('ui.pact.gen.status_line')

local subagents = { id = 'subagents', order = 40, exclusive = true }

function subagents.applies(state)
  return not state.running and next(state.active or {}) ~= nil
end

function subagents.lines(state, now)
  local count = 0

  for _ in pairs(state.active) do
    count = count + 1
  end

  local projected, err = pact_render.build_view(status_view.StatusLine, {
    initial_ports = {
      status = {
        model = {
          id = 'status-subagents',
          kind = 'subagents',
          icon = '',
          icon_hl = '',
          lead_spans = pact_render.build_spans(theme.working(now, nil, 'work', state.owner)),
          has_mid_space = false,
          mid_spans = {},
          prompt_text = '',
          has_elapsed = false,
          elapsed_text = '',
          separator = '',
          interrupt_key = '',
          tail_text = ' ' .. theme.plural(count, 'subagent') .. ' still working',
        },
      },
    },
  })
  if err then error(err) end

  return pact_render.build_chunks(projected.plan)
end

return subagents
