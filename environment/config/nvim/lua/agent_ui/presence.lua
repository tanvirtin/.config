local lazy = require('core.lazy')

local Lens = lazy('ui.Lens')
local clock = lazy('ui.clock')
local compact = lazy('compact')
local Timer = lazy('core.Timer')
local guides = lazy('ui.guides')
local Object = lazy('core.Object')
local str = lazy('core.utils.str')
local console = lazy('core.console')
local list = lazy('core.utils.list')
local glyph = lazy('ui.design.glyph')
local tokens = lazy('ui.design.motion')
local object = lazy('core.utils.object')
local Window = lazy('core.editor.Window')
local events = lazy('agent_ui.types.events')
local store = lazy('agent_ui.session.store')
local theme = lazy('agent_ui.transcript.theme')

local Presence = Object:extend()

Presence.LINGER_MS = 8000

Presence.ACTIVITY_WIDTH = 46

Presence.QUEUE_ROWS = 3

local active = {}
local watching_close = false

function Presence:_build_signature(chunks)
  local parts = {}

  for _, chunk in ipairs(chunks) do
    local group = chunk[2]

    parts[#parts + 1] = chunk[1]
    parts[#parts + 1] = type(group) == 'table' and table.concat(group, '+') or (group or '')
  end

  return table.concat(parts, '\0')
end

function Presence.count(count, word)
  return count .. ' ' .. word .. (count == 1 and '' or 's')
end

function Presence.notes(count)
  return glyph.SEPARATOR .. Presence.count(count, 'note') .. ', ]g'
end

function Presence.tail(text, width)
  local last

  for line in (text or ''):gmatch('[^\n]+') do
    if line:match('%S') then last = line end
  end

  if not last then return '' end

  last = str.trim((last:gsub('%s+', ' ')))

  local chars = {}

  for char in last:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    chars[#chars + 1] = char
  end

  if #chars <= width then return last end

  return '…' .. table.concat(chars, '', #chars - width + 2)
end

function Presence.detail(event)
  local location = (event.locations or {})[1]
  local input = event.input or {}

  if location and location.path then return compact.path(location.path) end

  return input.command or input.pattern or input.query or input.url or input.file_path or input.path or ''
end

function Presence.sentence(reply)
  local text = str.trim(reply or '')

  return text:match('^(.-[%.%?!])%s') or text:match('^([^\n]+)') or ''
end

function Presence.queue_rows(texts, width)
  local rows, shown = {}, #texts > Presence.QUEUE_ROWS and Presence.QUEUE_ROWS - 1 or #texts

  for i = 1, shown do
    rows[i] = { { '   ' }, { theme.PROMPT_ICON .. ' ' .. compact.line(texts[i], width - 2), 'UiMuted' } }
  end

  if shown < #texts then rows[#rows + 1] = { { '   ' }, { string.format('+%d more', #texts - shown), 'UiMuted' } } end

  return rows
end

function Presence:constructor(session, request)
  return {
    session = session,
    request = request,
    phase = 'working',
    activity = 'starting',
    steps = {},
    step_count = 0,
    reply = '',
    stream = '',
    stream_group = 'UiMuted',
    failure = nil,
    started = Timer.now(),
    finished = nil,
    frame = 0,
    drawn = nil,
    lens = nil,
    reserved = 1,
    held = nil,
    unsubscribe = nil,
    beat = 'agent_ui.presence.' .. session.key,
  }
end

function Presence:dispose()
  if active[self.session.key] == self then active[self.session.key] = nil end

  clock.remove(self.beat)

  if self.unsubscribe then self.unsubscribe() end
  if self.held then self.held.dispose() end

  self.unsubscribe, self.held, self.lens = nil, nil, nil
end

function Presence:restart()
  self.steps, self.step_count = {}, 0
  self.activity, self.reply, self.stream, self.stream_group = 'starting', '', '', 'UiMuted'
  self.started = Timer.now()
end

function Presence:queued()
  return object.map(function(item)
    return item.text or ''
  end, self.session.queue or {})
end

function Presence:chunks(now)
  local session = self.session
  local line = { { ' ' } }
  local elapsed = theme.duration((self.finished or now) - self.started)
  local clock = self.frame * tokens.STEP_MS

  local function add(text, group)
    line[#line + 1] = { text, group }
  end

  if self.phase == 'working' then
    local request = (session:waiting() or {})[1]

    if request then
      list.extend(line, theme.working(clock, self.started, 'wait', session.key))
      add(' waiting for you: ', 'UiWarn')
      add(compact.line(request.title or request.tool or 'a tool', Presence.ACTIVITY_WIDTH), 'UiPromptBar')
      add(glyph.SEPARATOR .. '<leader>w', 'UiAccent')

      return line
    end

    local queued = #self:queued()

    if queued > 0 then
      line[#line + 1] = theme.QUEUE_ICON
      add(queued == 1 and 'queued' or (queued .. ' queued'), 'UiAccent')
      add(glyph.SEPARATOR .. 'sends when the current turn ends', 'UiMuted')

      return line
    end

    list.extend(line, theme.working(clock, self.started, 'work', session.key))
    add(' ' .. compact.line(self.activity, Presence.ACTIVITY_WIDTH), 'UiMuted')

    if self.step_count > 0 then add(glyph.SEPARATOR .. Presence.count(self.step_count, 'step'), 'UiMuted') end
    if elapsed then add(glyph.SEPARATOR .. elapsed, 'UiMuted') end

    local notes = guides.count(session.key)

    if notes > 0 then add(Presence.notes(notes), 'UiAccent') end

    return line
  end

  if self.phase == 'done' then
    local notes = guides.count(session.key)

    add(glyph.STATUS.done .. ' done', 'UiAdded')

    if notes > 0 then add(Presence.notes(notes), 'UiAccent') end
    if elapsed then add(glyph.SEPARATOR .. elapsed, 'UiMuted') end

    add(glyph.SEPARATOR .. '<leader>. chat', 'UiMuted')

    return line
  end

  if self.phase == 'failed' then
    add(glyph.STATUS.failed .. ' failed', 'UiError')
    add(glyph.SEPARATOR .. '<leader>. chat', 'UiMuted')

    return line
  end

  add(glyph.STATUS.pending .. ' stopped', 'UiMuted')

  return line
end

function Presence:width()
  return math.max(20, self.lens.window:get_text_width() - 4)
end

function Presence:body()
  local width = self:width()

  if self.phase == 'done' then
    local summary = Presence.sentence(self.reply)

    return { { '   ' }, { compact.line(summary ~= '' and summary or 'no answer', width), 'UiNormal' } }
  end

  if self.phase == 'failed' then
    return { { '   ' }, { compact.line(self.failure or 'no reason given', width), 'UiError' } }
  end

  return { { '   ' }, { Presence.tail(self.stream, width), self.phase == 'working' and self.stream_group or 'UiMuted' } }
end

function Presence:rows()
  local queued = self.phase == 'working' and self:queued() or {}

  if #queued > 0 then return Presence.queue_rows(queued, self:width()) end

  return { self:body() }
end

function Presence:draw(now)
  if not self.lens then return false end

  local head, rows = self:chunks(now), self:rows()
  local parts = { self:_build_signature(head) }

  for _, row in ipairs(rows) do
    parts[#parts + 1] = self:_build_signature(row)
  end

  local drawn = table.concat(parts, '\1')

  if drawn == self.drawn then return false end

  self.drawn = drawn

  if #rows ~= self.reserved then
    self.reserved = #rows
    self.lens:reserve(#rows)
  end

  self.lens:header(Lens.band(head), object.map(Lens.band, rows))

  return true
end

function Presence:safely(now)
  local ok, err = pcall(self.draw, self, now)

  if ok then return true end

  self:dispose()
  console.warn('Agent: the progress line stopped: ' .. tostring(err))

  return false
end

function Presence:finish(phase)
  if self.phase ~= 'working' then return end

  self.phase = phase
  self.finished = Timer.now()
  self:safely(self.finished)
end

function Presence:observe(event)
  local K = events.KIND
  local kind = event.kind

  if kind == K.tool_call or kind == K.tool_update then
    if event.id and not self.steps[event.id] then
      self.steps[event.id] = true
      self.step_count = self.step_count + 1
    end

    if event.title and event.title ~= '' then self.activity = event.title end

    local detail = Presence.detail(event)

    if detail ~= '' then
      self.stream, self.stream_group = detail, 'UiPath'
    end
  elseif kind == K.thought then
    self.activity = 'thinking'
    self.stream, self.stream_group = event.text or '', 'UiThought'
  elseif kind == K.message then
    self.activity = 'writing the answer'
    self.reply = event.text or self.reply
    self.stream, self.stream_group = self.reply, 'UiNormal'
  elseif kind == K.stop then
    if #self.session.queue == 0 then self:finish(event.reason == 'cancelled' and 'stopped' or 'done') end
  elseif kind == K.error then
    self.failure = event.message
    self:finish('failed')
  elseif kind == K.prompt and self.phase ~= 'working' then
    self:dispose()
  elseif kind == K.prompt and not event.steered then
    self:restart()
  end
end

function Presence:tick()
  if self.session.state == 'closed' then return self:dispose() end

  local now = Timer.now()

  if self.finished and now - self.finished > Presence.LINGER_MS then return self:dispose() end

  self.frame = self.frame + 1
  self:safely(now)
end

function Presence:start()
  local window = Window.find(self.request.win)

  if not window then return nil end

  self.lens = Lens(window, self.request.line):reserve(1)
  self.held = self.lens:follow('presence.' .. self.session.key, nil, function()
    Timer.schedule(function()
      self:dispose()
    end)
  end)
  self.unsubscribe = self.session:subscribe(function(event)
    self:observe(event)
  end)

  if not self:safely(Timer.now()) then return nil end

  clock.add(self.beat, function()
    self:tick()

    return true
  end, {
    rate = clock.RATE.step,
    visible = function()
      local window = Window.find(self.request.win)

      return window ~= nil and window:is_shown()
    end,
  })

  return self
end

local presence = {}

presence.Presence = Presence

function presence.clear(key)
  if active[key] then active[key]:dispose() end
end

function presence.show(session, request)
  if not watching_close then
    watching_close = true
    store.on('close', function(closed)
      presence.clear(closed.key)
    end)
  end

  presence.clear(session.key)

  local shown = Presence(session, request):start()

  if shown then active[session.key] = shown end

  return shown
end

function presence.find_at_cursor()
  local window = Window.get_current()

  for _, shown in pairs(active) do
    local lens = shown.lens

    if lens and lens.window:is_same(window) and lens.buffer.bufnr == window:get_buffer().bufnr then
      if lens:current() == window:get_cursor()[1] then return shown.session end
    end
  end
end

function presence.get(key)
  return active[key]
end

function presence.clear_all()
  for _, key in ipairs(object.keys(active)) do
    presence.clear(key)
  end
end

return presence
