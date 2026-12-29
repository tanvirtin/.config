local vex = require('ui.vex')
local glyph = require('ui.design.glyph')
local theme = require('agent_ui.transcript.theme')

local loading = { id = 'loading', order = 30, exclusive = true }

function loading.applies(state)
  return state.loading == true and not state.running
end

function loading.lines(_, now)
  local lead = { theme.loader('loading', now) }
  for _, chunk in ipairs(theme.shimmer('loading', 'Accent', now, 'UiAccent')) do
    lead[#lead + 1] = chunk
  end

  local plan, err = vex.render_view('agent_ui.transcript.status_line', 'TailStatus', {
    lead_spans = vex.build_spans(lead),
    tail_text = glyph.SEPARATOR .. 'the agent is replaying this session',
  })
  if err then error(err) end

  return vex.build_chunks(plan)
end

return loading
