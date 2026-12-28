local lazy = require('core.lazy')

local clock = lazy('ui.clock')
local Timer = lazy('core.Timer')
local surfaces = lazy('surfaces')
local schema = lazy('core.schema')
local client = lazy('agent_ui.client')
local Surface = lazy('surfaces.Surface')
local Window = lazy('core.editor.Window')
local display = lazy('agent_ui.ui.display')
local format = require('agent_ui.picker.format')
local session_types = lazy('agent_ui.types.session')
local SessionPickerBody = require('agent_ui.picker.Body')
local stored_cache = require('agent_ui.picker.stored_cache')

local MODES = format.MODES
local one_line = format.one_line

local SessionPicker = Surface:extend()

function SessionPicker._resolve_row_id(row)
  if not row then return nil end
  if row.subagent then return 'a:' .. row.session.key .. ':' .. row.subagent.id end
  if row.session then return 's:' .. row.session.key end
  if row.stored then return 'r:' .. session_types.get_identity(row.stored.agent, row.stored.id) end

  return 'x:' .. tostring(row.action) .. ':' .. tostring(row.agent)
end

function SessionPicker._find_active_agent(dir)
  local view = display.last()

  if view and view.session and view.session.state ~= 'closed' and view.session.dir == dir and view.session.agent then
    return view.session.agent.name
  end

  local latest, at

  for _, session in ipairs(client.sessions(dir)) do
    local seen = session.times[#session.times] or 0

    if not at or seen > at then
      latest, at = session, seen
    end
  end

  return latest and latest.agent and latest.agent.name or nil
end

SessionPicker.REFRESH_MS = 60000

for _, part in ipairs({
  require('agent_ui.picker.rows'),
  require('agent_ui.picker.detail'),
  require('agent_ui.picker.list'),
  require('agent_ui.picker.loading'),
  require('agent_ui.picker.preview'),
  require('agent_ui.picker.actions'),
  require('agent_ui.picker.compose'),
  require('agent_ui.picker.chrome'),
  require('agent_ui.picker.keys'),
}) do
  for name, method in pairs(part) do
    SessionPicker[name] = method
  end
end

function SessionPicker:constructor(opts)
  local instance = Surface.constructor(self, {
    kind = 'session-picker',
    title = opts.title or 'Agent sessions',
    owner = opts.owner,
  })

  instance._mode = opts.mode or 'sessions'
  instance._query = ''
  instance._selected = 1
  instance._rows = {}
  instance._filtered = {}
  instance._live = {}
  instance._stored = {}
  instance._body = nil
  instance._pending_delete = nil
  instance._select_pending = true
  instance._dir = opts.dir or client.dir()
  instance._corpus = {}
  instance._folded = {}
  instance._subagent_order = {}
  instance._subagent_next = 0
  instance._compose = nil
  instance._messages = {}
  instance._rows_at = {}
  instance._drawn = nil
  instance._detail_drawn = nil
  instance._loading = nil
  instance._listing = nil

  return instance
end

function SessionPicker:width()
  return Window.screen_width()
end

function SessionPicker:height()
  return math.max(10, Window.screen_height() - 1)
end

function SessionPicker:_focus_input()
  local body = self._body

  if not body or not body.elements.input then return end

  local input = body.elements.input

  if input:is_valid() then
    input:focus()
    input:start_insert()
  end
end

function SessionPicker:_select_default()
  local rows = self._filtered

  if self._mode == 'agents' then
    for i, row in ipairs(rows) do
      if row.action == 'agent' then
        self._selected = i
        return
      end
    end
  else
    local current = display.view()

    for i, row in ipairs(rows) do
      if row.session and current and row.session == current.session then
        self._selected = i
        return
      end
    end

    local wanted = SessionPicker._find_active_agent(self._dir)

    if wanted then
      for i, row in ipairs(rows) do
        if row.session and row.session.agent and row.session.agent.name == wanted then
          self._selected = i
          return
        end
      end
    end

    for i, row in ipairs(rows) do
      if row.session then
        self._selected = i
        return
      end
    end
  end

  self._selected = 1
end

function SessionPicker:refresh()
  local body = self._body

  if not self:is_open() or not body or not body:is_mounted() then return self end

  self._dirty = false
  local keep = self._keep
    or (not self._select_pending and SessionPicker._resolve_row_id(self._filtered[self._selected]))
    or nil

  self._keep = nil
  self._live = self:_live_sessions()
  self._rows = self._mode == 'agents' and self:_agent_rows() or self:_session_rows()
  self._filtered = self:_filter_rows()

  if keep and self._query == '' then
    for i, row in ipairs(self._filtered) do
      if SessionPicker._resolve_row_id(row) == keep then
        self._selected = i
        break
      end
    end
  end

  if self._selected > #self._filtered then self._selected = math.max(1, #self._filtered) end
  if self._selected < 1 then self._selected = 1 end

  if self._select_pending then
    self._select_pending = false
    self:_select_default()
  end

  if self._loading then
    self:_draw_loading_title()
  else
    self:_draw_tabs()
  end

  self:_draw_list()
  self:_draw_detail()

  self:_draw_footer()
  self:_draw_count()

  return self
end

function SessionPicker:close()
  if self._unsubscribe then self._unsubscribe() end
  self._unsubscribe = nil
  if self._beat then clock.remove(self._beat) end
  clock.remove('agent_ui.picker.ease:' .. tostring(self))
  self:_stop_shimmer()
  self:_unwatch_preview()
  if self._pacer then self._pacer:close() end
  self._pacer = nil
  self._listing = nil
  if self.state == 'closed' then return self end

  Surface.close(self)

  return self
end

function SessionPicker:_tick(now)
  if not self:is_open() then
    self:close()

    return false
  end

  self:_check_listing(now)

  if self._dirty or now >= self._next_refresh then
    self._next_refresh = now + SessionPicker.REFRESH_MS
    self:refresh()
  else
    self:_draw_indicators()
    local row = self._filtered[self._selected]
    if row and row.session then self:_draw_detail() end
  end

  return true
end

function SessionPicker:open()
  self._origin = Window.get_current()
  self._stored = stored_cache.get(self._dir, client.agents()) or {}
  self._body = SessionPickerBody({ picker = self })
  self._view = self._body:open(function()
    self:close()
  end)
  self._body:activate()
  self:set_state('ready')

  self._unsubscribe = client.on({ 'start', 'event', 'close' }, function()
    self._dirty = true
  end)
  self._beat = 'agent_ui.picker.SessionPicker:' .. tostring(self)
  self._next_refresh = Timer.now() + SessionPicker.REFRESH_MS
  clock.add(self._beat, function(now)
    return self:_tick(now)
  end, { rate = clock.RATE.step })

  self:_begin_listing()
  Timer.schedule(function()
    if self:is_open() then self:_load_stored() end
  end)

  return self
end

function SessionPicker:_fold_target(row)
  if row.subagent then return { key = row.session.key, folded = true } end
  if row.children and row.children > 0 then return { key = row.session.key, folded = false } end
  if row.nested and row.session.parent then return { key = row.session.parent, folded = true } end
end

function SessionPicker:fold(open)
  if self._compose then return self end
  self._pending_delete = nil
  if self._mode ~= 'sessions' or self._query ~= '' or self._loading then return self end

  local row = self._filtered[self._selected]

  if not row or not row.session then return self end

  local binding = self:_fold_target(row)
  local key, from_inside = binding and binding.key, binding and binding.folded

  if not key then return self end
  if from_inside and open == true then return self end

  local folded

  if from_inside then
    folded = true
  elseif open == nil then
    folded = not self._folded[key]
  else
    folded = not open
  end

  self._folded[key] = folded or nil
  self._keep = 's:' .. key
  self:refresh()

  return self
end

function SessionPicker:set_mode(name)
  if self._compose then return self end
  self._pending_delete = nil
  if name ~= 'sessions' and name ~= 'agents' then return self end

  if self._listing then self:_cancel_listing() end

  self._mode = name
  self._query = ''
  self._selected = 1
  self._select_pending = true

  self:draw_input()
  self:refresh()
  self:_focus_input()

  return self
end

function SessionPicker:set_query(query)
  self._pending_delete = nil
  self._query = one_line(query)
  self._selected = 1
  self:refresh()

  return self
end

function SessionPicker:query(query)
  self._pending_delete = nil
  self._query = one_line(query)
  self._selected = 1
  self:draw_input()
  self:refresh()

  return self
end

function SessionPicker:move(direction)
  if self._compose then return self end
  self._pending_delete = nil
  if self._loading then return self end

  if self._listing then self:_end_listing() end

  local count = #self._filtered

  if count == 0 then return self end

  local index = self._selected + (direction == 'up' and -1 or 1)

  if index > count then
    index = 1
  elseif index < 1 then
    index = count
  end

  self._selected = index
  self:_draw_list()
  self:_draw_detail()

  return self
end

function SessionPicker:choose(row)
  if self._listing then self:_end_listing() end
  if not row then return self end

  if row.action == 'new' then return self:set_mode('agents') end
  if row.action == 'back' then return self:set_mode('sessions') end
  if row.action == 'agent' then return self:_start(row.agent) end
  if row.session then return self:_open(row.session) end
  if row.stored then return self:_resume(row.stored) end

  return self
end

function SessionPicker:select()
  if self._loading then return self end
  if self._compose then return self:send() end

  if self._listing then self:_end_listing() end

  return self:choose(self._filtered[self._selected])
end

function SessionPicker:close_layer()
  if self._compose then return self:_end_compose() end
  if self._pending_delete then
    self._pending_delete = nil
    self:refresh()
    return self
  end

  local origin = self._origin
  self:close()
  if origin:is_valid() and origin:get_tab() == Window.current_tab() then origin:focus() end

  return self
end

function SessionPicker:snapshot()
  local row = self._filtered[self._selected]
  local selected = row and ((row.icon or '') .. ' ' .. (row.label or '')) or 'none'

  return string.format(
    '%s: session picker [%s], %s mode, %d live, %d rows, query "%s", selected: %s',
    self.id,
    self.state,
    self._mode,
    #self._live,
    #self._filtered,
    self._query,
    selected
  )
end

SessionPicker.COMMANDS = {
  mode = {
    summary = 'Show sessions or the agents a new session can start on.',
    params = { { name = 'name', type = schema.literal(MODES) } },
    run = function(self, args)
      self:set_mode(args.name)
    end,
  },
  query = {
    summary = 'Filter the rows by text.',
    params = { { name = 'text', type = schema.str() } },
    run = function(self, args)
      self:query(args.text)
    end,
  },
  select = {
    summary = 'Choose the selected row: open a session in this window, or start one.',
    params = {},
    run = function(self)
      self:select()
    end,
  },
  mail = {
    summary = 'Open the mail of the selected live session: every conversation it has with other sessions, as markdown.',
    params = {},
    run = function(self)
      self:mail()
    end,
  },
  message = {
    summary = 'Message the selected live session as the user: a prompt when it is idle, a steer while it works.',
    params = { { name = 'text', type = schema.str() } },
    run = function(self, args)
      self:compose()
      self:send(args.text)
    end,
  },
}

function SessionPicker.launch(opts)
  local picker = surfaces.add(SessionPicker(opts or {}))
  local ok, err = pcall(picker.open, picker)

  if not ok then
    picker:close()
    error(err, 0)
  end

  return picker
end

return SessionPicker
