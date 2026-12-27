local text = require('core.text')
local Timer = require('core.Timer')
local Object = require('core.Object')
local MarkSpec = require('ui.MarkSpec')
local object = require('core.utils.object')
local Buffer = require('core.editor.Buffer')
local core_list = require('core.utils.list')
local Renderer = require('ui.markdown.Renderer')
local Block = require('agent_ui.transcript.model.Block')
local settings = require('agent_ui.settings.transcript')
local content = require('agent_ui.transcript.model.content')
local decorators = require('agent_ui.transcript.decorators')
local status_line = require('agent_ui.transcript.status_line')
local Following = require('agent_ui.transcript.view.Following')
local context = require('agent_ui.transcript.decorators.context')
local builtin = require('agent_ui.transcript.model.content.builtin')
local Layout = require('agent_ui.transcript.model.calculators.Layout')
local FoldCalculator = require('agent_ui.transcript.model.calculators.FoldCalculator')

builtin()
require('agent_ui.transcript.model.content.json')
require('agent_ui.transcript.model.content.markdown')
local content_table = require('agent_ui.transcript.model.content.table')

local Document = Object:extend()

Document.NAMESPACE = Buffer.namespace('agent_ui.document')

Document.SPLICE_LINES = 400
Document.TRIM_EXTRA = 1
Document.STATUS_NAMESPACE = Buffer.namespace('agent_ui.document.status')

local documents = setmetatable({}, { __mode = 'v' })

function Document.get_current()
  return documents[Buffer.current_number()]
end

Buffer.set_decoration_provider(Document.NAMESPACE, function(bufnr, top, bottom)
  local document = documents[bufnr]

  if document and not document.scheduled and document:has_pending(top, bottom) then
    document.scheduled = true
    Timer.defer(0, function()
      document.scheduled = false

      if document:decorate_visible() and document.on_decorate then document.on_decorate() end
    end)
  end
end)

function Document:constructor(bufnr)
  return {
    bufnr = bufnr,
    buffer = Buffer(bufnr),
    pending = {},
    waiting_languages = {},
    partial = {},
    deferred = {},
    decorated = {},
    revealed = {},
    settled_lines = {},
    fold_cache = {},
    scheduled = false,
    lines = {},
    blocks = {},
    state = { running = false, frame = 1 },
    renderer = Renderer(bufnr, {
      hidden_labels = { output = true, terminal = true, split = true, diff = true, edit = true },
      code_hl = { output = 'UiToolOutput', terminal = 'UiTerminal', split = false },
      defer_callouts = true,
    }),
  }
end

function Document:_merge(state, update)
  for key, value in pairs(update or {}) do
    state[key] = value
  end

  return state
end

function Document:_build_decoration_context()
  local state = self.state

  return {
    running = state.running,
    frame = state.frame,
    waiting = state.waiting,
    active = state.active,
    fleet = state.fleet,
    plan_open = state.plan_open,
    width = self.width,
    revealed = self.revealed,
    now = Timer.now(),
  }
end

function Document:text_width()
  local width

  for _, window in ipairs(self.buffer:get_windows()) do
    local text_width = window:get_text_width()

    width = width and math.min(width, text_width) or text_width
  end

  return width
end

Document.COMMAND_LANG = { [Block.CATEGORY.execute] = 'bash' }

function Document:_add_link_marks(marks, block)
  local resolve = self.renderer.resolve

  for _, link in ipairs(block.links or {}) do
    local row = block.start + link.row - 1
    local decoration = resolve and resolve(Renderer.INLINE.link, link.target)

    if decoration then
      MarkSpec.add(marks, row, link.col, { virt_text = { decoration.icon }, virt_text_pos = 'inline' })
    end

    MarkSpec.add(marks, row, link.col, {
      end_col = link.end_col,
      hl_group = 'UiMarkdownLink',
      priority = Renderer.LINK_PRIORITY,
    })
  end

  return marks
end

function Document:visible_ranges(extra)
  local ranges = {}
  local screens = settings:get('margin_screens') + (extra or 0)

  for _, window in ipairs(self.buffer:get_windows()) do
    local visible = window:get_visible_range()
    local top, bottom = visible.top, visible.bottom
    local margin = window:get_height() * screens

    ranges[#ranges + 1] = { math.max(top - margin, 0), bottom + margin }
  end

  return ranges
end

function Document:_is_in_ranges(block, ranges)
  for _, range in ipairs(ranges) do
    if block.finish > range[1] and block.start < range[2] then return true end
  end

  return false
end

function Document:_apply_decorations(block, ctx, conceal_from, lang)
  local decorate_ctx = ctx or self:_build_decoration_context()
  local saved_conceal = decorate_ctx.conceal_from

  decorate_ctx.conceal_from = conceal_from

  local marks = decorators.decorate(block, decorate_ctx)
  local extra = content.decorate(block, decorate_ctx)

  decorate_ctx.conceal_from = saved_conceal

  if extra then core_list.extend(marks, extra) end

  local treesitter = content.option(block, 'treesitter')

  if treesitter then core_list.extend(marks, Renderer.content(block, treesitter)) end

  local table_spec = content.option(block, 'table')

  if table_spec then core_list.extend(marks, content_table.render(block, table_spec, decorate_ctx)) end

  self:_add_link_marks(marks, block)

  if lang then Renderer.code(marks, block.argument, lang, block.start, #block.lines[1] - #block.argument) end

  if conceal_from then
    self.buffer:clear_namespace(Document.NAMESPACE, block.start, block.start + 1)
    if block.start + conceal_from - 1 < block.finish then
      self.buffer:clear_namespace(Document.NAMESPACE, block.start + conceal_from - 1, block.finish)
    end
  else
    self.buffer:clear_namespace(Document.NAMESPACE, block.start, block.finish)
  end

  MarkSpec.apply(self.buffer, Document.NAMESPACE, marks)

  if block.index then self.decorated[block.index] = true end
end

function Document:_get_command_language(block)
  if block.kind == Block.KIND.tool and block.argument then return Document.COMMAND_LANG[block.category] end
end

function Document:_refresh_commands(lang)
  self.waiting_languages[lang] = nil
  if not self.buffer:is_valid() then return end

  local ctx, ranges = self:_build_decoration_context(), self:visible_ranges()
  for i, block in ipairs(self.blocks) do
    local command = self:_get_command_language(block) == lang
    if command and not self.pending[i] and self:_is_in_ranges(block, ranges) then
      self:_apply_decorations(block, ctx, nil, lang)
    end
  end
end

function Document:_decorate(block, ctx, conceal_from)
  local lang = self:_get_command_language(block)
  if lang and not self.waiting_languages[lang] then
    if Renderer.ready(lang, function()
      self:_refresh_commands(lang)
    end) then
      return self:_apply_decorations(block, ctx, conceal_from, lang)
    end
    self.waiting_languages[lang] = true
  end
  self:_apply_decorations(block, ctx, conceal_from)
end

function Document:redecorate_kind(kind)
  if not self.buffer:is_valid() then return end

  local ctx = self:_build_decoration_context()

  for _, block in ipairs(self.blocks) do
    if block.kind == kind then self:_decorate(block, ctx) end
  end
end

function Document:_is_live(block)
  return block.live or context.live_tool(block, self.state)
end

function Document:reset()
  self.lines = self.buffer:is_valid() and self.buffer:get_lines() or {}
  self.blocks = {}
  self.pending = {}
  self.partial = {}
  self.deferred = {}
  self.decorated = {}
  self.settled_lines = {}
  self.fold_cache = {}
end

function Document:clear()
  if self.buffer:is_valid() then
    self.buffer:clear_namespace(Document.NAMESPACE)
    self.buffer:clear_namespace(Renderer.NAMESPACE)
    self.buffer:clear_namespace(Document.STATUS_NAMESPACE)
  end

  self:reset()
end

function Document:attach()
  documents[self.bufnr] = self
  return self
end

function Document:stale()
  return self.changedtick ~= self.buffer:get_changedtick()
end

function Document:fold_level(row)
  return FoldCalculator.level(self.blocks, row)
end

function Document:block_at(row)
  return Layout.block_at(self.blocks, row)
end

function Document:toggle_reveal(block)
  if not block or block.kind ~= Block.KIND.thought or not block.first_event then return false end

  local key = block.first_event
  local open = not self.revealed[key]

  self.revealed[key] = open or nil
  self.pending[block.index], self.partial[block.index], self.deferred[block.index] = nil, nil, nil

  if self.buffer:is_valid() then
    if open then
      self.renderer:render(block.start, block.finish, nil, { live = self:_is_live(block) })
    else
      self.renderer:clear(block.start, block.finish)
      self.renderer:render(block.start, block.start + 1)
    end

    self:_decorate(block)
  end

  return open
end

function Document:_has_cursor_or_anchor_below(row)
  for _, window in ipairs(self.buffer:get_windows()) do
    if window:get_cursor()[1] > row + 1 then return true end
  end

  return #self.buffer:get_extmarks(Following.ANCHOR, { row, 0 }, -1, { limit = 1 }) > 0
end

function Document.edits(old, new, offset, splice)
  if not splice and #old + #new < Document.SPLICE_LINES then
    return { { lines = new, from = offset, to = offset + #old } }
  end

  local out = {}
  local hunks = text.hunks(old, new)

  for h = #hunks, 1, -1 do
    local old_start, old_count, new_start, new_count = unpack(hunks[h])
    local from = offset + (old_count == 0 and old_start or old_start - 1)

    out[#out + 1] = {
      lines = new_count == 0 and {} or core_list.slice(new, new_start, new_start + new_count - 1),
      from = from,
      to = from + old_count,
    }
  end

  return out
end

function Document:_set_lines(lines, from, to, old_lines)
  local buffer = self.buffer
  local modifiable = buffer:get_option('modifiable')

  buffer:set_option('modifiable', true)

  if to then
    buffer:set_lines(lines, from, to)
  else
    local current = old_lines or self.buffer:get_lines(from, -1)

    for _, edit in ipairs(Document.edits(current, lines, from, self:_has_cursor_or_anchor_below(from))) do
      buffer:set_lines(edit.lines, edit.from, edit.to)
    end

    if buffer:get_line_count() ~= from + #lines then buffer:set_lines(lines, from, -1) end
  end

  buffer:set_option('modifiable', modifiable)
  buffer:set_option('modified', false)
end

function Document:folded(block)
  if #block.lines < 2 then return false end

  if block.kind == Block.KIND.thought then return not (block.first_event and self.revealed[block.first_event]) end

  for _, window in ipairs(self.buffer:get_windows()) do
    if not window:fold_closed(block.start + 2) then return false end
  end

  return true
end

function Document:_refresh_styles(blocks)
  if #blocks == 0 then return end

  local ctx = self:_build_decoration_context()

  for _, block in ipairs(blocks) do
    if self.decorated[block.index] then self:_decorate(block, ctx) end
  end
end

function Document.growing(list, i)
  local block = list[i]

  if i ~= #list then return false end
  if content.option(block, 'live') then return block.live == true end

  return Layout.streaming(list, i)
end

function Document:_find_redraw_start(old, list, changed, first)
  local block, previous = list[changed], old[changed]

  if not block then return nil end
  if not previous or previous.start ~= block.start or previous.kind ~= block.kind then
    self.settled_lines[changed] = nil
    return block.start
  end
  if not Document.growing(list, changed) or not Document.growing(old, changed) then
    self.settled_lines[changed] = nil
    return block.start
  end

  local settled = Layout.settled(block.lines, first, self.settled_lines[changed])
  self.settled_lines[changed] = settled
  local row = block.start + settled

  if self.pending[changed] or self.deferred[changed] then row = math.min(row, self.partial[changed] or block.start) end

  return row
end

function Document:redecorate(index)
  local block = self.blocks[index]

  if not block or not self.buffer:is_valid() then return end
  if self.pending[index] or not self.decorated[index] then return end

  self:_decorate(block)
end

function Document:has_pending(top, bottom)
  local first = Layout.block_at(self.blocks, top)

  if not first then return false end

  for i = first.index or 1, #self.blocks do
    local block = self.blocks[i]

    if block.start > bottom then break end
    if block.finish > top and (self.pending[i] or self.deferred[i] or not self.decorated[i]) then return true end
  end

  return false
end

function Document:_clear_decorations(from, to)
  self.buffer:clear_namespace(Document.NAMESPACE, from, to)
  self.buffer:clear_namespace(Renderer.NAMESPACE, from, to)
end

function Document:_trim(ranges)
  local stale = {}

  for i in pairs(self.decorated) do
    local block = self.blocks[i]

    if not block or not self:_is_in_ranges(block, ranges) then stale[#stale + 1] = i end
  end

  if #stale == 0 then return end

  table.sort(stale)

  local from, to
  for _, i in ipairs(stale) do
    local block = self.blocks[i]
    self.decorated[i] = nil

    if from and (not block or block.start ~= to) then
      self:_clear_decorations(from, to)
      from = nil
    end
    if block then
      from = from or block.start
      to = block.finish
    end
  end

  if from then self:_clear_decorations(from, to) end
end

function Document:_has_undecorated_blocks(ranges)
  for _, range in ipairs(ranges) do
    local first = Layout.block_at(self.blocks, range[1])

    for i = first and first.index or 1, #self.blocks do
      local block = self.blocks[i]

      if block.start >= range[2] then break end
      if not self.decorated[i] and block.finish > range[1] then return true end
    end
  end

  return false
end

function Document:_render_group(group)
  if group then self.renderer:render(group.from_row, group.to_row, group.context_row, { live = group.live }) end
end

function Document:_draw(ranges)
  if #ranges == 0 then return false end

  if not next(self.pending) and not next(self.deferred) and not self:_has_undecorated_blocks(ranges) then
    return false
  end

  local group
  local due = {}

  local first, last = #self.blocks + 1, 0
  for _, range in ipairs(ranges) do
    local top = Layout.block_at(self.blocks, range[1])
    local bottom = Layout.block_at(self.blocks, range[2] - 1)
    if top and bottom then
      first = math.min(first, top.index)
      last = math.max(last, bottom.index)
    end
  end

  for i = first, last do
    local block = self.blocks[i]
    local waiting = self.pending[i] or self.deferred[i] or not self.decorated[i]

    if not waiting or not self:_is_in_ranges(block, ranges) then
      self:_render_group(group)
      group = nil
    elseif content.option(block, 'quote') and self:folded(block) then
      self:_render_group(group)
      group = nil

      if self.pending[i] or not self.decorated[i] then
        self.renderer:render(block.start, block.start + 1)
        self.decorated[i] = true
        due[#due + 1] = block
        self.pending[i], self.partial[i], self.deferred[i] = nil, nil, true
      end
    else
      local top = self.partial[i] or block.start

      due[#due + 1] = block
      self.pending[i], self.partial[i], self.deferred[i] = nil, nil, nil

      if content.mode(block) == 'raw' then
        self:_render_group(group)
        group = nil
      elseif group and group.to_row == block.start then
        group.to_row = block.finish
        group.live = group.live or Document.growing(self.blocks, i)
      else
        self:_render_group(group)
        group = {
          from_row = top,
          to_row = block.finish,
          context_row = content.option(block, 'quote') and block.start or top,
          live = Document.growing(self.blocks, i),
        }
      end
    end
  end

  self:_render_group(group)

  local ctx = self:_build_decoration_context()

  for _, block in ipairs(due) do
    self:_decorate(block, ctx)
  end

  return #due > 0
end

function Document:decorate_visible()
  if not self.buffer:is_valid() then return end

  self:_trim(self:visible_ranges(Document.TRIM_EXTRA))

  return self:_draw(self:visible_ranges())
end

function Document:resize()
  local width = self:text_width()

  if not width or width == self.width then return end

  self.width = width

  for i in ipairs(self.blocks) do
    self.pending[i] = true
  end

  self.partial = {}
  self.deferred = {}

  self:decorate_visible()
end

function Document:refresh_status()
  local buffer = self.buffer
  local shown = self.status
  local lines = status_line.lines(self.state, Timer.now())

  if not lines then
    buffer:clear_namespace(Document.STATUS_NAMESPACE)
    self.status = nil

    return
  end

  local last = math.max(buffer:get_line_count() - 1, 0)

  if not shown then buffer:clear_namespace(Document.STATUS_NAMESPACE) end

  if
    shown
    and buffer:get_extmark_row(Document.STATUS_NAMESPACE, shown.id) == last
    and object.deep_equal(shown.lines, lines)
  then
    return
  end

  local id = buffer:set_extmark(Document.STATUS_NAMESPACE, last, 0, { id = shown and shown.id, virt_lines = lines })

  self.status = id and { id = id, lines = lines } or nil
end

function Document:write(list, state, opts)
  if not self.buffer:is_valid() then return end

  self:_merge(self.state, state)

  local width = self:text_width()
  local resized = width ~= nil and width ~= self.width

  if resized then self.width = width end

  self.touched = nil

  local old = self.blocks
  local changed = Layout.first_changed(old, list)
  local keep = (changed or #list + 1) - 1

  for i = 1, keep do
    list[i].start, list[i].finish = old[i].start, old[i].finish
  end

  local pending, partial, deferred, restyle = {}, {}, {}, {}

  for i = 1, keep do
    local same = list[i] == old[i] or Layout.signature(list[i]) == Layout.signature(old[i])

    if resized then
      pending[i] = true
    elseif self.pending[i] then
      pending[i], partial[i] = true, self.partial[i]
    else
      if self.deferred[i] then deferred[i] = true end
      if self.decorated[i] and (not same or self:_is_live(list[i])) then restyle[#restyle + 1] = list[i] end
    end
  end

  self.blocks = list

  for i, block in ipairs(list) do
    block.index = i
  end

  local thought_conceal

  if changed then
    self.fold_cache = {}

    local from = keep > 0 and list[keep].finish or 0
    local tail = Layout.place(list, changed, from)
    local old_len = #self.lines - from
    local new_len = #tail
    local first

    for j = 1, math.max(new_len, old_len) do
      if self.lines[from + j] ~= tail[j] then
        first = j
        break
      end
    end

    if first then
      local tail_same = 0
      local max_same = math.min(old_len - first + 1, new_len - first + 1)

      while tail_same < max_same and self.lines[from + old_len - tail_same] == tail[new_len - tail_same] do
        tail_same = tail_same + 1
      end

      local had_lines = from + old_len > 0
      local row = from + first - 1
      local old_end = from + old_len - tail_same
      local new_end = new_len - tail_same
      local new_slice = first <= new_end and core_list.slice(tail, first, new_end) or {}
      local direct = had_lines
        and ((old_end - row <= 1 and #new_slice <= 1) or (tail_same == 0 and old_end == row and row == from + old_len))
      local old_slice

      if had_lines and not direct then old_slice = core_list.slice(self.lines, row + 1, old_end) end

      for j = first, math.max(new_len, old_len) do
        self.lines[from + j] = tail[j]
      end

      if not had_lines then
        self:_set_lines(tail, 0, -1)
      elseif direct then
        self:_set_lines(new_slice, row, old_end)
      elseif tail_same == 0 then
        self:_set_lines(new_slice, row, nil, old_slice)
      else
        local buffer = self.buffer
        local modifiable = buffer:get_option('modifiable')

        buffer:set_option('modifiable', true)

        for _, edit in ipairs(Document.edits(old_slice, new_slice, row, self:_has_cursor_or_anchor_below(row))) do
          buffer:set_lines(edit.lines, edit.from, edit.to)
        end

        if buffer:get_line_count() ~= #self.lines then buffer:set_lines(tail, from, -1) end

        buffer:set_option('modifiable', modifiable)
        buffer:set_option('modified', false)
      end
    end

    self.touched = first and { from = from + first - 1, to = #self.lines - 1 } or nil

    local growing_thought = not resized
      and changed == #list
      and old[changed] ~= nil
      and list[changed].kind == Block.KIND.thought
      and old[changed].kind == Block.KIND.thought
      and old[changed].start == list[changed].start
      and #list[changed].lines >= #old[changed].lines
      and self.decorated[changed]
      and not self.pending[changed]
      and self:folded(list[changed])

    if growing_thought then
      thought_conceal = math.max(2, first or (#old[changed].lines + 1))
      deferred[changed] = true

      for i in pairs(self.decorated) do
        if i > changed then self.decorated[i] = nil end
      end

      if old[changed].finish < list[changed].finish then
        self.buffer:clear_namespace(Document.NAMESPACE, old[changed].finish, -1)
      end
    else
      local settled = not resized and first and self:_find_redraw_start(old, list, changed, first) or from

      self.buffer:clear_namespace(Document.NAMESPACE, from, -1)
      self.renderer:clear(settled)

      for i in pairs(self.decorated) do
        if i >= changed then self.decorated[i] = nil end
      end

      for i in pairs(self.settled_lines) do
        if i > changed then self.settled_lines[i] = nil end
      end

      if settled > from then partial[changed] = settled end

      for i = changed, #list do
        pending[i] = true
      end
    end
  end

  self.changedtick = self.buffer:get_changedtick()
  self.pending = pending
  self.partial = partial
  self.deferred = deferred

  if thought_conceal then self:_decorate(list[changed], self:_build_decoration_context(), thought_conceal) end
  if not (opts and opts.defer_draw) then self:_draw(self:visible_ranges()) end

  self:_refresh_styles(restyle)
  self:refresh_status()
end

function Document:tick(state)
  if not self.buffer:is_valid() then return end

  self:_merge(self.state, state)

  local ctx = self:_build_decoration_context()

  for i in pairs(self.decorated) do
    local block = self.blocks[i]
    if block and self:_is_live(block) then
      local conceal_from = block.kind == Block.KIND.thought and self:folded(block) and (#block.lines + 1) or nil

      self:_decorate(block, ctx, conceal_from)
    end
  end

  self:refresh_status()
end

return Document
