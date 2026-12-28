local pact_render = require('ui.pact.render')
local theme = require('agent_ui.transcript.theme')
local status_view = require('ui.pact.gen.status_line')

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
  local projected, err = pact_render.build_view(status_view.StatusLine, {
    initial_ports = {
      status = {
        model = {
          id = 'status-held',
          kind = 'held',
          icon = icon[1],
          icon_hl = icon[2] or 'UiWarn',
          lead_spans = {},
          has_mid_space = false,
          mid_spans = {},
          prompt_text = '',
          has_elapsed = false,
          elapsed_text = '',
          separator = '',
          interrupt_key = '',
          tail_text = '',
        },
      },
    },
  })
  if err then error(err) end

  return pact_render.build_chunks(projected.plan)
end

return queue
