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

  local mod, err = vex.get_module('status_line')
  if err then error(err) end

  return vex.build_chunks(
    mod.build_tail(vex.build_spans(lead), glyph.SEPARATOR .. 'the agent is replaying this session')
  )
end

return loading
