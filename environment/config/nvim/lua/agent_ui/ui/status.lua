local lazy = require('core.lazy')

local pact = require('ui.pact')
local compact = require('compact')
local console = lazy('core.console')
local client = lazy('agent_ui.client')
local glyph = require('ui.design.glyph')
local Window = lazy('core.editor.Window')
local display = lazy('agent_ui.ui.display')
local theme = lazy('agent_ui.transcript.theme')
local session_types = lazy('agent_ui.types.session')
local motions = lazy('agent_ui.transcript.view.motions')
local SessionPicker = lazy('agent_ui.picker.SessionPicker')

local status = {}

function status.list()
  local ok, sessions = pcall(client.sessions)

  return ok and (sessions or {}) or {}
end

function status.waiting(list)
  local waiting = {}

  for _, session in ipairs(list or status.list()) do
    if #(session:waiting() or {}) > 0 then waiting[#waiting + 1] = session end
  end

  return waiting
end

function status.summary(list)
  local running, agents, waiting = 0, 0, 0

  for _, session in ipairs(list or {}) do
    if session:running() then running = running + 1 end

    local summary = session.subagents and session.subagents:summary() or { active = 0 }

    agents = agents + (summary.active or 0)
    waiting = waiting + #(session:waiting() or {})
  end

  return { running = running, agents = agents, waiting = waiting }
end

function status.text(list)
  local sessions = list or status.list()
  local counts = status.summary(sessions)
  local waiting = status.waiting(sessions)
  local waiting_text = nil

  if #waiting > 0 then
    local icon = theme.WAITING_ICON[1]
    waiting_text = #waiting == 1
        and (icon .. 'waiting in ' .. compact.line(waiting[1].title or waiting[1].key or 'a session', 32))
      or (icon .. counts.waiting .. ' waiting')
  end

  local projected, err = pact.render('agent_status', 'AgentStatusSummary', {
    props = {
      data = {
        running_text = counts.running > 0 and (theme.working_text() .. ' ' .. counts.running .. ' running') or nil,
        agents_text = counts.agents > 0 and theme.plural(counts.agents, 'agent') or nil,
        waiting_text = waiting_text,
        separator = glyph.SEPARATOR,
      },
    },
  })
  if err then error(err) end

  return projected.plan.lines[1] or ''
end

function status.current()
  local view = display.last()
  local session = view and view.session

  if not session or session.state == 'closed' then return nil end

  return session
end

function status.current_text()
  local session = status.current()

  if not session then return '' end

  local projected, err = pact.render('agent_status', 'CurrentSessionBadge', {
    props = {
      data = {
        icon = glyph.STATUS.current,
        key = session.key,
        title = compact.line(session_types.label(session), 32),
        separator = glyph.SEPARATOR,
        state = #(session:waiting() or {}) > 0 and 'waiting' or session:running() and 'running' or 'idle',
      },
    },
  })
  if err then error(err) end

  return projected.plan.lines[1] or ''
end

function status.visible(list)
  local counts = status.summary(list or status.list())

  return counts.running + counts.agents + counts.waiting > 0
end

function status.jump()
  local active_sessions = {}

  for _, session in ipairs(status.list()) do
    local agents = session.subagents and session.subagents:summary().active or 0
    if session:running() or #session:waiting() > 0 or agents > 0 then
      active_sessions[#active_sessions + 1] = session
    end
  end

  if #active_sessions == 1 then return display.open(active_sessions[1]) end

  return SessionPicker.launch({ dir = client.dir() })
end

function status.open_current()
  local session = status.current()

  if session then return display.open(session) end

  return status.jump()
end

function status.to_waiting()
  local waiting = status.waiting()

  if #waiting == 0 then return console.notify_now('Agent: no session is waiting for you', 'info') end

  if #waiting > 1 then return SessionPicker.launch({ dir = client.dir() }) end

  local session = waiting[1]
  local view = display.view(display.open(session))

  if not view then return end

  local window = Window.get_current()

  if window:get_buffer().bufnr == view.bufnr then
    window:set_cursor({ 1, 0 })
    motions.jump(view, motions.KIND.waiting, 1)
  end

  return view
end

return status
