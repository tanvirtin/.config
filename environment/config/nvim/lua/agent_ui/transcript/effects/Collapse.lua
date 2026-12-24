local tone = require('ui.tone')
local Timer = require('core.Timer')
local Object = require('core.Object')
local tokens = require('ui.design.motion')
local ASK = require('agent_ui.types.events').ASK
local theme = require('agent_ui.transcript.theme')
local permission = require('agent_ui.types.permission')
local elicitation = require('agent_ui.types.elicitation')
local status_line = require('agent_ui.transcript.status_line')

local Collapse = Object:extend()

Collapse.REFUSAL_WINDOW_MS = 2000

function Collapse:constructor(view)
  return {
    view = view,
    closing = nil,
    pulse = nil,
    last_prompt = nil,
    last_step = nil,
    last_error = nil,
  }
end

function Collapse:_refused(now, prompt)
  if prompt and prompt.kind == ASK.elicitation then
    local result = prompt.future and prompt.future.done and prompt.future.result
    return result ~= nil and result.action ~= elicitation.ACTION.accept
  end

  if prompt and prompt.future and prompt.future.done and type(prompt.future.result) == 'table' then
    local decision = prompt.future.result
    if decision.kind ~= nil then return not permission.allows(decision.kind) end
  end

  local permissions = self.view.session.permissions
  local decisions = permissions and permissions:decisions() or {}
  local last = decisions[#decisions]

  return last ~= nil
    and last.time ~= nil
    and now - last.time < Collapse.REFUSAL_WINDOW_MS
    and not permission.allows(last.kind)
end

function Collapse:_capture_card(document, previous, now)
  local shown = document.status and document.status.lines
  local captured = shown and status_line.card_of(shown) or {}

  if #captured > 0 then return captured end

  return status_line.card_of(status_line.lines(previous, now))
end

function Collapse:_build_pulse(prompt, now)
  local previous = self.last_prompt
  local prev_step = self.last_step
  local prev_error = self.last_error

  self.last_prompt = prompt
  self.last_step = prompt and prompt.step or nil
  self.last_error = prompt and prompt.error or nil

  if not prompt then return nil end

  if previous == nil then return { started = now, tone = tone.WARN, ms = tokens.DURATION.fast } end

  if previous ~= prompt or (prompt.step ~= nil and prompt.step ~= prev_step) then
    return { started = now, tone = tone.ACCENT, ms = tokens.DURATION.moderate }
  end

  if prompt.error ~= nil and prompt.error ~= prev_error then
    return { started = now, tone = tone.ERROR, ms = tokens.DURATION.fast }
  end

  return nil
end

function Collapse:before(state)
  local document = self.view.document
  local previous = document.state
  local prev_asks = previous.asks or {}
  local next_asks = state.asks or {}

  if theme.reduced() then
    self.closing, self.pulse = nil, nil
    self.last_prompt = next_asks[1]
    self.last_step = next_asks[1] and next_asks[1].step or nil
    self.last_error = next_asks[1] and next_asks[1].error or nil
    document.state.closing, document.state.card_pulse = nil, nil
    return false
  end

  local now = Timer.now()

  if #next_asks > 0 then
    self.closing = nil
    document.state.closing = nil

    local pulse = self:_build_pulse(next_asks[1], now)
    if pulse then
      self.pulse = pulse
      document.state.card_pulse = pulse
      return true
    end

    return false
  end

  self.last_prompt, self.last_step, self.last_error = nil, nil, nil
  self.pulse = nil
  document.state.card_pulse = nil

  if #prev_asks == 0 then return false end

  local card = self:_capture_card(document, previous, now)

  if #card == 0 then return false end

  self.closing = { lines = card, started = now, tone = self:_refused(now, prev_asks[1]) and tone.ERROR or tone.ACCENT }
  document.state.closing = self.closing

  return true
end

function Collapse:step(now)
  local view, closing, pulse = self.view, self.closing, self.pulse
  local valid = view.buffer:is_valid()
  local closing_alive = valid and closing ~= nil and now - closing.started < status_line.closing_ms()
  local pulse_alive = valid and pulse ~= nil and now - pulse.started < pulse.ms

  if not closing_alive and closing and view.document.state.closing == closing then
    view.document.state.closing = nil
    self.closing = nil
  end

  if not pulse_alive and pulse and view.document.state.card_pulse == pulse then
    view.document.state.card_pulse = nil
    self.pulse = nil
  end

  if valid then
    view.document:refresh_status()
    if closing and view.following and view.windows then view.following:sync_all(view:windows()) end
  end

  return closing_alive or pulse_alive
end

return Collapse
