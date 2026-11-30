local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local EVENT = require('harness.types.events').KIND
local Block = lazy('harness.transcript.model.Block')
local Document = lazy('harness.transcript.view.Document')
local BlockBuilder = lazy('harness.transcript.model.BlockBuilder')
local TranscriptView = lazy('harness.transcript.view.TranscriptView')

local preview = {}

preview.PREVIEW_TURNS = 2

preview.EMPTY = 'no turns yet'

function preview.turns_of(session)
  local total = 0

  for _, event in ipairs(session.history) do
    if event.kind == EVENT.prompt and not event.steered then total = total + 1 end
  end

  return total
end

function preview.preview_tail(session, turns)
  local history, times = session.history, session.times
  local from, seen = 1, 0

  for i = #history, 1, -1 do
    local event = history[i]

    if event.kind == EVENT.prompt and not event.steered then
      seen = seen + 1
      from = i

      if seen == turns then break end
    end
  end

  return vim.list_slice(history, from), vim.list_slice(times or {}, from)
end

function preview:_preview_document(element)
  local bufnr = element:get_buffer().bufnr

  if not self._document or self._document.bufnr ~= bufnr then
    self._document = Document(bufnr):attach()
    self._previewed = nil
  end

  return self._document
end

function preview:_draw_preview()
  local body = self._body
  local element = body and body.elements.preview

  if not element or not element:is_valid() or self._loading then return end

  local row = self._filtered[self._selected]
  local session = row and row.session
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
  local key = session and table.concat({ session.key, #session.history, session.state, #state.waiting }, ':') or ''

  if key == self._previewed then return document:tick(state) end

  if not session or (self._previewed or ''):match('^[^:]*') ~= session.key then document:reset() end

  self._previewed = key

  local history, times = {}, {}

  if session then
    history, times = preview.preview_tail(session, preview.PREVIEW_TURNS)
  end

  if not session or preview.turns_of(session) == 0 then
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

  local blocks = {}

  if #history > 0 then
    for _, block in
      ipairs(BlockBuilder.build(history, nil, {
        times = times,
        dir = session.dir,
        running = state.running,
        waiting = state.waiting,
        groups = true,
        width = document:text_width(),
      }))
    do
      if block.kind ~= Block.KIND.title then blocks[#blocks + 1] = block end
    end
  end

  document:write(blocks, state)
  document:tick(state)

  local count = #element:get_lines()

  if count > 0 then element:set_cursor({ count, 0 }) end
end

return preview
