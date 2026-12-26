local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local text = lazy('core.text')
local clock = lazy('ui.clock')
local Timer = lazy('core.Timer')
local motion = lazy('ui.motion')
local glyph = lazy('ui.design.glyph')
local indicators = lazy('ui.pixel.indicators')
local theme = lazy('agent_ui.transcript.theme')
local format = require('agent_ui.picker.format')
local session_types = lazy('agent_ui.types.session')

local SECTION = format.SECTION
local shorten = format.shorten

local COLUMNS = {
  { text = 'STATE', width = 10 },
  { text = 'MODEL', width = 20 },
  { text = 'COST', width = 7, right = true },
  { text = 'TIME', width = 7, right = true },
}

local list = {}

local COLUMNS_WIDTH = #COLUMNS - 1

for _, column in ipairs(COLUMNS) do
  COLUMNS_WIDTH = COLUMNS_WIDTH + column.width
end

local function column_cells(cells)
  local parts, spans, at = {}, {}, 0

  for i, column in ipairs(COLUMNS) do
    local cell = cells and cells[i] or column
    local value = shorten(cell.text or '', column.width)
    local pad = string.rep(' ', math.max(0, column.width - text.width(value)))
    local from = at + (column.right and #pad or 0)

    parts[#parts + 1] = column.right and (pad .. value) or (value .. pad)
    spans[#spans + 1] = { from = from, to = from + #value, hl = cells and cell.hl or 'UiMuted' }
    at = at + #pad + #value + 1
  end

  return { text = table.concat(parts, ' '), spans = spans }
end

local function match_ranges(positions, limit)
  local ranges, from, last = {}, nil, nil

  for _, at in ipairs(positions or {}) do
    if at <= limit then
      if from and at == last + 1 then
        last = at
      else
        if from then ranges[#ranges + 1] = { from, last } end

        from, last = at, at
      end
    end
  end

  if from then ranges[#ranges + 1] = { from, last } end

  return ranges
end

local function selected_as(window, group)
  local winhl = window:get_option('winhl') or ''
  local next_winhl = winhl:gsub('CursorLine:[%w_]+', 'CursorLine:' .. group)

  if next_winhl ~= winhl then window:set_option('winhl', next_winhl) end
end

function list:_ease_selection(window, row)
  if not window or self._eased_row == row then return end

  local first = self._eased_row == nil

  self._eased_row = row

  if first or theme.reduced() then return end

  local started = Timer.now()
  local ms = motion.DURATION.fast
  local last_group

  local function paint(now)
    if not window:is_valid() then return false end

    local progress = (now - started) / ms

    if progress >= 1 then
      if last_group ~= 'UiSelected' then
        last_group = 'UiSelected'
        selected_as(window, 'UiSelected')
      end

      return false
    end

    local group = 'UiSelectedEase' .. motion.steps(hl.EASE_STEPS, progress)

    if group ~= last_group then
      last_group = group
      selected_as(window, group)
    end

    return true
  end

  if paint(started) then clock.add('agent_ui.picker.ease:' .. tostring(self), paint) end
end

function list:_draw_indicators()
  local body = self._body
  local list = body and body.elements.list

  if not list or not list:is_valid() then return end

  local chunks, groups = {}, {}

  for index, mark in ipairs(self._marks or {}) do
    chunks[index] = indicators.chunk(mark.kind, mark.role)
    groups[index] = chunks[index] and chunks[index][2] or ''
  end

  local drawn = table.concat(groups, ';')

  if drawn == self._marks_drawn then return end

  self._marks_drawn = drawn
  list:clear_extmark_texts()

  for index, mark in ipairs(self._marks or {}) do
    if chunks[index] then
      list:place_extmark_text({ texts = { chunks[index] }, row = mark.row, col = mark.col or 1, pos = 'overlay' })
    end
  end
end

function list:_draw_list()
  local body = self._body

  if not body or not body.elements.list then return end

  local list = body.elements.list

  if not list:is_valid() then return end

  local window = list:get_window()
  local width = window and window:get_width() or 70
  local inner = math.max(24, width - 2)
  local rows = self._filtered
  local lines, highlights, marks = {}, {}, {}
  local line_of, row_of = {}, {}
  local sectioned = self._query == '' and self._mode == 'sessions'
  local columned = inner - COLUMNS_WIDTH - 4 >= 8
  local section

  local function push(line)
    lines[#lines + 1] = line

    return #lines - 1
  end

  for i, row in ipairs(rows) do
    if sectioned and row.section and row.section ~= section then
      local count = 0

      for _, other in ipairs(rows) do
        if
          other.section == row.section
          and (row.section == 'live' and other.session and not other.subagent or not other.nested)
        then
          count = count + 1
        end
      end

      local at = push(' ' .. SECTION[row.section] .. ' ' .. count)

      highlights[#highlights + 1] = { hl = 'UiMuted', row = at, col_range = { from = 1, to = #lines[#lines] } }

      if columned and row.section == 'live' then
        local header = column_cells()
        local lead = ' SESSION'
        local gap = string.rep(' ', math.max(1, width - text.width(lead) - text.width(header.text) - 2))
        local header_at = push(lead .. gap .. ' ' .. header.text .. ' ')

        highlights[#highlights + 1] = { hl = 'UiMuted', row = header_at, col_range = { from = 1, to = #lines[#lines] } }
      end
    end

    section = row.section or section

    local loading = self._loading
      and row.stored
      and session_types.get_identity(row.stored.agent, row.stored.id)
        == session_types.get_identity(self._loading.agent, self._loading.id)
    local cells = columned and row.columns and column_cells(row.columns)
    local meta = cells and cells.text
      or shorten(loading and 'loading' or row.meta or '', math.max(8, math.floor(inner / 2)))
    local label = shorten(row.label or '', math.max(8, inner - text.width(meta) - 4))
    local icon = row.icon or ' '
    local fold = ''

    if row.children then
      fold = (row.children > 0 and (row.folded and glyph.FOLD.closed or glyph.FOLD.open) or ' ') .. ' '
    end

    local tree = (row.branch or '') .. fold
    local head = ' ' .. tree .. icon .. ' ' .. label
    local tail = meta ~= '' and (' ' .. meta .. ' ') or ''
    local gap = tail ~= '' and string.rep(' ', math.max(1, width - text.width(head) - text.width(tail))) or ''
    local at = push(head .. gap .. tail)
    local line = lines[#lines]
    local lead = 1 + #tree
    local origin = lead + 1 + #icon

    line_of[i], row_of[at + 1] = at + 1, i

    if tree ~= '' then
      highlights[#highlights + 1] = { hl = 'UiMuted', row = at, col_range = { from = 1, to = lead } }
    end

    highlights[#highlights + 1] =
      { hl = row.icon_hl or 'UiMuted', row = at, col_range = { from = lead, to = lead + #icon } }

    if row.label_hl then
      highlights[#highlights + 1] = { hl = row.label_hl, row = at, col_range = { from = origin, to = #head } }
    end

    for _, range in ipairs(match_ranges(row.match, #label)) do
      highlights[#highlights + 1] =
        { hl = 'UiAccent', row = at, col_range = { from = origin + range[1] - 1, to = origin + range[2] } }
    end

    if tail ~= '' then
      highlights[#highlights + 1] = { hl = 'UiMuted', row = at, col_range = { from = #head + #gap, to = #line } }
    end

    if cells then
      for _, span in ipairs(cells.spans) do
        highlights[#highlights + 1] = {
          hl = span.hl,
          row = at,
          col_range = { from = #head + #gap + 1 + span.from, to = #head + #gap + 1 + span.to },
        }
      end
    end

    local indicator = row.indicator

    if loading then indicator = { 'loading', 'accent' } end
    if indicator then marks[#marks + 1] = { row = at, col = lead, kind = indicator[1], role = indicator[2] } end
  end

  if #rows == 0 then
    local at = push('  no matches')

    highlights[#highlights + 1] = { hl = 'UiMuted', row = at, col_range = { from = 2, to = #lines[#lines] } }
  end

  local signature = {}

  for _, mark in ipairs(highlights) do
    signature[#signature + 1] = mark.hl .. mark.row .. ':' .. mark.col_range.from .. '-' .. mark.col_range.to
  end

  for _, mark in ipairs(marks) do
    signature[#signature + 1] = 'o' .. mark.row .. ':' .. mark.col .. ':' .. mark.kind .. ':' .. tostring(mark.role)
  end

  local key = table.concat(lines, '\n') .. '\0' .. table.concat(signature, ';')

  self._rows_at, self._line_of = row_of, line_of

  if key ~= self._drawn then
    self._drawn, self._marks, self._marks_drawn = key, marks, nil

    list:set_lines(lines)
    list:clear_extmark_highlights()

    for _, mark in ipairs(highlights) do
      list:place_extmark_highlight(mark)
    end
  end

  self:_draw_indicators()

  local row = math.min(line_of[self._selected] or 1, #lines)

  body.drawing = true
  list:set_cursor({ row, 0 })
  body.drawing = false

  self:_ease_selection(window, row)
end

return list
