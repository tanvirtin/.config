local pact = require('ui.pact')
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

  local projected, err = pact.render('status_line', 'StatusLine', {
    initial_ports = {
      status = {
        model = {
          id = 'status-loading',
          kind = 'loading',
          icon = '',
          icon_hl = '',
          lead_spans = pact.build_spans(lead),
          has_mid_space = false,
          mid_spans = {},
          prompt_text = '',
          has_elapsed = false,
          elapsed_text = '',
          separator = '',
          interrupt_key = '',
          tail_text = glyph.SEPARATOR .. 'the agent is replaying this session',
        },
      },
    },
  })
  if err then error(err) end

  return pact.build_chunks(projected.plan)
end

return loading
