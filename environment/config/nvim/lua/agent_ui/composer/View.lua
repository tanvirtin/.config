local lazy = require('core.lazy')

local Lens = lazy('ui.Lens')
local Timer = lazy('core.Timer')
local event = lazy('core.event')
local motion = lazy('ui.motion')
local surfaces = lazy('surfaces')
local Pane = lazy('ui.pact.Pane')
local Object = lazy('core.Object')
local str = lazy('core.utils.str')
local list = lazy('core.utils.list')
local layer = lazy('ui.design.layer')
local context = lazy('agent_ui.context')
local object = lazy('core.utils.object')
local notice = lazy('agent_ui.ui.notice')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local keymap = lazy('core.editor.keymap')
local settings = lazy('agent_ui.settings')
local chips = lazy('agent_ui.composer.chips')
local Renderer = lazy('ui.markdown.Renderer')
local theme = lazy('agent_ui.transcript.theme')
local header = lazy('agent_ui.composer.header')
local references = lazy('agent_ui.context.references')
local composer_geometry = lazy('agent_ui.composer.geometry')
local PromptHistory = lazy('agent_ui.composer.PromptHistory')
local Animator = lazy('agent_ui.transcript.effects.Animator')
local AnswerDestination = lazy('agent_ui.composer.AnswerDestination')
local PromptDestination = lazy('agent_ui.composer.PromptDestination')

local ComposerView = Object:extend()

ComposerView.NAME = 'agent://composer'

ComposerView.NAMESPACE = Buffer.namespace('agent_ui.composer')

ComposerView.FILETYPE = 'agent_ui_composer'

ComposerView.WINDOWED = 30

ComposerView.MARGIN = 20

function ComposerView._should_ease()
  return settings.composer:get('ease_ms') > 0 and settings.composer:get('height') > 1 and not theme.reduced()
end

ComposerView.WINBAR = '%!v:lua.require\'agent_ui.composer\'.winbar()'

ComposerView.OMNIFUNC = 'v:lua.require\'agent_ui.composer\'.complete'

function ComposerView.has_text(lines)
  return str.trim(table.concat(lines, '\n')) ~= ''
end

function ComposerView.warn(message)
  PromptDestination.warn(message)
end

function ComposerView.focus_window(win)
  local window = Window.find(win)

  if window then window:focus() end
end

function ComposerView.anchor_for(view)
  if not view then return nil end

  local tab = Window.current_tab()
  local candidates = { Window.get_current() }

  list.extend(candidates, view:windows())

  for _, window in ipairs(candidates) do
    if
      window:is_valid()
      and window:get_tab() == tab
      and window:get_buffer().bufnr == view.bufnr
      and window:get_height() > composer_geometry.footprint()
    then
      return window
    end
  end
end

ComposerView.IDLE = {
  interrupt = function() end,
  model = function() end,
  slash = function()
    return '/'
  end,
  reference = function()
    return '@'
  end,
  accept = function(fallback)
    return fallback
  end,
  next_item = function(fallback)
    return fallback
  end,
  closed = function() end,
  wiped = function() end,
  sent = function() end,
  entered = function() end,
}

function ComposerView:constructor(session, store, opts)
  opts = opts or {}

  local destination = opts.answering and AnswerDestination(session, opts.answering)
    or PromptDestination(session, store, opts.display)

  return {
    session = session,
    store = store,
    display = opts.display,
    destination = destination,
    delegate = opts.delegate or ComposerView.IDLE,
    element = nil,
    place = opts.place,
    anchor = nil,
    contained = nil,
    height = nil,
    origin = nil,
    source = {},
    chips = {},
    recall = nil,
    shown = nil,
  }
end

function ComposerView:is_open()
  return self.element ~= nil and self.element:is_valid()
end

function ComposerView:lines()
  if not self:is_open() then return {} end

  return self.element:get_lines()
end

function ComposerView:focus(insert)
  self.element:focus()

  if insert then self.element:start_insert() end

  return self
end

function ComposerView:hints()
  local session = self.session
  local keys = settings.keymaps:get('composer')
  local chunks = {}

  local inserting = self:is_open()
    and Window.get_current().win_id == self.element:get_window().win_id
    and Window.inserting()
  local send = inserting and ('<Esc>' .. keys.send) or keys.send

  self.destination:hints(function(key, label)
    header.add_hint(chunks, key, label)
  end, { keys = keys, send = send, inserting = inserting })

  if self.selection and self.selection:count() > 0 then header.add_hint(chunks, keys.context, 'context') end
  if self.destination:can_prompt() then
    header.add_hint(chunks, keys.slash, 'commands')
    header.add_hint(chunks, keys.history, 'history')
    if session:mode() then header.add_hint(chunks, keys.cycle_mode, 'mode') end
    if not inserting and session:choice('model') then header.add_hint(chunks, keys.model, 'model') end
    if not inserting then header.add_hint(chunks, keys.retarget, 'session') end
  end
  if not inserting then header.add_hint(chunks, keys.close, 'close') end

  return chunks
end

function ComposerView:get_stats()
  if not self:is_open() then return '' end
  local tick = self.element:get_buffer():get_changedtick()
  if self.stats_tick == tick then return self.stats end

  local lines = self:lines()
  local draft = table.concat(lines, '\n')
  local stats = ''
  if draft:find('%S') then
    local chars = select(2, draft:gsub('[^\128-\191]', ''))
    stats = string.format('%dc %dl  ', chars, #lines)
  end

  self.stats_tick, self.stats = tick, stats
  return stats
end

function ComposerView:winbar()
  local anchored = self.anchor ~= nil and self.anchor:is_valid()
  local chunks = header.build(self.session, self.chips, self.destination:label(), anchored)

  local drawn = Window.drawn()
  local width = Window.screen_width()

  if drawn and drawn > 0 then
    local window = Window(drawn)

    if window:is_valid() then width = window:get_width() end
  end

  return header.render_bar(chunks, self:hints(), self:get_stats(), width)
end

function ComposerView:_header()
  if not (self.place and self:is_open()) then return self end

  local chunks = header.build(self.session, self.chips, self.destination:label())
  chunks[#chunks + 1] = { ' ' }
  self.place:header(Lens.band(list.extend(chunks, self:hints())))

  return self
end

function ComposerView:refresh_context()
  self.chips = self.selection and chips.render(self.selection) or {}
  if self:is_open() then
    self:_header()
    Window.redraw_bars()
  end
end

function ComposerView:set_source(source, selection)
  self.source = source
  if self.destination:can_prompt() then self.selection = selection or context.select(source) end
  self:refresh_context()
end

function ComposerView:edit_context()
  local selection = self.selection
  if not selection or selection:count() == 0 then return end

  Window.stop_insert()
  chips.open(selection, function(index)
    if not self:is_open() or self.selection ~= selection then return end
    local changed, why = selection:toggle(index)
    if changed then
      self:refresh_context()
    else
      notice.info(why)
    end
    self:focus(true)
  end)
end

function ComposerView:hints_text()
  return table.concat(object.map(function(chunk)
    return chunk[1]
  end, self:hints()))
end

function ComposerView:_get_refresh_key()
  local session = self.session
  local mode = session:mode()
  local model = session:choice('model')
  local queued = session.prompts and session.prompts:size() or 0
  local waiting = session.waiting and #session:waiting() or 0

  return table.concat({
    self:hints_text(),
    tostring(session.state),
    tostring(mode and (mode.name or mode.id)),
    tostring(model and (model.name or model.value)),
    tostring(queued),
    tostring(waiting),
  }, '\0')
end

function ComposerView:refresh()
  local signature = self:_get_refresh_key()

  if signature ~= self.signature then
    self.signature = signature
    self:_header()
    Window.redraw_bars()
  end

  return self
end

function ComposerView:placeholder()
  return self.destination:placeholder()
end

function ComposerView:_decorate()
  if not self:is_open() then return self end

  local buffer = self.element:get_buffer()

  buffer:clear_namespace(ComposerView.NAMESPACE)

  self.signature = self:_get_refresh_key()
  self.renderer = self.renderer or Renderer(buffer.bufnr)

  local drawn = self:lines()
  local first, last = 0, #drawn

  if #drawn > ComposerView.WINDOWED then
    local visible = self.element:get_window():get_visible_range()
    local top, bottom = visible.top, visible.bottom

    first, last = math.max(top - ComposerView.MARGIN, 0), math.min(bottom + ComposerView.MARGIN, #drawn)
  end

  self.renderer:render(first, last)

  for row = first + 1, last do
    for _, found in ipairs(references.scan(drawn[row])) do
      if references.is_file(found.token, self.session.dir) then
        buffer:set_extmark(ComposerView.NAMESPACE, row - 1, found.start - 1, {
          end_col = found.finish,
          hl_group = 'UiChip',
          priority = layer.of('syntax'),
        })
      end
    end
  end

  if not ComposerView.has_text(drawn) then
    buffer:set_extmark(ComposerView.NAMESPACE, 0, 0, {
      virt_text = { { self:placeholder(), 'UiMuted' } },
      virt_text_pos = 'eol',
    })
  end

  return self
end

function ComposerView:_ease_open()
  if self.place or not ComposerView._should_ease() then return self end

  local ms = settings.composer:get('ease_ms')
  local target = settings.composer:get('height')

  local element = self.element
  local tween = motion.Tween({ from = 1, to = target, ms = ms, started = Timer.now() })
  local last_height = 1

  element:set_height(1)

  self.animator = self.animator or Animator()
  self.animator:add('open', function(now)
    if not self:is_open() or self.closing then return false end

    local height = math.max(1, math.floor(tween:at(now) + 0.5))

    if height ~= last_height then
      last_height = height
      element:set_height(height)

      local view = self.display and self.display.view_of(self.session)
      if view then view:hold_end() end
    end

    return not tween:done(now)
  end)

  return self
end

function ComposerView:_insert(text)
  local cursor = self.element:get_cursor()
  local row, col = cursor[1], cursor[2]
  local line = self.element:get_lines()[row] or ''
  local before, after = line:sub(1, col), line:sub(col + 1)
  local lead = before ~= '' and before:sub(-1):match('%s') == nil and ' ' or ''
  local trail = (after == '' or after:sub(1, 1) ~= ' ') and ' ' or ''
  local skip = after:match('^%s+') or ''
  local written = lead .. text .. trail

  self.element:set_text(row - 1, col, written)
  self.element:set_cursor({ row, col + #lead + #text + #trail + #skip })
end

function ComposerView:attach(buf, range)
  if not self.destination:can_prompt() then return false, 'finish answering the question first' end
  if buf == self.element:get_buffer().bufnr or not Buffer.exists(buf) then return false end

  local buffer = Buffer(buf)
  local name = buffer:get_name()

  if name == '' or name:match('^%w+://') then return false, 'select lines in a file to reference them' end

  self:_insert(references.format(name, range))
  self:_header()
  Window.redraw_bars()

  return true
end

function ComposerView:save_draft(defer)
  if not self:is_open() then return self end

  self.element:set_buf_option('modified', false)

  if not self.destination:keeps_draft() then return self end

  local lines = self:lines()

  self.store:set_draft(self.session, ComposerView.has_text(lines) and lines or nil, defer)

  return self
end

function ComposerView:_release()
  if self.contained then self.contained.dispose() end
  if self.group then self.group.dispose() end

  self.contained, self.group = nil, nil

  return self
end

function ComposerView:close(discard, opts)
  self.closing = true
  self:_release()

  if self.animator then self.animator:close() end

  self.destination:closing()
  discard = discard and self.destination:keeps_draft()

  if self:is_open() then
    local lines = self.element:get_lines()
    local view = self.display and self.display.view_of(self.session)

    if not discard and self.destination:keeps_draft() then
      self.store:set_draft(self.session, ComposerView.has_text(lines) and lines or nil)
    end

    if view then view:watch() end

    self.element:unmount()

    if view then view:hold_end() end
  elseif self.element and self.element:is_mounted() then
    self.element:unmount()
  end

  if discard then self.store:clear(self.session) end

  self.delegate.closed(self)

  if not (opts and opts.keep_focus) then ComposerView.focus_window(self.origin) end

  return self
end

function ComposerView:_schedule_leave(stop_animator)
  if stop_animator and self.animator then self.animator:close() end

  Timer.schedule(function()
    if self:is_open() and not self.closing then self:close(false, { keep_focus = true }) end
  end)
end

function ComposerView:_hold_inline()
  self.contained = self.place:follow(self.session.key, self.element, function()
    self:_schedule_leave(false)
  end)

  return self
end

function ComposerView:_contain(transcript_buf)
  local anchor = self.anchor

  if not anchor then return self end

  self.contained = event.augroup('agent_ui.composer.anchor.' .. self.session.key)
  self.contained.on('WinClosed', function(args)
    if tonumber(args.match) == anchor.win_id then self:_schedule_leave(true) end
  end)
  self.contained.on('BufWinEnter', function()
    if anchor:is_valid() and anchor:get_buffer().bufnr ~= transcript_buf then self:_schedule_leave(true) end
  end)
  self.contained.on('WinResized', function()
    Timer.schedule(function()
      if not (self:is_open() and anchor:is_valid()) or self.closing then return end

      local window = self.element:get_window()

      if window:is_below(anchor) then
        self.height = window:get_height()
      else
        window:place_below(anchor, self.height or settings.composer:get('height'))
      end
    end)
  end)

  return self
end

function ComposerView:_outgoing()
  return {
    session = self.session,
    lines = self:lines(),
    source = self.source,
    snapshot = self.selection and self.selection:snapshot(),
    origin = self.origin,
    from = self.moved_from,
  }
end

function ComposerView:_deliver(message, opts)
  return self.destination:submit(str.trim(table.concat(message.lines, '\n')), message, opts)
end

function ComposerView:_sent(message, request)
  if self.display and not request then self.display.reveal(message.session, message.origin, message.source) end

  self:close(true)

  if request and ComposerView.has_text(message.lines) then self.delegate.sent(self, request) end
end

function ComposerView:send(opts)
  if self.write_pending then return self end
  local message = self:_outgoing()
  local request = self.place and self.place:request()
  local sent, why = self:_deliver(message, opts)

  if not sent then
    self:save_draft()
    return ComposerView.warn(why)
  end

  self:_sent(message, request)

  return self
end

function ComposerView:_send_after_write()
  if self.write_pending then return self end
  local message = self:_outgoing()
  local request = self.place and self.place:request()
  local tick = self.element:get_buffer():get_changedtick()
  self.write_pending = true

  Timer.schedule(function()
    self.write_pending = false
    local sent, why = self:_deliver(message)
    if not sent then
      if self:is_open() then
        self:save_draft()
      else
        self.destination:closing()
      end
      return ComposerView.warn(why)
    end

    if not self:is_open() then
      self.destination:closing()
      if self.destination:keeps_draft() then self.store:clear_if_sent(message.session, message.lines) end
      if not request and self.display then self.display.reveal(message.session, message.origin, message.source) end
      if request and ComposerView.has_text(message.lines) then self.delegate.sent(self, request) end
      return
    end

    if self.element:get_buffer():get_changedtick() ~= tick then return self:save_draft() end
    self:_sent(message, request)
  end)

  return self
end

function ComposerView:restore(texts)
  local lines = str.split(table.concat(texts, '\n\n'), '\n', { plain = true })
  local editing = self:is_open() and self.destination:keeps_draft()
  local existing = editing and self:lines() or self.store:draft(self.session)

  if existing and ComposerView.has_text(existing) then
    lines[#lines + 1] = ''
    list.extend(lines, existing)
  end

  self.store:set_draft(self.session, lines)

  if editing then
    self.element:set_lines(lines)
    self.element:set_buf_option('modified', false)
  end

  return self
end

function ComposerView:_history()
  if not self.recall then self.recall = PromptHistory(PromptHistory.collect(self.session, self.store.sent)) end

  return self.recall
end

function ComposerView:_replace(text)
  local lines = str.split(text, '\n', { plain = true })

  self.shown = text
  self.element:set_lines(lines)
  self.element:set_cursor({ #lines, #lines[#lines] })
end

function ComposerView:recall_step(direction)
  if not self.destination:can_prompt() then return false end

  local history = self:_history()
  local current = table.concat(self:lines(), '\n')

  if history:browsing() and current ~= self.shown then history:reset() end

  local text = direction < 0 and history:older(current) or history:newer()

  if not text then return false end

  self:_replace(text)

  return true
end

function ComposerView:pick_history()
  if not self.destination:can_prompt() then return end
  local entries = self:_history().entries

  if #entries == 0 then return notice.info('no earlier prompts to recall') end

  local items = {}

  for i = #entries, 1, -1 do
    local lines = str.split(entries[i], '\n', { plain = true })

    items[#items + 1] = {
      label = lines[1],
      description = #lines > 1 and string.format('+%d lines', #lines - 1) or nil,
      text = entries[i],
    }
  end

  surfaces.pick({
    title = 'Earlier prompts',
    items = items,
    width = '60vw',
    max_height = 15,
    on_select = function(item)
      Timer.schedule(function()
        if not self:is_open() then return end

        self:_replace(item.text)
        self:focus(true)
      end)
    end,
  })
end

function ComposerView:_edge(direction, passthrough)
  return function()
    local row = self.element:get_cursor()[1]
    local edge = direction < 0 and 1 or self.element:get_line_count()

    if row == edge and self:recall_step(direction) then return end

    keymap.feed(passthrough)
  end
end

function ComposerView:_bind_history(keys)
  local element = self.element

  for _, mode in ipairs({ 'n', 'i' }) do
    element:set_keymap(mode, '<Up>', self:_edge(-1, '<Up>'), 'Earlier prompt on the first line')
    element:set_keymap(mode, '<Down>', self:_edge(1, '<Down>'), 'Later prompt on the last line')
    element:set_keymap(mode, keys.history, function()
      self:pick_history()
    end, 'Pick an earlier prompt')
  end

  element:set_keymap('n', keys.older, function()
    self:recall_step(-1)
  end, 'Earlier prompt')
  element:set_keymap('n', keys.newer, function()
    self:recall_step(1)
  end, 'Later prompt')

  return self
end

function ComposerView:_bind(keys)
  local element, session = self.element, self.session

  element:set_keymap('n', keys.send, function()
    self:send()
  end, 'Submit text')
  element:set_keymap('n', keys.close, function()
    self:close()
  end, 'Close composer')
  element:set_keymap('i', keys.interrupt, function()
    Window.stop_insert()
  end, 'Leave insert mode')

  element:set_buf_var('completion', false)
  if not self.destination:can_prompt() then return self end

  for _, mode in ipairs({ 'n', 'i' }) do
    element:set_keymap(mode, keys.context, function()
      self:edit_context()
    end, 'Include or remove prompt context')
    element:set_keymap(mode, keys.steer, function()
      Window.stop_insert()
      self:send({ steer = true })
    end, 'Steer the running turn')
    element:set_keymap(mode, keys.cycle_mode, function()
      session:cycle_mode()
    end, 'Next session mode')
    element:set_keymap(mode, keys.retarget, function()
      Window.stop_insert()
      self.delegate.retarget(self)
    end, 'Send to another session, taking the draft along')
  end

  element:set_keymap('n', keys.interrupt, function()
    self.delegate.interrupt(session)
  end, 'Interrupt the running turn')

  element:set_keymap('n', keys.model, function()
    self.delegate.model(session, self.display)
  end, 'Session model')

  element:set_buf_option('omnifunc', ComposerView.OMNIFUNC)
  element:set_buf_option('completeopt', 'menuone,noinsert')
  element:set_keymap({ mode = 'i', key = keys.slash, desc = 'Slash commands', expr = true }, function()
    return self.delegate.slash()
  end)
  element:set_keymap({ mode = 'i', key = keys.reference, desc = 'Reference a file', expr = true }, function()
    return self.delegate.reference()
  end)
  element:set_keymap({ mode = 'i', key = '<CR>', desc = 'Take the completion', expr = true }, function()
    return self.delegate.accept('<CR>')
  end)
  element:set_keymap({ mode = 'i', key = '<Tab>', desc = 'Next completion', expr = true }, function()
    return self.delegate.next_item('<Tab>')
  end)

  return self:_bind_history(keys)
end

function ComposerView:_listen()
  local element = self.element

  element:attach_to_changes({
    on_lines = function()
      if self.refresh_pending then return end
      self.refresh_pending = true
      Timer.schedule(function()
        self.refresh_pending = false
        self:save_draft(true)
        self:_decorate()
      end)
    end,
  })

  element:on_event('QuitPre', function()
    self:save_draft()
  end)

  element:on_event('BufEnter', function()
    self.delegate.entered(self)
  end)

  self.group = event.augroup('agent_ui.composer.view.' .. self.session.key)
  self.group.on('VimLeavePre', function()
    self:save_draft()
  end)
  self.group.on('ModeChanged', function()
    if self:is_open() then self:refresh() end
  end)
  self.group.on('WinScrolled', function()
    if self:is_open() and self.element:get_window():has_scrolled() and #self:lines() > ComposerView.WINDOWED then
      self:_decorate()
    end
  end)
  self.group.on('WinResized', function()
    Timer.defer(0, function()
      if self:is_open() then self:_decorate() end
    end)
  end)

  element:on_event('BufWriteCmd', function()
    element:set_buf_option('modified', false)

    if self:is_open() then self:_send_after_write() end
  end)

  element:on_event('BufUnload', function()
    if not self.closing then self:save_draft() end
  end)

  element:on_event('BufWipeout', function()
    self:_release()

    if not self.closing then
      if self.animator then self.animator:close() end
      if not self.write_pending then self.destination:closing() end
    end

    if not self.closing and self.element and self.element:is_mounted() then
      local element = self.element

      Timer.defer(0, function()
        if element:is_mounted() then element:forget() end
      end)
    end

    self.delegate.wiped(self)
  end)

  return self
end

function ComposerView:mount(insert, source, selection)
  local session = self.session
  local place = self.place
  local view = not place and self.display and self.display.view_of(session) or nil
  local anchor = ComposerView.anchor_for(view)
  local win_options = {
    winbar = ComposerView.WINBAR,
    winfixheight = true,
    winpinned = true,
    fillchars = 'eob: ',
    wrap = true,
    smoothscroll = true,
    linebreak = true,
    conceallevel = 2,
    concealcursor = '',
    number = false,
    relativenumber = false,
    signcolumn = 'no',
    winhl = 'Normal:UiComposer,EndOfBuffer:UiComposer',
  }
  local win_plot = {
    split = 'below',
    win = anchor and anchor.win_id or -1,
    height = ComposerView._should_ease() and 1 or settings.composer:get('height'),
    focus = true,
  }

  if place then
    win_options.winbar, win_options.winfixheight, win_options.winpinned = nil, nil, nil
    place:reserve(composer_geometry.inline_height())

    win_plot = place:plot(composer_geometry.inline_height())
  end

  local element = Pane({
    buf_options = {
      buftype = 'acwrite',
      bufhidden = 'wipe',
      swapfile = false,
      buflisted = false,
      filetype = ComposerView.FILETYPE,
    },
    window_mode = place and 'floating' or nil,
    win_options = win_options,
    win_plot = win_plot,
    surface = not place and { elevation = 'raised', fill = 'UiComposer', focus = 'UiAccent' } or nil,
  })

  self.anchor = anchor
  self.origin = place and place.window.win_id or Window.get_current().win_id
  self:set_source(source or (view and view.source) or {}, selection)
  self.element = element

  if view then view:watch() end

  element:mount()

  if view then view:hold_end() end

  self:_ease_open()

  element:set_name(ComposerView.NAME .. '/' .. session.key)
  local draft = (self.destination:keeps_draft() and self.store:draft(session)) or { '' }

  element:set_lines(draft)
  element:set_buf_option('modified', false)
  element:focus()
  element:set_cursor({ element:get_line_count(), #(element:get_lines()[element:get_line_count()] or '') })

  self:_bind(settings.keymaps:get('composer'))
  self:_listen()
  self:_decorate()

  if place then
    self:_header()
    self:_hold_inline()
  else
    self:_contain(view and view.bufnr)
  end

  if insert then element:start_insert() end

  return self
end

return ComposerView
