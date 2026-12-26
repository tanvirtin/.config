local lazy = require('core.lazy')

local text = lazy('core.text')
local client = lazy('agent_ui.client')
local format = require('agent_ui.picker.format')
local keymaps = lazy('agent_ui.settings.keymaps')

local home = format.home

local detail = {}

local function wrap(value, width)
  local out, line = {}, ''

  for word in value:gmatch('%S+') do
    if line == '' then
      line = word
    elseif text.width(line .. ' ' .. word) <= width then
      line = line .. ' ' .. word
    else
      out[#out + 1] = line
      line = word
    end
  end

  if line ~= '' then out[#out + 1] = line end

  return out
end

function detail:_preview_columns()
  local element = self._body and self._body.elements.preview

  if element and element:is_valid() then return element:get_width() end

  return 80
end

function detail:_detail_of(row)
  local lines, highlights = {}, {}

  local function put(value, hl)
    lines[#lines + 1] = value

    if hl then highlights[#highlights + 1] = { hl = hl, row = #lines - 1, col_range = { from = 0, to = #value } } end
  end

  local function field(key, value, hl)
    if value == nil or value == '' then return end

    value = tostring(value)

    local line = ' ' .. key
    local from = #line + 2

    lines[#lines + 1] = line .. '  ' .. value
    highlights[#highlights + 1] = { hl = 'UiMuted', row = #lines - 1, col_range = { from = 1, to = 1 + #key } }

    if hl then
      highlights[#highlights + 1] = { hl = hl, row = #lines - 1, col_range = { from = from, to = #lines[#lines] } }
    end
  end

  if row and row.stored then
    local entry = row.stored
    local spec = client.agent(entry.agent)

    put(' ' .. (entry.title or 'untitled'), 'UiTitle')
    field('agent', entry.agent)
    field('used', row.age, 'UiMuted')
    field('dir', home(self._dir))
    field('fork', spec and spec.fork_at_message and 'from any message' or 'not supported', 'UiMuted')

    if self._pending_delete and self._pending_delete.entry == entry then
      put(' press ' .. keymaps:get('sessions').delete .. ' again to delete, <Esc> to cancel', 'UiWarn')
    end
  elseif row and row.action == 'agent' then
    put(' ' .. row.agent, 'UiTitle')

    for _, line in ipairs(wrap(row.spec.description or '', math.max(20, self:_preview_columns() - 2))) do
      put(' ' .. line, 'UiMuted')
    end

    field('command', row.spec.command)
    field('model', row.spec.model or 'whatever it is set to')
    field('login', row.spec.login, 'UiMuted')
    field('fork', row.spec.fork_at_message and 'from any message' or 'not supported', 'UiMuted')
  elseif row and row.action == 'new' then
    put(' New session', 'UiTitle')
    put(' Start a conversation on any of the agents you have.', 'UiMuted')
    put(' Press <CR> to see them, then <CR> again to start.', 'UiMuted')
  elseif row and row.action == 'back' then
    put(' Sessions', 'UiTitle')
    put(' Switch between the sessions you have open.', 'UiMuted')
    put(' Each one is a transcript buffer; pick it to switch to it.', 'UiMuted')
  else
    put(' Nothing selected', 'UiMuted')
  end

  return { lines = lines, highlights = highlights }
end

function detail:_draw_detail()
  local row = self._filtered[self._selected]

  if row and row.session then return self:_draw_preview() end

  local body = self._body
  local element = body and body.elements.preview

  if not element or not element:is_valid() or self._loading then return end

  local rendered = self:_detail_of(row)
  local lines, highlights = rendered.lines, rendered.highlights
  local marks = {}

  for _, mark in ipairs(highlights) do
    marks[#marks + 1] = mark.hl .. mark.row .. ':' .. mark.col_range.from .. '-' .. mark.col_range.to
  end

  local key = table.concat(lines, '\n') .. '\0' .. table.concat(marks, ';')

  if key == self._detail_drawn then return end

  self:_unwatch_preview()
  if self._document then self._document:clear() end
  self._previewed = nil
  self._detail_drawn = key

  element:set_lines(lines)
  element:clear_extmark_highlights()
  element:clear_extmark_texts()

  for _, mark in ipairs(highlights) do
    element:place_extmark_highlight(mark)
  end

  element:set_cursor({ 1, 0 })
end

return detail
