local vex = require('ui.vex')
local theme = require('agent_ui.transcript.theme')

local queue = {}

queue.held = { id = 'held', order = 45, exclusive = true }

function queue.applies(state)
  return #(state.queue or {}) > 0
end

function queue.held.applies(state)
  return not state.running and state.held and queue.applies(state)
end

function queue.held.lines()
  local icon = theme.WAITING_ICON
  local plan, err = vex.render_view('agent_ui.transcript.status_line', 'HeldStatus', {
    icon = icon[1],
    icon_hl = icon[2] or 'UiWarn',
  })
  if err then error(err) end

  return vex.build_chunks(plan)
end

return queue
