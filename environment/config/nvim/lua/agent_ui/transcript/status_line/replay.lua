local list = require('core.utils.list')
local glyph = require('ui.design.glyph')
local theme = require('agent_ui.transcript.theme')

local loading = { id = 'loading', order = 30, exclusive = true }

function loading.applies(state)
  return state.loading == true and not state.running
end

function loading.lines(state, now)
  local line = { theme.loader('loading', now) }

  list.extend(line, theme.shimmer('loading', 'Accent', now, 'UiAccent'))
  line[#line + 1] = { glyph.SEPARATOR .. 'the agent is replaying this session', 'UiMuted' }

  return { line }
end

return loading
