local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local text = lazy('core.text')
local clock = lazy('ui.clock')
local Timer = lazy('core.Timer')
local motion = lazy('ui.motion')
local glyph = lazy('ui.design.glyph')
local pact_render = require('ui.pact.render')
local indicators = lazy('ui.pixel.indicators')
local theme = lazy('agent_ui.transcript.theme')
local format = require('agent_ui.picker.format')
local session_types = lazy('agent_ui.types.session')
local picker_list = require('ui.pact.gen.picker_list')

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

function list._build_column_header()
  local parts = {}

  for _, column in ipairs(COLUMNS) do
    local value = shorten(column.text or '', column.width)
    local pad = string.rep(' ', math.max(0, column.width - text.width(value)))
    parts[#parts + 1] = column.right and (pad .. value) or (value .. pad)
  end

  return table.concat(parts, ' ')
end

function list._build_column_tail(cells)
  local parts, segments = {}, {}

  segments[#segments + 1] = { id = '0', text = ' ', has_hl = true, hl = 'UiMuted' }

  for i, column in ipairs(COLUMNS) do
    if i > 1 then segments[#segments + 1] = { id = tostring(#segments), text = ' ', has_hl = true, hl = 'UiMuted' } end

    local cell = cells[i] or column
    local value = shorten(cell.text or '', column.width)
    local pad = string.rep(' ', math.max(0, column.width - text.width(value)))

    parts[#parts + 1] = column.right and (pad .. value) or (value .. pad)

    if column.right and #pad > 0 then
      segments[#segments + 1] = { id = tostring(#segments), text = pad, has_hl = true, hl = 'UiMuted' }
    end
    if #value > 0 then
      segments[#segments + 1] = {
        id = tostring(#segments),
        text = value,
        has_hl = true,
        hl = cell.hl or 'UiMuted',
      }
    end
    if not column.right and #pad > 0 then
      segments[#segments + 1] = { id = tostring(#segments), text = pad, has_hl = true, hl = 'UiMuted' }
    end
  end

  segments[#segments + 1] = { id = tostring(#segments), text = ' ', has_hl = true, hl = 'UiMuted' }

  return { text = table.concat(parts, ' '), segments = segments }
end

function list._build_label_segments(label, label_hl, positions)
  if label == '' then return {} end

  local ranges, from, last = {}, nil, nil

  for _, at in ipairs(positions or {}) do
    if at >= 1 and at <= #label then
      if from and at == last + 1 then
        last = at
      else
        if from then ranges[#ranges + 1] = { from, last } end
        from, last = at, at
      end
    end
  end

  if from then ranges[#ranges + 1] = { from, last } end

  local segments, cursor = {}, 1

  for _, range in ipairs(ranges) do
    if range[1] > cursor then
      segments[#segments + 1] = {
        id = tostring(#segments + 1),
        text = label:sub(cursor, range[1] - 1),
        has_hl = label_hl ~= nil,
        hl = label_hl or '',
      }
    end

    segments[#segments + 1] = {
      id = tostring(#segments + 1),
      text = label:sub(range[1], range[2]),
      has_hl = true,
      hl = 'UiAccent',
    }
    cursor = range[2] + 1
  end

  if cursor <= #label then
    segments[#segments + 1] = {
      id = tostring(#segments + 1),
      text = label:sub(cursor),
      has_hl = label_hl ~= nil,
      hl = label_hl or '',
    }
  end

  return segments
end

function list._set_selected_hl(window, group)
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
        list._set_selected_hl(window, 'UiSelected')
      end

      return false
    end

    local group = 'UiSelectedEase' .. motion.steps(hl.EASE_STEPS, progress)

    if group ~= last_group then
      last_group = group
      list._set_selected_hl(window, group)
    end

    return true
  end

  if paint(started) then clock.add('agent_ui.picker.ease:' .. tostring(self), paint) end
end

function list:_draw_indicators()
  local body = self._body
  local element = body and body.elements.list

  if not element or not element:is_valid() then return end

  local chunks, groups = {}, {}

  for index, mark in ipairs(self._marks or {}) do
    chunks[index] = indicators.chunk(mark.kind, mark.role)
    groups[index] = chunks[index] and chunks[index][2] or ''
  end

  local drawn = table.concat(groups, ';')

  if drawn == self._marks_drawn then return end

  self._marks_drawn = drawn
  element:clear_extmark_texts()

  for index, mark in ipairs(self._marks or {}) do
    if chunks[index] then
      element:place_extmark_text({ texts = { chunks[index] }, row = mark.row, col = mark.col or 1, pos = 'overlay' })
    end
  end
end

function list:_build_list_model(width)
  local inner = math.max(24, width - 2)
  local rows = self._filtered
  local sectioned = self._query == '' and self._mode == 'sessions'
  local columned = inner - COLUMNS_WIDTH - 4 >= 8
  local section
  local items, row_meta = {}, {}

  for i, row in ipairs(rows) do
    local show_section = sectioned and row.section ~= nil and row.section ~= section
    local section_heading = ''
    local show_columns = false
    local column_heading = ''

    if show_section then
      local count = 0

      for _, other in ipairs(rows) do
        if
          other.section == row.section
          and (row.section == 'live' and other.session and not other.subagent or not other.nested)
        then
          count = count + 1
        end
      end

      section_heading = SECTION[row.section] .. ' ' .. count

      if columned and row.section == 'live' then
        local header_text = list._build_column_header()
        local lead = ' SESSION'
        local gap = string.rep(' ', math.max(1, width - text.width(lead) - text.width(header_text) - 2))
        show_columns = true
        column_heading = 'SESSION' .. gap .. ' ' .. header_text .. ' '
      end
    end

    section = row.section or section

    local loading = self._loading
      and row.stored
      and session_types.get_identity(row.stored.agent, row.stored.id)
        == session_types.get_identity(self._loading.agent, self._loading.id)
    local column_tail = columned and row.columns and list._build_column_tail(row.columns)
    local meta = column_tail and column_tail.text
      or shorten(loading and 'loading' or row.meta or '', math.max(8, math.floor(inner / 2)))
    local label = shorten(row.label or '', math.max(8, inner - text.width(meta) - 4))
    local icon = row.icon or ' '
    local fold = ''

    if row.children then
      fold = (row.children > 0 and (row.folded and glyph.FOLD.closed or glyph.FOLD.open) or ' ') .. ' '
    end

    local tree = (row.branch or '') .. fold
    local head = ' ' .. tree .. icon .. ' ' .. label
    local tail_text = meta ~= '' and (' ' .. meta .. ' ') or ''
    local gap = tail_text ~= '' and string.rep(' ', math.max(1, width - text.width(head) - text.width(tail_text))) or ''
    local tail_segments = {}

    if column_tail then
      tail_segments = column_tail.segments
    elseif meta ~= '' then
      tail_segments[1] = { id = '1', text = tail_text, has_hl = true, hl = 'UiMuted' }
    end

    local indicator = loading and { 'loading', 'accent' } or row.indicator
    row_meta[i] = { lead = 1 + #tree, indicator = indicator }

    items[#items + 1] = {
      id = tostring(i),
      row_index = i,
      show_section = show_section,
      section_heading = section_heading,
      show_columns = show_columns,
      column_heading = column_heading,
      has_tree = tree ~= '',
      tree = tree,
      icon = icon,
      icon_hl = row.icon_hl or 'UiMuted',
      label_segments = list._build_label_segments(label, row.label_hl, row.match),
      has_gap = gap ~= '',
      gap = gap,
      tail_segments = tail_segments,
    }
  end

  return {
    model = {
      id = 'session-picker-list',
      empty = #rows == 0,
      items = items,
    },
    row_meta = row_meta,
  }
end

function list:_draw_list()
  local body = self._body

  if not body or not body.elements.list then return end

  local element = body.elements.list

  if not element:is_valid() then return end

  local window = element:get_window()
  local width = window and window:get_width() or 70
  local built = self:_build_list_model(width)
  local projected, err = pact_render.build_view(picker_list.PickerList, {
    initial_ports = { list_port = { model = built.model } },
  })
  if err then error(err) end

  local lines = projected.plan.lines
  local highlights = pact_render.build_extmarks(projected.plan)
  local line_of, row_of, marks = {}, {}, {}

  for _, hit in ipairs(projected.plan.hits) do
    local index = tonumber(hit.key)
    if index then
      local row_zero = hit.row_start
      line_of[index], row_of[row_zero + 1] = row_zero + 1, index
      local meta = built.row_meta[index]
      if meta and meta.indicator then
        marks[#marks + 1] = {
          row = row_zero,
          col = meta.lead,
          kind = meta.indicator[1],
          role = meta.indicator[2],
        }
      end
    end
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

    element:set_lines(lines)
    element:clear_extmark_highlights()

    for _, mark in ipairs(highlights) do
      element:place_extmark_highlight(mark)
    end
  end

  self:_draw_indicators()

  local row = math.min(line_of[self._selected] or 1, #lines)

  body.drawing = true
  element:set_cursor({ row, 0 })
  body.drawing = false

  self:_ease_selection(window, row)
end

return list
