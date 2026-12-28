local pact = require('ui.pact')
local lazy = require('core.lazy')
local list = lazy('core.utils.list')
local glyph = require('ui.design.glyph')

local fences = lazy('core.fences')
local core_text = lazy('core.text')
local Fold = lazy('core.editor.Fold')
local Object = require('core.Object')
local theme = lazy('agent_ui.transcript.theme')
local Block = require('agent_ui.transcript.model.Block')
local Document = require('agent_ui.transcript.view.Document')
local fold_summary = require('agent_ui.transcript.model.fold_summary')
local Layout = require('agent_ui.transcript.model.calculators.Layout')

local FoldText = Object:extend()

FoldText.SUMMED = { tool = 'tool', message = 'reply' }

FoldText.MANY = { tool = 'tools', reply = 'replies' }

function FoldText:constructor(document)
  return { document = document }
end

function FoldText:_children_in(first, last)
  local blocks = self.document.blocks
  local start = blocks[1] and blocks[1].finish ~= nil and Layout.block_at(blocks, first) or nil
  local counts = {}

  for index = start and start.index or 1, #blocks do
    local block = blocks[index]

    if block.start >= last then break end

    if block.start >= first then
      if not block.depth then return nil end

      local noun = FoldText.SUMMED[block.kind]

      if noun then counts[noun] = (counts[noun] or 0) + 1 end
    end
  end

  local parts = {}

  for _, noun in ipairs({ 'tool', 'reply' }) do
    local n = counts[noun]

    if n then parts[#parts + 1] = core_text.plural(n, noun, FoldText.MANY[noun]) end
  end

  return #parts > 0 and glyph.join(parts) or nil
end

function FoldText:_rails(row, last)
  local document = self.document
  local block = document:block_at(row)
  local depth = block and (block.depth or 0) + (row > block.start and 1 or 0) or 0

  if depth == 0 then return '  ' end

  local tail = document:block_at(last)
  local closes = tail and tail.last_child and last >= tail.start + #tail.lines and row == block.start

  return string.rep(theme.GUTTER, depth - 1) .. (closes and theme.BRANCH_END or theme.GUTTER)
end

function FoldText:_line_summary(first, last)
  local block = self.document:block_at(first - 1)

  local lines = list.slice(self.document.lines, first, last)
  local count = core_text.plural(#lines, 'more line')
  if block and block.kind == Block.KIND.tool and first == block.start + 2 then
    local spans = fences.fences(lines).spans
    local span = spans[1]

    if span and span[1] == 1 and span[2] == #lines then count = core_text.plural(#lines - 2, 'output line') end
  end

  return fold_summary.text(
    count,
    lines,
    block ~= nil and block.status == Block.STATUS.failed,
    block ~= nil and block.category == Block.CATEGORY.execute
  )
end

FoldText.FLEET_MARKS = {
  working = glyph.STATUS.running,
  starting = glyph.STATUS.running,
  queued = glyph.STATUS.running,
  waiting = glyph.STATUS.attention,
  done = glyph.STATUS.done,
  failed = glyph.STATUS.failed,
  cancelled = glyph.STATUS.failed,
}

function FoldText:_fleet(first)
  local block = self.document:block_at(first - 1)

  if not (block and block.kind == Block.KIND.fleet) then return nil end

  local snapshot = self.document.state and self.document.state.fleet or {}
  local parts = {}

  for _, member in ipairs(block.members or {}) do
    local live = snapshot[member.key]

    parts[#parts + 1] = member.key .. ' ' .. (live and FoldText.FLEET_MARKS[live.state] or glyph.DOT)
  end

  return glyph.join(parts)
end

function FoldText._render_line(model)
  local projected, err = pact.render('transcript_blocks', 'FoldLine', {
    initial_ports = {
      fold = {
        model = model,
      },
    },
  })
  if err then error(err) end

  return pact.build_chunks(projected.plan)[1]
end

function FoldText:text(first, last)
  local fleet = self:_fleet(first)

  if fleet then
    return FoldText._render_line({
      id = 'fold-fleet:' .. first .. ':' .. last,
      kind = 'fleet',
      rails = self:_rails(first - 1, last - 1),
      more_glyph = glyph.STATUS.more,
      summary = fleet,
    })
  end

  local cache = self.document.fold_cache
  local key = first .. ':' .. last

  if cache and cache[key] then return cache[key] end

  local children = self:_children_in(first - 1, last)
  local out = FoldText._render_line({
    id = 'fold:' .. key,
    kind = 'summary',
    rails = self:_rails(first - 1, last - 1),
    more_glyph = glyph.STATUS.more,
    summary = children or self:_line_summary(first, last),
  })

  if cache then cache[key] = out end

  return out
end

function FoldText.get_level()
  local document = Document.get_current()
  return document and document:fold_level(Fold.lnum() - 1) or '0'
end

function FoldText.get_text()
  local range = Fold.range()
  local document = Document.get_current()
  if document then return FoldText(document):text(range.first, range.last) end

  return FoldText._render_line({
    id = 'fold-fallback:' .. range.first .. ':' .. range.last,
    kind = 'summary',
    rails = '  ',
    more_glyph = glyph.STATUS.more,
    summary = core_text.plural(range.last - range.first + 1, 'more line'),
  })
end

return FoldText
