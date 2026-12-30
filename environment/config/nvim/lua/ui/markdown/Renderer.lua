local markdown = require('std.markdown')
local blocks = require('hosts.nvim.markdown')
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

Renderer.QUERY = treesitter.parse_query(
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

Renderer._extract_inline_text = blocks.extract_inline_text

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

Renderer.reaches = markdown.reaches
Renderer.closers = markdown.closers
Renderer.complete = markdown.complete
Renderer.clamp = markdown.clamp

Renderer.annotate = blocks.annotate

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

Renderer.inline_at = blocks.inline_at
Renderer.clear = blocks.clear
Renderer.apply = blocks.apply
Renderer.source_lines = markdown.source_lines
Renderer.render = markdown.render

return Renderer
