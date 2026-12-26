local Object = require('core.Object')
local Buffer = require('core.editor.Buffer')
local sticky_bottom = require('agent_ui.transcript.view.sticky_bottom')

local Following = Object:extend()

Following.ANCHOR = Buffer.namespace('agent_ui.following')

function Following:constructor(reserve)
  return { reserve = reserve, windows = {}, applying = false }
end

function Following:_clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end

  return value
end

function Following:_refresh(state, window)
  local buffer = window:get_buffer()

  if state.bufnr ~= buffer.bufnr then
    if state.anchor and state.buffer and state.buffer:is_valid() then
      state.buffer:del_extmark(Following.ANCHOR, state.anchor)
    end

    state.bufnr = buffer.bufnr
    state.buffer = buffer
    state.mode = nil
    state.anchor = nil
    state.anchor_fill = 0
    state.anchor_skip = 0
    state.applied = nil
    state.lines = nil
  end

  return state
end

function Following:of(window)
  local state = self.windows[window.win_id]

  if not state then
    state = {}
    self.windows[window.win_id] = state
  end

  return self:_refresh(state, window)
end

function Following:holds(window)
  return self:of(window).mode == 'hold'
end

function Following:settled(window)
  return self:of(window).applied ~= nil
end

function Following:resized(window)
  local state = self:of(window)

  if state.height == nil then return false end

  return state.height ~= window:get_height() or state.width ~= window:get_width()
end

function Following:_anchor(state, view)
  state.anchor = state.buffer:set_extmark(Following.ANCHOR, view.topline - 1, 0, {
    id = state.anchor,
    right_gravity = true,
  })
  state.anchor_fill = view.topfill
  state.anchor_skip = view.skipcol or 0
end

function Following:_unanchor(state)
  if state.anchor and state.buffer and state.buffer:is_valid() then
    state.buffer:del_extmark(Following.ANCHOR, state.anchor)
  end

  state.anchor, state.anchor_fill, state.anchor_skip = nil, 0, 0
end

function Following:_later(now, was)
  if now.topline ~= was.topline then return now.topline > was.topline end
  if (now.skipcol or 0) ~= (was.skipcol or 0) then return (now.skipcol or 0) > (was.skipcol or 0) end

  return (now.topfill or 0) < (was.topfill or 0)
end

function Following:_moved(now, was)
  return now.topline ~= was.topline
    or (now.skipcol or 0) ~= (was.skipcol or 0)
    or (now.topfill or 0) ~= (was.topfill or 0)
end

function Following:_reached_end(state, window)
  if sticky_bottom.at_end(window) then return true end

  local known = state.lines

  if not known then return false end

  return window:get_visible_range().bottom >= math.min(known, window:get_buffer():get_line_count())
end

function Following:observe(window)
  if not window:is_valid() then return end

  local state = self:of(window)
  local now = window:get_view()

  if not state.applied then
    state.applied = now
    state.lines = state.buffer:get_line_count()
    state.mode = sticky_bottom.at_end(window) and 'follow' or 'hold'
    self:_anchor(state, now)

    return
  end

  if not self:_moved(now, state.applied) then return end

  state.mode = self:_later(now, state.applied) and self:_reached_end(state, window) and 'follow' or 'hold'
  self:_anchor(state, now)
  state.applied = now
  state.lines = state.buffer:get_line_count()
end

function Following:follows(window)
  if not self.applying and self:settled(window) and not self:resized(window) then self:observe(window) end
  return self:of(window).mode == 'follow'
end

function Following:observe_all(windows)
  for _, window in ipairs(windows) do
    self:observe(window)
  end
end

function Following:_desired_hold(state, window, resized)
  local row = state.anchor and state.buffer:get_extmark_row(Following.ANCHOR, state.anchor)
  local last = state.buffer:get_line_count() - 1

  if not row or row > last then return nil end

  local fill, skip = state.anchor_fill, state.anchor_skip
  local view = window:get_view()
  local line = window:get_text_height(row, row)
  local lnum

  if resized then
    local visible = window:get_visible_range()
    local top, bottom = visible.top, visible.bottom
    local bound = math.min(last + 1, bottom + (row - top))

    lnum = self:_clamp(view.lnum, row + 1, bound)
  else
    lnum = self:_clamp(view.lnum, 1, last + 1)
  end

  return {
    topline = row + 1,
    topfill = self:_clamp(fill, 0, math.max(line - 1, 0)),
    skipcol = skip,
    lnum = lnum,
    col = view.col,
    curswant = view.curswant,
  }
end

function Following:_restore(state, window)
  local was = state.applied

  if not was then return end

  local view = window:get_view()
  local last = state.buffer:get_line_count()
  local top = math.min(was.topline, last)

  window:set_view({
    topline = top,
    topfill = was.topfill,
    skipcol = was.skipcol,
    lnum = self:_clamp(view.lnum, top, math.min(last, top + window:get_height() - 1)),
    col = view.col,
    curswant = view.curswant,
  })
end

function Following:_same(now, wanted)
  return now.topline == wanted.topline
    and (now.topfill or 0) == (wanted.topfill or 0)
    and (now.skipcol or 0) == (wanted.skipcol or 0)
end

function Following:_restore_top(state, window)
  local row = state.anchor and state.buffer:get_extmark_row(Following.ANCHOR, state.anchor)

  if not row then return end

  local view = window:get_view()
  local last = state.buffer:get_line_count() - 1

  if row > last then row = last end

  local wanted = {
    topline = row + 1,
    topfill = self:_clamp(state.anchor_fill, 0, math.max(window:get_text_height(row, row) - 1, 0)),
    skipcol = state.anchor_skip,
    lnum = view.lnum,
    col = view.col,
    curswant = view.curswant,
  }

  if not self:_same(view, wanted) then window:set_view(wanted) end
end

function Following:_pin(state, window)
  local cursor = window:get_cursor()
  local carried = state.lines == nil or cursor[1] >= state.lines

  self:_restore_top(state, window)
  sticky_bottom.pin(window, self.reserve(window))

  if carried then
    self:_anchor(state, window:get_view())
    return
  end

  local top = window:get_visible_range().top

  window:set_cursor({ math.max(cursor[1], top + 1), cursor[2] })
  self:_anchor(state, window:get_view())
end

function Following:_pinned(state, window)
  if state.mode ~= 'follow' or not state.applied then return false end
  if state.lines ~= state.buffer:get_line_count() then return false end

  local view = window:get_view()

  if self:_moved(view, state.applied) then return false end

  return sticky_bottom.room(window, view) >= self.reserve(window)
end

function Following:_with_applying(fn)
  self.applying = true

  local ok, err = pcall(fn)

  self.applying = false

  if not ok then error(err, 0) end
end

function Following:sync(window)
  if not window:is_valid() then return end

  local state = self:of(window)
  local resized = self:resized(window)
  local wanted

  if not resized and self:_pinned(state, window) then return end

  if state.mode == 'hold' then wanted = self:_desired_hold(state, window, resized) end

  self:_with_applying(function()
    if wanted then
      if not self:_same(window:get_view(), wanted) then window:set_view(wanted) end
    else
      state.mode = 'follow'

      if resized then self:_restore(state, window) end

      self:_pin(state, window)
    end

    state.applied = window:get_view()
    state.lines = state.buffer:get_line_count()
    state.height, state.width = window:get_height(), window:get_width()
  end)
end

function Following:sync_all(windows)
  for _, window in ipairs(windows) do
    self:sync(window)
  end
end

function Following:follow(window)
  local state = self:of(window)

  state.mode = 'follow'
  self:_unanchor(state)
  self:sync(window)
end

function Following:land(window, decorate)
  local state = self:of(window)
  local reserve = self.reserve(window)

  state.mode = 'follow'
  self:_unanchor(state)

  self:_with_applying(function()
    sticky_bottom.pin(window, reserve)

    if decorate then decorate() end

    sticky_bottom.pin(window, reserve)
    state.applied = window:get_view()
    state.lines = state.buffer:get_line_count()
    state.height, state.width = window:get_height(), window:get_width()
    self:_anchor(state, state.applied)
  end)
end

function Following:forget(win_id)
  local state = self.windows[win_id]

  if state and state.anchor and state.buffer and state.buffer:is_valid() then
    state.buffer:del_extmark(Following.ANCHOR, state.anchor)
  end

  self.windows[win_id] = nil
end

return Following
