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
  return {
    {
      theme.WAITING_ICON,
      { 'waiting for a free turn: other sessions are running', 'UiWarn' },
      { ' (max_running)', 'UiMuted' },
    },
  }
end

return queue
