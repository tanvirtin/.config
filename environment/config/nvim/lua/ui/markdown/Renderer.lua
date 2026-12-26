local list = require('core.utils.list')
local fences = require('core.fences')
local Buffer = require('core.editor.Buffer')
local Timer = require('core.Timer')
local text_utils = require('core.text')
local treesitter = require('core.editor.treesitter')
local MarkSpec = require('ui.MarkSpec')
local Object = require('core.Object')
local nodes = require('ui.markdown.nodes')
local layer = require('ui.design.layer')
require('ui.hl')

local Renderer = Object:extend()

Renderer.NAMESPACE = Buffer.namespace('ui.markdown')

Renderer.INLINE = require('core.dataclass').enum({ 'link', 'code' })

Renderer.HEADING_ICONS = nodes.HEADING_ICONS
Renderer.BULLETS = nodes.BULLETS
Renderer.CALLOUTS = nodes.CALLOUTS
Renderer.RULE_WIDTH = nodes.RULE_WIDTH
Renderer.NODES = nodes.NODES

Renderer.HIGHLIGHT_PRIORITY = layer.of('highlight')
Renderer.LINK_PRIORITY = layer.of('link')

local QUERY = treesitter.parse_query(
  'markdown',
  [[
  (atx_heading) @heading
  (fenced_code_block) @code
  [(list_marker_minus) (list_marker_plus) (list_marker_star)] @bullet
  (task_list_marker_checked) @checked
  (task_list_marker_unchecked) @unchecked
  (block_quote) @quote
  (thematic_break) @rule
  (pipe_table) @table
]]
)

local INLINE_QUERY = treesitter.parse_query(
  'markdown_inline',
  [[
  (inline_link (link_destination) @link)
  (code_span) @code
]]
)

function Renderer:constructor(bufnr, opts)
  opts = opts or {}

  return {
    bufnr = bufnr,
    buffer = Buffer(bufnr),
    hidden_labels = opts.hidden_labels or {},
    code_hl = opts.code_hl or {},
    resolve = opts.resolve,
    defer_callouts = opts.defer_callouts or false,
  }
end

function Renderer._extract_inline_text(text, kind)
  if kind == Renderer.INLINE.code then return (text:gsub('^`+%s?', ''):gsub('%s?`+$', '')) end

  return text
end

local queries = {}

function Renderer.highlights(lang)
  if queries[lang] == nil then
    local ok, query = pcall(function()
      local sources = {}

      for _, file in ipairs(treesitter.query_files(lang, 'highlights')) do
        sources[#sources + 1] = table.concat(text_utils.read_file(file), '\n')
      end

      return #sources > 0 and treesitter.parse_query(lang, table.concat(sources, '\n')) or false
    end)

    queries[lang] = ok and query or false
  end

  return queries[lang] or nil
end

local aliases = {}

function Renderer.alias(label)
  local known = aliases[label]

  if known ~= nil then return known end

  local lang = label:match('^%w+_(%w+)$')
  local ok = lang ~= nil and pcall(treesitter.add_language, lang)

  if ok then treesitter.register_language(lang, label) end

  aliases[label] = ok and lang or false

  return aliases[label]
end

function Renderer._register_aliases(lines)
  for _, line in ipairs(lines) do
    local label = line:match('^%s*```+(%w+_%w+)%s*$')

    if label then Renderer.alias(label) end
  end
end

local syntax_cache, syntax_size = {}, 0
local warm, waiting = {}, {}

Renderer.SYNTAX_MAX = 1000

function Renderer.ready(lang, on_ready)
  if warm[lang] then return true end

  if on_ready then
    if not waiting[lang] then
      waiting[lang] = {}

      Timer.schedule(function()
        pcall(treesitter.query, lang, 'highlights')
        warm[lang] = true

        local callbacks = waiting[lang]

        waiting[lang] = nil

        for _, callback in ipairs(callbacks) do
          pcall(callback)
        end
      end)
    end

    table.insert(waiting[lang], on_ready)
  end

  return false
end

function Renderer.syntax(text, lang)
  local key = lang .. '\0' .. text
  local cached = syntax_cache[key]

  if cached then return cached end

  local spans = {}
  local found, query = pcall(treesitter.query, lang, 'highlights')
  local ok, parser = pcall(treesitter.string_parser, text, lang, { injections = { [lang] = '' } })

  if found and query and ok and parser then
    local tree = parser:parse(true)[1]

    if tree then
      for id, node, metadata in query:iter_captures(tree:root(), text, 0, 1) do
        local name = query.captures[id]

        if name:sub(1, 1) ~= '_' and name ~= 'spell' and name ~= 'nospell' and name ~= 'conceal' then
          local range = treesitter.range(node, text, metadata[id])

          if range[1] == 0 then
            spans[#spans + 1] = {
              range[2],
              range[4] == 0 and range[5] or #text,
              '@' .. name .. '.' .. lang,
              tonumber(metadata.priority or (metadata[id] and metadata[id].priority)) or Renderer.HIGHLIGHT_PRIORITY,
            }
          end
        end
      end
    end
  end

  if syntax_size >= Renderer.SYNTAX_MAX then
    syntax_cache, syntax_size = {}, 0
  end

  syntax_cache[key], syntax_size = spans, syntax_size + 1

  return spans
end

function Renderer.code(out, text, lang, row, col)
  for _, span in ipairs(Renderer.syntax(text, lang)) do
    MarkSpec.add(out, row, col + span[1], { end_col = col + span[2], hl_group = span[3], priority = span[4] })
  end

  return out
end

function Renderer._resolve_group(value)
  return type(value) == 'function' and value() or value
end

function Renderer.content(block, spec)
  local out = {}
  local lines = block and block.lines

  if not lines or not spec or not spec.language then return out end

  local captures = spec.captures or {}
  local first = spec.first or 1
  local last = spec.last or (#lines - (spec.trim or 0))
  local start = block.start or 0

  for i = first, last do
    local line = lines[i]

    if line and line ~= '' then
      for _, span in ipairs(Renderer.syntax(line, spec.language)) do
        local name = span[3]:match('^@([%w_]+)')
        local hl = name and Renderer._resolve_group(captures[name])

        if hl then
          MarkSpec.add(out, start + i - 1, span[1], {
            end_col = span[2],
            hl_group = hl,
            priority = span[4],
          })
        end
      end
    end
  end

  return out
end

function Renderer._read_capture_option(metadata, id, key)
  return metadata[key] or (metadata[id] and metadata[id][key])
end

function Renderer._highlight_trees(out, parser, src, first, last)
  local seen = {}

  parser:for_each_tree(function(tree, ltree)
    local lang = ltree:lang()
    local query = Renderer.highlights(lang)

    if not query then return end

    for id, node, metadata in query:iter_captures(tree:root(), src.text, first, last) do
      local name = query.captures[id]

      if name:sub(1, 1) ~= '_' and name ~= 'spell' and name ~= 'nospell' then
        local range = treesitter.range(node, src.text, metadata[id])
        local opts = {
          end_row = range[4] + src.offset,
          end_col = range[5],
          priority = tonumber(Renderer._read_capture_option(metadata, id, 'priority')) or Renderer.HIGHLIGHT_PRIORITY,
          conceal = Renderer._read_capture_option(metadata, id, 'conceal'),
        }

        if name ~= 'conceal' then opts.hl_group = '@' .. name .. '.' .. lang end
        if Renderer._read_capture_option(metadata, id, 'conceal_lines') then opts.conceal_lines = '' end

        local key = string.format('%d:%d:%d:%d:%s:%d', range[1], range[2], range[4], range[5], name, opts.priority)

        if not seen[key] then
          seen[key] = true
          nodes.mark(out, range[1] + src.offset, range[2], opts)
        end
      end
    end
  end)
end

function Renderer:_inline(out, parser, src, first, last)
  if not self.resolve then return end

  local child = parser:children().markdown_inline

  if not child then return end

  for _, tree in pairs(child:trees()) do
    for id, node in INLINE_QUERY:iter_captures(tree:root(), src.text, first, last) do
      local kind = INLINE_QUERY.captures[id]
      local decoration = self.resolve(kind, Renderer._extract_inline_text(src:node_text(node), kind))

      if decoration then
        local resolved_range = src:range(kind == Renderer.INLINE.link and node:parent() or node)
        local row, col, end_row, end_col =
          resolved_range.start_row, resolved_range.start_col, resolved_range.end_row, resolved_range.end_col

        nodes.mark(out, row, col, { virt_text = { decoration.icon }, virt_text_pos = 'inline' })
        nodes.mark(out, row, col, {
          end_row = end_row,
          end_col = end_col,
          hl_group = 'UiMarkdownLink',
          priority = Renderer.LINK_PRIORITY,
        })
      end
    end
  end
end

function Renderer.reaches(row, opts, from)
  if row >= from then return true end

  return opts.end_row ~= nil and opts.end_row >= from
end

function Renderer._count_marker(line, marker)
  local n, at = 0, 1

  while true do
    at = line:find(marker, at, true)

    if not at then break end
    if at == 1 or line:sub(at - 1, at - 1) ~= '\\' then n = n + 1 end

    at = at + #marker
  end

  return n
end

function Renderer.closers(line)
  local tick = string.char(96)

  if Renderer._count_marker(line, tick) % 2 == 1 then return tick end
  if line:find('%]%(%s*[^)]*$') then return ')' end
  if Renderer._count_marker(line, '**') % 2 == 1 then return '**' end
  if Renderer._count_marker((line:gsub('%*%*', ''):gsub('\\*', '')), '*') % 2 == 1 then return '*' end
  if Renderer._count_marker(line, '__') % 2 == 1 then return '__' end
  if Renderer._count_marker(line, '[') > Renderer._count_marker(line, ']') then return '](about:blank)' end

  return ''
end

function Renderer.complete(lines)
  local last = lines[#lines]

  if not last or last == '' then return lines end

  local closers = Renderer.closers(last)

  if closers == '' then return lines end

  local out = list.slice(lines)

  out[#out] = last .. closers

  return out
end

function Renderer.clamp(marks, last_row, last_col)
  if not last_row then return marks end

  local out = {}

  for _, mark in ipairs(marks) do
    if mark.row <= last_row then
      if mark.row == last_row then
        if mark.col > last_col then mark.col = last_col end

        if mark.opts.end_row == nil or mark.opts.end_row == last_row then
          if mark.opts.end_col and mark.opts.end_col > last_col then mark.opts.end_col = last_col end
        elseif mark.opts.end_row > last_row then
          mark.opts.end_row, mark.opts.end_col = last_row, last_col
        end
      elseif mark.opts.end_row and mark.opts.end_row > last_row then
        mark.opts.end_row, mark.opts.end_col = last_row, last_col
      end

      out[#out + 1] = mark
    end
  end

  return out
end

function Renderer:annotate(lines, offset, from, opts)
  local out = {}

  offset = offset or 0

  Renderer._register_aliases(lines)
  local last_row, last_col

  if opts and opts.live and not fences.fenced_at(lines, #lines) then
    last_row, last_col = offset + #lines - 1, #(lines[#lines] or '')
    lines = Renderer.complete(lines)
  end

  local src = nodes.source(lines, offset)
  local ok, parser = pcall(treesitter.string_parser, src.text, 'markdown')

  if not ok or not parser then return out end

  local first = from and from > offset and from - offset or 0
  local last = #lines
  local tree = parser:parse(first > 0 and { first, last } or true)[1]

  if not tree then return out end

  for id, node in QUERY:iter_captures(tree:root(), src.text, first, last) do
    nodes.NODES[QUERY.captures[id]](out, node, src, self)
  end

  Renderer._highlight_trees(out, parser, src, first, last)
  self:_inline(out, parser, src, first, last)

  if first == 0 then return Renderer.clamp(out, last_row, last_col) end

  local kept = {}

  for _, mark in ipairs(out) do
    if Renderer.reaches(mark.row, mark.opts, offset + first) then kept[#kept + 1] = mark end
  end

  return Renderer.clamp(kept, last_row, last_col)
end

Renderer.WARM_SAMPLE = {
  '# a',
  '> [!note]',
  '> b',
  '',
  '- c `d` [e](f)',
  '',
  '```lua',
  'local x = 1',
  '```',
  '',
  '| a |',
  '| - |',
}

function Renderer.warm()
  pcall(function()
    Renderer(0, { resolve = function() end }):annotate(Renderer.WARM_SAMPLE, 0)
  end)
end

function Renderer:inline_at(row, col)
  local line = self.buffer:get_lines(row, row + 1)[1]

  if not line or line == '' then return nil end

  local parser = treesitter.string_parser(line, 'markdown')

  parser:parse(true)

  local child = parser:children().markdown_inline

  if not child then return nil end

  for _, tree in pairs(child:trees()) do
    local node = tree:root():named_descendant_for_range(0, col, 0, col)

    while node do
      local type = node:type()

      if type == 'inline_link' then
        for part in node:iter_children() do
          if part:type() == 'link_destination' then
            return {
              kind = Renderer.INLINE.link,
              text = Renderer._extract_inline_text(treesitter.node_text(part, line), Renderer.INLINE.link),
            }
          end
        end
      elseif type == 'code_span' then
        return {
          kind = Renderer.INLINE.code,
          text = Renderer._extract_inline_text(treesitter.node_text(node, line), Renderer.INLINE.code),
        }
      end

      node = node:parent()
    end
  end
end

function Renderer:clear(from_row, to_row)
  from_row = from_row or 0
  self.buffer:clear_namespace(Renderer.NAMESPACE, from_row, to_row or -1)

  if from_row == 0 then return end

  local above = from_row - 1

  for _, mark in ipairs(self.buffer:get_extmarks(Renderer.NAMESPACE, { above, 0 }, { above, -1 }, { details = true })) do
    if mark[4].virt_lines and not mark[4].virt_lines_above then self.buffer:del_extmark(Renderer.NAMESPACE, mark[1]) end
  end
end

function Renderer:apply(marks)
  MarkSpec.apply(self.buffer, Renderer.NAMESPACE, marks)
end

function Renderer:source_lines(from_row, to_row, context_row)
  local buffer = self.buffer

  if context_row < from_row - 1 then
    local lines = buffer:get_lines(from_row - 1, to_row)

    if lines[1] and lines[1]:find('^[%s>]*$') then
      table.insert(lines, 1, buffer:get_lines(context_row, context_row + 1)[1] or '')

      return { lines = lines, offset = from_row - 2 }
    end
  end

  return { lines = buffer:get_lines(context_row, to_row), offset = context_row }
end

function Renderer:render(from_row, to_row, context_row, opts)
  if not self.buffer:is_valid() then return end

  to_row = to_row or self.buffer:get_line_count()
  context_row = math.min(context_row or from_row, from_row)
  self:clear(from_row, to_row)

  local rendered = self:source_lines(from_row, to_row, context_row)
  local lines, offset = rendered.lines, rendered.offset
  local marks = self:annotate(lines, offset, from_row, opts)

  if offset ~= context_row then
    for _, mark in ipairs(marks) do
      if mark.row == offset then mark.row = context_row end
    end
  end

  self:apply(marks)
end

return Renderer
