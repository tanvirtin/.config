local lazy = require('core.lazy')
local glyph = require('ui.design.glyph')

local fences = lazy('core.fences')
local Window = lazy('core.editor.Window')
local Buffer = lazy('core.editor.Buffer')
local settings = lazy('agent_ui.settings')
local Block = require('agent_ui.transcript.model.Block')

local hints = {}

hints.NAMESPACE = Buffer.namespace('agent_ui.hints')

hints.SEPARATOR = glyph.SEPARATOR

hints.EDITING = {
  [Block.CATEGORY.edit] = true,
  [Block.CATEGORY.delete] = true,
  [Block.CATEGORY.move] = true,
}

function hints._join_hints(keys, pairs_)
  local parts = {}

  for _, entry in ipairs(pairs_) do
    local lhs = keys[entry[1]]

    if lhs then parts[#parts + 1] = lhs .. ' ' .. entry[2] end
  end

  return #parts > 0 and table.concat(parts, hints.SEPARATOR) or nil
end

function hints.text(block, keys, in_code)
  if not block then return nil end

  if block.kind == Block.KIND.diff then
    return hints._join_hints(keys, { { 'diff', 'diff' }, { 'open', 'open' }, { 'revert', 'revert' } })
  end

  if block.kind == Block.KIND.tool then
    if hints.EDITING[block.category] then
      return hints._join_hints(
        keys,
        { { 'diff', 'diff' }, { 'open', 'open' }, { 'git_diff', 'git diff' }, { 'revert', 'revert' } }
      )
    end

    if block.category == Block.CATEGORY.read then
      return hints._join_hints(keys, { { 'open', 'open' }, { 'git_diff', 'git diff' } })
    end

    return nil
  end

  if block.kind == Block.KIND.message then
    if in_code then
      return hints._join_hints(keys, { { 'apply', 'apply' }, { 'insert', 'insert' }, { 'yank', 'yank' } })
    end

    return hints._join_hints(keys, { { 'yank', 'yank' }, { 'fork', 'fork' } })
  end

  if block.kind == Block.KIND.prompt then return hints._join_hints(keys, { { 'fork', 'fork' } }) end

  return nil
end

function hints.in_code(block, row)
  if block.kind ~= Block.KIND.message then return false end

  return fences.fenced_at(block.lines, row - block.start + 1) ~= nil
end

local shown_cache = setmetatable({}, { __mode = 'k' })

function hints.clear(view)
  shown_cache[view] = nil
  view.buffer:clear_namespace(hints.NAMESPACE, 0, -1)
end

function hints.show(view)
  if not settings.transcript:get('hints') then
    if shown_cache[view] then hints.clear(view) end
    return false
  end

  local window = Window.get_current()

  if window:get_buffer().bufnr ~= view.bufnr then
    if shown_cache[view] then hints.clear(view) end
    return false
  end

  local row = window:get_cursor()[1] - 1
  local cached = shown_cache[view]
  local tick = view.document.changedtick

  if cached and cached.row == row and cached.tick == tick then return cached.text ~= nil end

  local block = view.document:block_at(row)
  local text = block and hints.text(block, settings.keymaps:get('transcript'), hints.in_code(block, row))
  local start = block and block.start or nil

  if cached and cached.start == start and cached.text == text and cached.tick == tick then
    cached.row = row
    return text ~= nil
  end

  view.buffer:clear_namespace(hints.NAMESPACE, 0, -1)

  if not text then
    shown_cache[view] = { row = row, start = nil, text = nil, tick = tick }
    return false
  end

  view.buffer:set_extmark(hints.NAMESPACE, start, 0, {
    virt_text = { { '  ' .. text, 'UiMuted' } },
    virt_text_pos = 'eol',
    hl_mode = 'combine',
  })
  shown_cache[view] = { row = row, start = start, text = text, tick = tick }

  return true
end

return hints
