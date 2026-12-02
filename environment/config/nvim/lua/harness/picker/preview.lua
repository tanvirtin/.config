local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local client = lazy('harness.client')
local EVENT = require('harness.types.events').KIND
local settings = lazy('harness.settings.transcript')
local Block = lazy('harness.transcript.model.Block')
local Document = lazy('harness.transcript.view.Document')
local BlockBuilder = lazy('harness.transcript.model.BlockBuilder')
local TranscriptView = lazy('harness.transcript.view.TranscriptView')

local preview = {}

preview.PREVIEW_TURNS = 2

preview.EMPTY = 'no turns yet'

function preview.has_turns(session)
  local starts = client.turns(session.history, session.log and session.log.turns).starts
  local event = session.history[starts[#starts]]

  return event ~= nil and (event.kind == EVENT.prompt or event.kind == EVENT.user)
end

function preview:_preview_document(element)
  local bufnr = element:get_buffer().bufnr

  if not self._document or self._document.bufnr ~= bufnr then
    self._document = Document(bufnr):attach()
    self._previewed = nil
  end

  return self._document
end

function preview:_watch_preview(session)
  if self._watched == session then return end

  self:_unwatch_preview()
  self._watched = session
  self._preview_cache = {}

  if not session then return end

  self._revision = 0
  self._unwatch = session:subscribe(function()
    self._revision = self._revision + 1
    self:_schedule_preview()
  end)
end

function preview:_unwatch_preview()
  if self._unwatch then self._unwatch() end
  if self._pacer then self._pacer:stop() end

  self._unwatch, self._watched, self._revision, self._preview_scheduled = nil, nil, 0, false
  self._preview_cache = nil
end

function preview:_schedule_preview()
  if self._preview_scheduled then return end

  self._preview_scheduled = true
  self._pacer = self._pacer or Timer()

  local function draw()
    self._preview_scheduled = false

    if self:is_open() then self:_draw_detail() end
  end

  local frame = math.max(settings:get('frame_ms'), (self._preview_cost or 0) * 2)
  local wait = self._preview_at and frame - (Timer.now() - self._preview_at) or 0

  if wait > 0 then
    self._pacer:after(wait, draw)
  else
    Timer.schedule(draw)
  end
end

function preview:_draw_preview()
  local body = self._body
  local element = body and body.elements.preview

  if not element or not element:is_valid() or self._loading then return end

  local row = self._filtered[self._selected]
  local session = row and row.session

  self:_watch_preview(session)

  if self._detail_drawn then
    self._detail_drawn = nil
    element:clear_extmark_highlights()
    element:clear_extmark_texts()
  end

  local document = self:_preview_document(element)
  local state = session
      and {
        running = session:running(),
        waiting = session:waiting(),
        queue = session:queued(),
        started = TranscriptView.turn_started(session),
        frame = math.floor(Timer.now() / 120),
        width = document:text_width(),
        owner = document,
      }
    or { running = false }
  local key = session
      and table.concat({ session.key, self._revision, #session.history, session.state, #state.waiting }, ':')
    or ''

  if key == self._previewed then return document:tick(state) end

  if not session or (self._previewed or ''):match('^[^:]*') ~= session.key then document:reset() end

  self._previewed = key
  self._preview_at = Timer.now()

  if not session or not preview.has_turns(session) then
    document:clear()
    element:clear_extmark_highlights()
    element:set_lines(session and { preview.EMPTY } or {})

    if session then
      element:place_extmark_highlight({ hl = 'UiMuted', row = 0, col_range = { from = 0, to = #preview.EMPTY } })
      element:set_cursor({ 1, 0 })
    end

    document:reset()

    return
  end

  local width = document:text_width()

  if width ~= self._preview_width then
    self._preview_width = width
    self._preview_cache = {}
  end

  local blocks = {}

  for _, block in
    ipairs(BlockBuilder.build(session.history, nil, {
      times = session.times,
      dir = session.dir,
      running = state.running,
      waiting = state.waiting,
      cache = self._preview_cache,
      index = session.log and session.log.turns,
      groups = true,
      live_turns = preview.PREVIEW_TURNS,
      width = width,
    }))
  do
    if block.kind ~= Block.KIND.title and block.kind ~= Block.KIND.collapsed then blocks[#blocks + 1] = block end
  end

  document:write(blocks, state)
  document:tick(state)

  local count = #element:get_lines()

  if count > 0 then element:set_cursor({ count, 0 }) end

  self._preview_cost = Timer.now() - self._preview_at
end

return preview
