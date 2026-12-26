local str = require('core.utils.str')
local treesitter = require('core.editor.treesitter')
local MarkSpec = require('ui.MarkSpec')
local table_layout = require('ui.markdown.table')
local layer = require('ui.design.layer')
local glyph = require('ui.design.glyph')

local nodes = {}

nodes.PRIORITY = layer.of('syntax')

nodes.HEADING_ICONS = { '', '', '', '', '', '' }

nodes.BULLETS = glyph.BULLETS

nodes.CALLOUTS = {
  note = { icon = glyph.STATUS.info .. ' ', hl = 'UiInfo' },
  info = { icon = glyph.STATUS.info .. ' ', hl = 'UiInfo' },
  tip = { icon = glyph.STATUS.hint .. ' ', hl = 'UiHint' },
  important = { icon = glyph.STATUS.attention .. ' ', hl = 'UiHint' },
  warning = { icon = glyph.STATUS.warning .. ' ', hl = 'UiWarn' },
  caution = { icon = glyph.STATUS.failed .. ' ', hl = 'UiError' },
  thought = { icon = '', hl = 'UiMuted', label = 'Thought', defer = true },
}

nodes.RULE_WIDTH = 400

function nodes.mark(out, row, col, opts)
  opts.strict = false
  MarkSpec.add(out, row, col, opts, nodes.PRIORITY)
end

local mark = nodes.mark

function nodes._count_depth(node, type)
  local count = 0
  local parent = node:parent()

  while parent do
    if parent:type() == type then count = count + 1 end
    parent = parent:parent()
  end

  return count
end

local Source = {}
Source.__index = Source

function nodes.source(lines, offset)
  return setmetatable({ lines = lines, offset = offset, text = table.concat(lines, '\n') .. '\n' }, Source)
end

function Source:line(row)
  return self.lines[row - self.offset + 1] or ''
end

function Source:range(node)
  local start_row, start_col, end_row, end_col = node:range()

  return {
    start_row = start_row + self.offset,
    start_col = start_col,
    end_row = end_row + self.offset,
    end_col = end_col,
  }
end

function Source:start(node)
  local row, col = node:start()

  return { row = row + self.offset, col = col }
end

function Source:last_row(node)
  local range = self:range(node)
  local end_row, end_col = range.end_row, range.end_col

  return end_col == 0 and end_row - 1 or end_row
end

function Source:last_line()
  return self.offset + #self.lines - 1
end

function Source:node_text(node)
  return treesitter.node_text(node, self.text)
end

local NODES = {}

function NODES.heading(out, node, src)
  local row = src:start(node).row
  local marker = node:child(0)
  local level = tonumber(marker:type():match('atx_h(%d)_marker')) or 1
  local _, _, _, marker_end = marker:range()
  local text = src:line(row)
  local hide = marker_end + (text:sub(marker_end + 1, marker_end + 1) == ' ' and 1 or 0)

  local icon = nodes.HEADING_ICONS[level] or ''

  mark(out, row, 0, { end_col = hide, conceal = '' })
  mark(out, row, 0, {
    virt_text = icon ~= '' and { { icon, 'UiMarkdownHeading' .. level } } or nil,
    virt_text_pos = icon ~= '' and 'inline' or nil,
    hl_group = 'UiMarkdownHeading' .. level,
    end_row = row,
    end_col = #text,
  })
end

function NODES.code(out, node, src, opts)
  local start_row = src:start(node).row
  local language

  for child in node:iter_children() do
    if child:type() == 'info_string' then
      local lang = child:named_child(0)
      language = src:node_text(lang or child)
    end
  end

  local last = src:last_row(node)

  local family = language and (language:match('^(%w+)_%w') or language)
  local surface = 'UiMarkdownCode'

  if opts.code_hl and family and opts.code_hl[family] ~= nil then surface = opts.code_hl[family] or nil end

  for row = start_row, last do
    if surface then mark(out, row, 0, { line_hl_group = surface, priority = layer.of('surface') }) end
  end

  if language and not opts.hidden_labels[family] and start_row + 1 <= last then
    mark(out, start_row + 1, 0, { virt_lines = { { { language, 'UiMuted' } } }, virt_lines_above = true })
  end
end

function nodes._is_task(marker)
  local next = marker:next_named_sibling()
  local type = next and next:type() or ''

  return type == 'task_list_marker_checked' or type == 'task_list_marker_unchecked'
end

function NODES.bullet(out, node, src)
  local range = src:range(node)
  local row, col, end_col = range.start_row, range.start_col, range.end_col
  local bullets = nodes.BULLETS

  if nodes._is_task(node) then return mark(out, row, col, { end_col = end_col, conceal = '' }) end

  mark(out, row, col, {
    end_col = col + 1,
    virt_text = { { bullets[(nodes._count_depth(node, 'list') - 1) % #bullets + 1], 'UiMarkdownBullet' } },
    virt_text_pos = 'overlay',
  })
end

function nodes._build_checkbox(icon, hl)
  return function(out, node, src)
    local range = src:range(node)
    local row, col, end_col = range.start_row, range.start_col, range.end_col

    mark(out, row, col, { end_col = end_col, conceal = '' })
    mark(out, row, col, { virt_text = { { icon, hl } }, virt_text_pos = 'inline' })
  end
end

NODES.checked = nodes._build_checkbox(glyph.STATUS.done, 'UiMarkdownChecked')
NODES.unchecked = nodes._build_checkbox(glyph.STATUS.pending, 'UiMarkdownUnchecked')

function NODES.quote(out, node, src, renderer)
  local start_row = src:start(node).row
  local first = src:line(start_row)
  local name = first:match('^[%s>]*%[!(%a+)%]')
  local callout = name and nodes.CALLOUTS[name:lower()]

  for row = start_row, src:last_row(node) do
    local text = src:line(row)
    local markers = text:match('^[%s>]*')

    for col = 1, #markers do
      if markers:sub(col, col) == '>' then
        mark(out, row, col - 1, {
          end_col = col,
          virt_text = { { ' ' } },
          virt_text_pos = 'overlay',
        })
      end
    end

    if not callout and #text > #markers then
      mark(out, row, #markers, { end_col = #text, hl_group = 'UiMarkdownQuote' })
    end

    if callout and row == start_row then
      local title = text:sub(#markers + 1):gsub('^%[!%a+%]%s*', '')
      local label = callout.label or name:sub(1, 1):upper() .. name:sub(2):lower()

      mark(out, row, #markers, { end_col = #text, conceal = '' })

      if not (callout.defer and renderer and renderer.defer_callouts) then
        mark(out, row, #markers, {
          virt_text = { { callout.icon .. (title ~= '' and title or label), callout.hl } },
          virt_text_pos = 'inline',
        })
      end
    end
  end
end

function NODES.rule(out, node, src)
  local row = src:start(node).row

  mark(out, row, 0, {
    virt_text = { { string.rep(glyph.LINE.rule, nodes.RULE_WIDTH), 'UiMarkdownRule' } },
    virt_text_pos = 'overlay',
    virt_text_win_col = 0,
  })
end

local ALIGN = {
  pipe_table_align_left = table_layout.ALIGN.left,
  pipe_table_align_right = table_layout.ALIGN.right,
}

function nodes._resolve_align(cell)
  local left, right

  for child in cell:iter_children() do
    if child:type() == 'pipe_table_align_left' then left = true end
    if child:type() == 'pipe_table_align_right' then right = true end
  end

  if left and right then return table_layout.ALIGN.center end
  if right then return ALIGN.pipe_table_align_right end

  return ALIGN.pipe_table_align_left
end

function nodes._collect_cells(row, src)
  local out = {}

  for child in row:iter_children() do
    if child:type() == 'pipe_table_cell' then out[#out + 1] = str.trim(src:node_text(child)) end
  end

  return out
end

function NODES.table(out, node, src)
  local header, rows, aligns = nil, {}, {}

  for child in node:iter_children() do
    local type = child:type()

    if type == 'pipe_table_header' then
      header = nodes._collect_cells(child, src)
    elseif type == 'pipe_table_delimiter_row' then
      for cell in child:iter_children() do
        if cell:type() == 'pipe_table_delimiter_cell' then aligns[#aligns + 1] = nodes._resolve_align(cell) end
      end
    elseif type == 'pipe_table_row' then
      rows[#rows + 1] = nodes._collect_cells(child, src)
    end
  end

  if not header then return end

  local first, last = src:start(node).row, src:last_row(node)
  local box = table_layout.lines(header, rows, aligns)

  if last + 1 <= src:last_line() then
    mark(out, last + 1, 0, { virt_lines = box, virt_lines_above = true })
  elseif first - 1 >= src.offset then
    mark(out, first - 1, 0, { virt_lines = box })
  else
    return
  end

  for row = first, last do
    mark(out, row, 0, { conceal_lines = '' })
  end
end

nodes.NODES = NODES

return nodes
