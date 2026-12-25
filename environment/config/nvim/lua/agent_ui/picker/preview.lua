local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local list = lazy('core.utils.list')
local client = lazy('agent_ui.client')
local EVENT = require('agent_ui.types.events').KIND
local settings = lazy('agent_ui.settings.transcript')
local Block = lazy('agent_ui.transcript.model.Block')
local Document = lazy('agent_ui.transcript.view.Document')
local BlockBuilder = lazy('agent_ui.transcript.model.BlockBuilder')
local TranscriptView = lazy('agent_ui.transcript.view.TranscriptView')

local preview = {}

preview.PREVIEW_TURNS = 2

preview.EMPTY = 'no turns yet'

function preview:_preview_height(window, top, count)
  local status = self._document and self._document.status

  return window:get_text_height(top - 1, count - 1) + (status and #status.lines or 0)
end

function preview.has_turns(session)
  local prompts = session.log and session.log:get_prompts() or client.turns(session.history).prompts

  if #prompts > 0 then return true end

  local event = session.history[1]

  return event ~= nil and (event.kind == EVENT.prompt or event.kind == EVENT.user)
end

function preview:_preview_to_end(element)
  local count = #element:get_lines()

  if count == 0 then return end

  local window = element:get_window()

  if not window or not window:is_valid() then return end

  element:set_cursor({ count, 0 })

  local height = window:get_height()
  local low, high = 1, count

  while low < high do
    local mid = math.floor((low + high) / 2)

    if self:_preview_height(window, mid, count) <= height then
      high = mid
    else
      low = mid + 1
    end
  end

  local view = window:get_view()

  if view.topline ~= low then
    view.topline = low
    window:set_view(view)
  end
end

function preview:_at_bottom(element)
  local window = element:get_window()

  if not window or not window:is_valid() then return true end

  local view = window:get_view()

  return self:_preview_height(window, view.topline, #element:get_lines()) <= window:get_height()
end

function preview:_scroll_preview(direction)
  local body = self._body
  local element = body and body.elements.preview

  if not element or not element:is_valid() or self._loading then return end

  local row = self._filtered[self._selected]

  if not row or not row.session then return end

  local window = element:get_window()

  if not window or not window:is_valid() then return end

  local rows = math.max(1, math.floor(window:get_height() / 2))

  if direction == 'up' then
    window:scroll_up(rows)
  else
    window:scroll_down(rows)
  end

  self._preview_following = self:_at_bottom(element)

  if self._preview_following then self:_preview_to_end(element) end
end

function preview:_apply_fold_options(element)
  local window = element:get_window()

  if not window or not window:is_valid() then return end

  if window:get_option('smoothscroll') ~= true then window:set_option('smoothscroll', true) end

  for _, option in ipairs(TranscriptView.FOLD_OPTIONS) do
    local value = TranscriptView.WINDOW_OPTIONS[option]

    if window:get_option(option) ~= value then window:set_option(option, value) end
  end
end

function preview:_preview_document(element)
  local bufnr = element:get_buffer().bufnr

  if not self._document or self._document.bufnr ~= bufnr then
    self._document = Document(bufnr):attach()
    self._previewed = nil
    self:_apply_fold_options(element)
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
  self._preview_cache, self._preview_following = nil, true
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
  local revision = session and session.log and session.log.revision or self._revision
  local key = session
      and table.concat({ session.key, revision, self._revision, #session.history, session.state, #state.waiting }, ':')
    or ''

  if key == self._previewed then
    document:tick(state)

    if self._preview_following then self:_preview_to_end(element) end

    return
  end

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

  list.extend(blocks, BlockBuilder.queued(state.queue))

  document:write(blocks, state)

  if self._preview_following then self:_preview_to_end(element) end

  self._preview_cost = Timer.now() - self._preview_at
end

return preview
