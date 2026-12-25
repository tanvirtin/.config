local Timer = require('core.Timer')
local motion = require('ui.motion')
local Object = require('core.Object')
local settings = require('agent_ui.settings')
local theme = require('agent_ui.transcript.theme')

local Scroll = Object:extend()

function Scroll:constructor(view)
  return {
    view = view,
    window = nil,
    target = 0,
    moved = 0,
    started = 0,
    ms = 0,
    last_view = nil,
    stepping = false,
  }
end

function Scroll:cancel()
  self.window = nil
  self.target = 0
  self.moved = 0
  self.last_view = nil
end

function Scroll:_is_same_view(a, b)
  return a.topline == b.topline
    and (a.topfill or 0) == (b.topfill or 0)
    and (a.skipcol or 0) == (b.skipcol or 0)
    and a.lnum == b.lnum
end

function Scroll:_apply(window, delta)
  if delta == 0 then return false end

  local before = window:get_view()
  local count = math.abs(delta)

  if delta > 0 then
    window:scroll_down(count)
    window:normal(count .. 'gj')
  else
    window:scroll_up(count)
    window:normal(count .. 'gk')
  end

  local after = window:get_view()

  return not self:_is_same_view(before, after)
end

function Scroll:scroll(window, delta)
  if not window or not window:is_valid() or delta == 0 then return false end

  local ms = settings.transcript:get('scroll_ms')

  if theme.reduced() or ms <= 0 then
    self:cancel()
    self:_apply(window, delta)
    self.view:watch({ window })

    return false
  end

  local remaining = 0

  if
    self.window
    and self.window.win_id == window.win_id
    and self.last_view
    and self:_is_same_view(window:get_view(), self.last_view)
  then
    remaining = self.target - self.moved
  end

  local total = remaining + delta

  if total == 0 then
    self:cancel()

    return false
  end

  self.window = window
  self.target = total
  self.moved = 0
  self.started = Timer.now()
  self.ms = ms
  self.last_view = window:get_view()

  return true
end

function Scroll:step(now)
  local window = self.window

  if not window or not window:is_valid() or window:get_buffer().bufnr ~= self.view.bufnr then
    self:cancel()

    return false
  end

  if self.last_view and not self:_is_same_view(window:get_view(), self.last_view) then
    self:cancel()

    return false
  end

  local progress = self.ms > 0 and motion.clamp((now - self.started) / self.ms) or 1
  local want = progress >= 1 and self.target or math.floor(self.target * motion.ease.out_cubic(progress) + 0.5)

  if want == 0 and progress < 1 then want = self.target > 0 and 1 or -1 end

  local delta = want - self.moved

  if delta ~= 0 then
    self.stepping = true
    local changed = self:_apply(window, delta)
    self.stepping = false

    if not changed then
      self.view:watch({ window })
      self:cancel()

      return false
    end

    self.moved = want
    self.view:watch({ window })
    self.last_view = window:get_view()
  end

  if progress >= 1 or self.moved == self.target then
    self:cancel()

    return false
  end

  return true
end

return Scroll
