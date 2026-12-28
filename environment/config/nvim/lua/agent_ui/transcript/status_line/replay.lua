local glyph = require('ui.design.glyph')
local pact_render = require('ui.pact.render')
local theme = require('agent_ui.transcript.theme')
local status_view = require('ui.pact.gen.status_line')

local loading = { id = 'loading', order = 30, exclusive = true }

function loading.applies(state)
  return state.loading == true and not state.running
end

function loading.lines(_, now)
  local lead = { theme.loader('loading', now) }
  for _, chunk in ipairs(theme.shimmer('loading', 'Accent', now, 'UiAccent')) do
    lead[#lead + 1] = chunk
  end

  local projected, err = pact_render.build_view(status_view.StatusLine, {
    initial_ports = {
      status = {
        model = {
          id = 'status-loading',
          kind = 'loading',
          icon = '',
          icon_hl = '',
          lead_spans = pact_render.build_spans(lead),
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

  return pact_render.build_chunks(projected.plan)
end

return loading
