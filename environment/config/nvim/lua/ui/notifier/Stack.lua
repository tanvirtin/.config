local pact = require('ui.pact')
local text = require('core.text')
local clock = require('ui.clock')
local event = require('core.event')
local Timer = require('core.Timer')
local Object = require('core.Object')
local str = require('core.utils.str')
local glyph = require('ui.design.glyph')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')

local Stack = Object:extend()

Stack.BLEND_SHOWN = 0
Stack.BLEND_HIDDEN = 100
Stack.ZINDEX = 250
Stack.INDENT = 4
Stack.RAIL = glyph.LINE.rail

local serial = 0

function Stack._clip_line(value, width)
  if width <= 0 then return '' end
  if text.width(value) <= width then return value end

  local pieces, used = {}, 0

  for _, char in ipairs(text.chars(value)) do
    local size = text.width(char)

    if used + size > width then break end

    pieces[#pieces + 1] = char
    used = used + size
  end

  return table.concat(pieces)
end

function Stack._split_wide(word, width)
  local pieces, piece, used = {}, '', 0

  for _, char in ipairs(text.chars(word)) do
    local size = text.width(char)

    if used + size > width and piece ~= '' then
      pieces[#pieces + 1] = piece
      piece, used = '', 0
    end

    piece = piece .. char
    used = used + size
  end

  if piece ~= '' then pieces[#pieces + 1] = piece end

  return pieces
end

function Stack._wrap_line(value, width)
  if width <= 0 then return {} end

  local words, lines, current = {}, {}, nil

  for word in value:gmatch('%S+') do
    words[#words + 1] = word
  end

  for _, word in ipairs(words) do
    local pieces = text.width(word) > width and Stack._split_wide(word, width) or { word }

    if #pieces > 1 or (current and text.width(current) + 1 + text.width(word) > width) then
      if current then lines[#lines + 1] = current end

      for index = 1, #pieces - 1 do
        lines[#lines + 1] = pieces[index]
      end

      current = pieces[#pieces]
    elseif current then
      current = current .. ' ' .. word
    else
      current = word
    end
  end

  if current then lines[#lines + 1] = current end

  return lines
end

function Stack:constructor(config)
  serial = serial + 1

  return {
    config = config,
    entries = {},
    key = 'ui.notifier.Stack#' .. serial,
    group = 'ui.notifier.Stack.' .. serial,
    subscribed = false,
    watched = false,
    augroup = nil,
  }
end

function Stack:_find(id)
  for _, entry in ipairs(self.entries) do
    if entry.item.id == id then return entry end
  end
end

function Stack:_build_toast(item)
  local style = item:style()
  local icon = item.icon or style.icon or ''
  local width = self.config.width - 6
  local body = {}

  for _, paragraph in ipairs(str.split(item.message or '', '\n', { plain = true })) do
    for _, line in ipairs(Stack._wrap_line(paragraph, width)) do
      body[#body + 1] = line
    end
  end

  if #body > 8 then
    body = { unpack(body, 1, 8) }
    body[8] = Stack._clip_line(body[8], width - 1) .. '…'
  end

  local head, rest

  if item.title then
    head, rest = item.title, body
  else
    head, rest = body[1] or '', {}

    for index = 2, #body do
      rest[#rest + 1] = body[index]
    end
  end

  local rows = {}

  for index, line in ipairs(rest) do
    rows[#rows + 1] = { id = tostring(index), line = line }
  end

  local count = item.count or 0
  local projected, err = pact.render('notifier_toast', 'NotifierToast', {
    initial_ports = {
      toast = {
        model = {
          id = 'notifier-toast-' .. tostring(item.id or 'toast'),
          icon = icon,
          head = head,
          has_count = count > 1,
          count = count,
          hl = style.hl,
          indent = string.rep(' ', Stack.INDENT),
          body = rows,
        },
      },
    },
  })

  if err then error(err) end

  return {
    lines = projected.plan.lines,
    extmarks = pact.build_extmarks(projected.plan),
    style = style,
  }
end

function Stack:_paint(entry)
  local buffer = entry.buffer
  local style = entry.style

  buffer:clear_extmark_texts()
  buffer:clear_extmark_highlights()

  for row = 0, entry.height - 1 do
    buffer:place_extmark_text({ row = row, col = 0, text = Stack.RAIL, hl = style.hl })
  end

  for _, mark in ipairs(entry.extmarks or {}) do
    buffer:place_extmark_highlight(mark)
  end
end

function Stack:_open(entry)
  local buffer = Buffer():create(false, true)

  buffer:set_option('bufhidden', 'wipe')
  buffer:set_lines(entry.lines)

  local ok, window = pcall(function()
    return Window.get_current():open(buffer, {
      relative = 'editor',
      anchor = 'SE',
      row = Window.screen_height(),
      col = Window.screen_width() - 1,
      width = self.config.width,
      height = entry.height,
      style = 'minimal',
      focusable = false,
      zindex = Stack.ZINDEX,
    })
  end)

  if not ok then
    pcall(function()
      buffer:delete({ force = true })
    end)
    error(window, 0)
  end

  window:set_option('winhl', 'Normal:UiSurfaceRaised')
  window:set_option('wrap', false)
  window:set_option('winblend', entry.blend)

  entry.buffer, entry.window = buffer, window

  self:_paint(entry)
end

function Stack:_render(entry)
  local rendered = self:_build_toast(entry.item)
  entry.lines, entry.extmarks, entry.style = rendered.lines, rendered.extmarks, rendered.style
  entry.height = #entry.lines

  if not entry.window or not entry.window:is_valid() then
    self:_open(entry)

    return
  end

  entry.buffer:set_lines(entry.lines)
  entry.window:set_height(entry.height)
  self:_paint(entry)
end

function Stack:_close(entry)
  if entry.window and entry.window:is_valid() then entry.window:close() end

  if entry.buffer and entry.buffer:is_valid() then pcall(entry.buffer.delete, entry.buffer, { force = true }) end
end

function Stack:_remove(entry)
  for index, existing in ipairs(self.entries) do
    if existing == entry then
      table.remove(self.entries, index)
      break
    end
  end

  self:_close(entry)
end

function Stack:layout()
  local row = Window.screen_height() - Window.command_rows() - Window.split_rows()
  local col = Window.screen_width() - 1

  for index = #self.entries, 1, -1 do
    local entry = self.entries[index]

    if entry.window and entry.window:is_valid() then
      entry.window:set_config({ relative = 'editor', anchor = 'SE', row = row, col = col })

      row = row - entry.height - 1
    end
  end
end

function Stack:_watch()
  if self.watched then return end

  self.watched = true
  self.augroup = event.augroup(self.group).on('VimResized', function()
    if #self.entries > 0 then self:layout() end
  end)
end

function Stack:_unwatch()
  if not self.watched then return end

  self.watched = false
  self.augroup.dispose()
  self.augroup = nil
end

function Stack:_unsubscribe()
  if clock.has(self.key) then clock.remove(self.key) end

  self.subscribed = false
end

function Stack:_shutdown()
  for index = #self.entries, 1, -1 do
    self:_close(self.entries[index])
    self.entries[index] = nil
  end

  self:_unsubscribe()
  self:_unwatch()
end

function Stack:_leave(entry, now)
  if entry.reduced or self.config.out_ms <= 0 then
    self:_remove(entry)

    return
  end

  entry.leaving, entry.leave_at = true, now
end

function Stack:_evict(now)
  local limit = self.config.max_visible
  local live, leaving = 0, {}

  for _, entry in ipairs(self.entries) do
    if not entry.leaving then live = live + 1 end
  end

  for _, entry in ipairs(self.entries) do
    if live <= limit then break end

    if not entry.leaving then
      leaving[#leaving + 1] = entry
      live = live - 1
    end
  end

  for _, entry in ipairs(leaving) do
    self:_leave(entry, now)
  end
end

function Stack:_advance(entry, now)
  if entry.reduced then return now < entry.close_at end

  if not entry.leaving and now >= entry.hold_until then
    entry.leaving, entry.leave_at = true, entry.hold_until
  end

  local blend

  if entry.leaving then
    local out = self.config.out_ms

    if out <= 0 or now >= entry.leave_at + out then return false end

    blend = Stack.BLEND_SHOWN + (Stack.BLEND_HIDDEN - Stack.BLEND_SHOWN) * ((now - entry.leave_at) / out)
  elseif now < entry.fade_in_until then
    local fade = self.config.in_ms

    if fade <= 0 then
      blend = Stack.BLEND_SHOWN
    else
      blend = Stack.BLEND_HIDDEN + (Stack.BLEND_SHOWN - Stack.BLEND_HIDDEN) * ((now - entry.start) / fade)
    end
  else
    blend = Stack.BLEND_SHOWN
  end

  blend = math.floor(blend + 0.5)

  if blend ~= entry.blend then
    entry.blend = blend

    if entry.window and entry.window:is_valid() then entry.window:set_option('winblend', blend) end
  end

  return true
end

function Stack:_tick(now)
  local index, removed = 1, false

  while index <= #self.entries do
    local entry = self.entries[index]

    if self:_advance(entry, now) then
      index = index + 1
    else
      table.remove(self.entries, index)
      self:_close(entry)
      removed = true
    end
  end

  if #self.entries == 0 then
    self.subscribed = false
    self:_unwatch()

    return false
  end

  if removed then self:layout() end

  return true
end

function Stack:_ensure()
  if not clock.has(self.key) then
    clock.add(self.key, function(now)
      return self:_tick(now)
    end, {
      rate = clock.RATE.frame,
      on_error = function()
        self:_shutdown()
      end,
    })
  end

  self.subscribed = true

  self:_watch()
end

function Stack:show(item)
  local now = Timer.now()
  local reduced = self.config.reduced() == true
  local fade = reduced and 0 or self.config.in_ms
  local entry = self:_find(item.id)

  if entry then
    entry.item = item
    entry.reduced = reduced
    entry.leaving, entry.leave_at = false, nil
    entry.start = now
    entry.fade_in_until = now
    entry.hold_until = now + item.timeout
    entry.close_at = entry.hold_until
    entry.blend = Stack.BLEND_SHOWN

    self:_render(entry)
    entry.window:set_option('winblend', Stack.BLEND_SHOWN)
  else
    entry = {
      item = item,
      reduced = reduced,
      start = now,
      fade_in_until = now + fade,
      hold_until = now + fade + item.timeout,
      leaving = false,
      blend = reduced and Stack.BLEND_SHOWN or Stack.BLEND_HIDDEN,
    }

    entry.close_at = entry.hold_until

    if fade <= 0 then
      entry.fade_in_until, entry.blend = now, Stack.BLEND_SHOWN
    end

    self:_render(entry)
    self.entries[#self.entries + 1] = entry
  end

  self:_ensure()
  self:_evict(now)

  if #self.entries == 0 then
    self:_shutdown()

    return entry
  end

  self:layout()

  return entry
end

function Stack:has(id)
  return self:_find(id) ~= nil
end

function Stack:visible()
  local items = {}

  for _, entry in ipairs(self.entries) do
    items[#items + 1] = entry.item
  end

  return items
end

function Stack:dismiss(id)
  local entry = self:_find(id)

  if not entry then return end

  if entry.reduced or self.config.out_ms <= 0 then
    self:_remove(entry)
  else
    entry.leaving, entry.leave_at = true, Timer.now()
  end

  if #self.entries == 0 then
    self:_shutdown()
  else
    self:layout()
  end
end

function Stack:dismiss_all()
  self:_shutdown()
end

return Stack
