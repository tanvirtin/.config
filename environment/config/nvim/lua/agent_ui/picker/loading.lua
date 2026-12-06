local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local design = lazy('ui.design')
local shimmer = lazy('ui.shimmer')
local client = lazy('agent_ui.client')
local theme = lazy('agent_ui.transcript.theme')
local format = require('agent_ui.picker.format')

local shorten = format.shorten
local LISTING_MAX_MS = 5000

local loading = {}

function loading:_listed()
  if self._listing then
    self._listing.pending = math.max(0, self._listing.pending - 1)

    if self._listing.pending == 0 and Timer.now() >= self._listing.ends_at then return self:_end_listing() end
  end

  self:refresh()
end

function loading:_begin_listing()
  if self._mode ~= 'sessions' or theme.reduced() then return end

  local names = client.agents()

  if #names == 0 then return end

  local cached = #self._stored > 0

  self._listing = {
    cached = cached,
    pending = cached and 0 or #names,
    ends_at = Timer.now() + design.motion.DURATION.moderate,
    gives_up = Timer.now() + LISTING_MAX_MS,
  }
end

function loading:_check_listing(now)
  local listing = self._listing

  if not listing then return end
  if (listing.pending == 0 and now >= listing.ends_at) or now >= listing.gives_up then self:_end_listing() end
end

function loading:_cancel_listing()
  self._listing = nil
  self._drawn, self._detail_drawn = nil, nil
end

function loading:_end_listing()
  self:_cancel_listing()

  if self:is_open() then self:refresh() end
end

function loading:_begin_loading(entry)
  if self._loading then return false end

  self._loading = { id = entry.id, title = entry.title or 'untitled', started = Timer.now() }
  self._drawn, self._detail_drawn = nil, nil
  self:_draw_loading_title()

  return true
end

function loading:_stop_shimmer()
  if self._shimmer then self._shimmer:stop() end

  self._shimmer = nil
end

function loading:_end_loading()
  self:_stop_shimmer()
  self._loading = nil
  self._drawn, self._detail_drawn = nil, nil

  if self:is_open() then self:refresh() end
end

function loading:_draw_loading_title()
  local title = self._body.elements.title

  if not title:is_valid() then return end

  local prefix = ' loading '
  local line = prefix .. shorten(self._loading.title or 'untitled', self:width() - #prefix - 2)

  title:set_lines({ line })
  title:clear_extmark_highlights()
  title:clear_extmark_texts()
  title:place_extmark_highlight({ hl = 'UiAccent', row = 0, col_range = { from = 1, to = #prefix - 1 } })
  title:place_extmark_highlight({ hl = 'UiTitle', row = 0, col_range = { from = #prefix, to = #line } })

  if theme.reduced() or (self._shimmer and self._shimmer:running()) then return end

  self._shimmer = shimmer.Shimmer(title:get_buffer(), { row = 0, from = 1, to = #prefix - 1, tint = 'Accent' })
  self._shimmer:start(Timer.now())
end

return loading
