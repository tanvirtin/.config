local Object = require('core.Object')

local Follow = Object:extend()

function Follow:constructor()
  return {
    windows = {},
  }
end

function Follow._clip(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

function Follow._is_at_end(window)
  if not window:is_valid() then return false end
  local range = window:get_visible_range()
  local total = window:get_buffer():get_line_count()
  return range.bottom >= total
end

function Follow:get_state(window)
  local entry = self.windows[window.win_id]
  if not entry then
    entry = { mode = 'follow', view = nil }
    self.windows[window.win_id] = entry
  end
  return entry
end

function Follow:is_holding(window)
  return self:get_state(window).mode == 'hold'
end

function Follow:land(window)
  if not window:is_valid() then return self end
  local total = math.max(1, window:get_buffer():get_line_count())
  window:set_cursor({ total, 0 })
  local entry = self:get_state(window)
  entry.mode = 'follow'
  entry.view = window:get_view()
  return self
end

function Follow:observe(window)
  if not window:is_valid() then return self end
  local entry = self:get_state(window)
  local now = window:get_view()

  if not entry.view then
    entry.mode = Follow._is_at_end(window) and 'follow' or 'hold'
    entry.view = now
    return self
  end

  if now.topline ~= entry.view.topline or now.lnum ~= entry.view.lnum then
    local moved_down = now.lnum > entry.view.lnum or now.topline > entry.view.topline
    entry.mode = moved_down and Follow._is_at_end(window) and 'follow' or 'hold'
    entry.view = now
  end

  return self
end

function Follow:observe_all(windows)
  for _, window in ipairs(windows or {}) do
    self:observe(window)
  end
  return self
end

function Follow:sync(window)
  if not window:is_valid() then return self end
  local entry = self:get_state(window)
  local total = math.max(1, window:get_buffer():get_line_count())

  if entry.mode == 'hold' and entry.view then
    local top = Follow._clip(entry.view.topline or 1, 1, total)
    local lnum = Follow._clip(entry.view.lnum or top, 1, total)
    window:set_view({
      topline = top,
      lnum = lnum,
      col = entry.view.col or 0,
      curswant = entry.view.curswant or 0,
    })
    entry.view = window:get_view()
    return self
  end

  entry.mode = 'follow'
  window:set_cursor({ total, 0 })
  entry.view = window:get_view()
  return self
end

function Follow:sync_all(windows)
  for _, window in ipairs(windows or {}) do
    self:sync(window)
  end
  return self
end

function Follow:clear()
  self.windows = {}
  return self
end

return Follow
