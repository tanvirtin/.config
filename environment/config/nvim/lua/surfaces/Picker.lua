local lazy = require('core.lazy')

local event = require('core.event')
local str = require('core.utils.str')
local object = require('core.utils.object')
local Timer = require('core.Timer')
local Window = require('core.editor.Window')
local keymap = require('core.editor.keymap')
local console = require('core.console')
local SearchFilter = require('core.SearchFilter')
local Surface = require('surfaces.Surface')
local surfaces = lazy('surfaces')
local list = require('core.utils.list')
local glyph = require('ui.design.glyph')
local LayoutSpec = require('ui.layout.LayoutSpec')
local LayoutBounds = require('ui.layout.LayoutBounds')
local Pane = require('ui.pact.Pane')
local pact = require('ui.pact')
local compact = require('compact')
local sources = require('sources')
local schema = require('core.schema')

local Picker = Surface:extend()

local HOW = schema.literal({ 'edit', 'split', 'vsplit', 'tab' })

local LIVE_DELAY_MS = 120
local QUERY_HOLD_MS = 300

Picker.PAGE_SIZE = 200

function Picker:constructor(opts)
  local instance = Surface.constructor(self, { kind = 'picker', title = opts.title or opts.source, owner = opts.owner })

  instance._opts = opts
  instance._items = {}
  instance._entries = {}
  instance._positions = {}
  instance._filter = SearchFilter()
  instance._cancel = nil
  instance._delay = nil
  instance._collect_id = 0
  instance._origin = nil
  instance._mounted = false
  instance._forced_gen = 0
  instance._forced_query = nil
  instance._prompt = (instance.title or '') .. ' > '
  instance._search = {
    elements = {},
    state = { query = '', filtered_items = {}, selected_index = 1, visible_count = 0 },
  }

  return instance
end

local HINTS = {
  { '<CR>', 'open' },
  { '<C-v>/<C-s>/<C-t>', 'split/tab' },
  { '<C-q>', 'to list' },
  { '<C-n>/<C-p>', 'move' },
  { '<Esc>', 'close' },
}

function Picker.footer(hints)
  local entries = {}
  for index, hint in ipairs(hints) do
    entries[#entries + 1] = {
      id = tostring(index),
      has_gap = index > 1,
      shortcut = tostring(hint[1]),
      label = ' ' .. tostring(hint[2]),
    }
  end

  local projected, err = pact.render('hint_bar', 'HintBar', {
    initial_ports = {
      bar = {
        model = {
          id = 'picker-footer',
          gap_text = '  ',
          trailing_space = true,
          hints = entries,
        },
      },
    },
  })
  if err then error(err) end

  return pact.build_chunks(projected.plan)[1]
end

function Picker._flatten_line(text)
  return text and (tostring(text):gsub('[\r\n]+', ' ')) or nil
end

function Picker._format_entry(item)
  return {
    label = Picker._flatten_line(item.label) or compact.path(item.path),
    description = Picker._flatten_line(item.description),
    icon = item.icon,
    icon_hl = item.icon_hl,
    value = item,
  }
end

function Picker._build_label_segments(label, ranges)
  local segments, cursor = {}, 0

  for _, range in ipairs(ranges or {}) do
    local from, to = range[1], range[2]
    if from > cursor then
      segments[#segments + 1] =
        { id = tostring(#segments + 1), text = label:sub(cursor + 1, from), has_hl = false, hl = '' }
    end
    if to > from and from >= cursor then
      segments[#segments + 1] =
        { id = tostring(#segments + 1), text = label:sub(from + 1, to), has_hl = true, hl = 'UiMatch' }
      cursor = to
    end
  end

  if cursor < #label then
    segments[#segments + 1] = { id = tostring(#segments + 1), text = label:sub(cursor + 1), has_hl = false, hl = '' }
  end
  if #segments == 0 then segments[1] = { id = '1', text = '', has_hl = false, hl = '' } end

  return segments
end

function Picker:_build_results_model()
  local state = self._search.state
  local items = state.filtered_items
  local visible_count = math.min(state.visible_count or #items, #items)
  local positions = self._positions or {}
  local rows = {}

  for i = 1, visible_count do
    local item = items[i]
    local label = item.label or ''
    rows[i] = {
      id = tostring(i),
      has_icon = item.icon ~= nil and item.icon ~= '',
      icon = item.icon or '',
      icon_hl = item.icon_hl or 'UiAccent',
      label_segments = Picker._build_label_segments(label, positions[i]),
      has_description = item.description ~= nil and item.description ~= '',
      description = item.description or '',
    }
  end

  local has_more = visible_count < #items

  return {
    id = tostring(self.id or 'picker-results'),
    rows = rows,
    has_more = has_more,
    more_text = has_more and string.format('... %d more', #items - visible_count) or '',
  }
end

function Picker:_render_results()
  local elements = self._search.elements
  local list_pane = elements.list
  local input_pane = elements.input

  if not list_pane or not list_pane:is_valid() then return end

  local state = self._search.state
  local items = state.filtered_items
  local max_height = self._opts.max_height or 20
  local visible_count = math.min(state.visible_count or #items, #items)

  list_pane:clear_extmark_highlights()
  list_pane:clear_extmark_texts()

  if #items == 0 then
    local source = self._opts.source and sources.get(self._opts.source)
    local placeholder = (source and source.live) and 'Type to search…' or 'No matches'

    list_pane:set_lines({ '' })
    list_pane:set_height(1)
    list_pane:place_extmark_text({ text = ' ' .. placeholder, hl = 'UiMuted', row = 0, col = 0 })
  else
    local projected, err = pact.render('search_results', 'SearchResults', {
      initial_ports = { results = { model = self:_build_results_model() } },
    })
    if err then error(err) end

    local lines = projected.plan.lines

    list_pane:set_lines(lines)

    for _, mark in ipairs(pact.build_extmarks(projected.plan)) do
      list_pane:place_extmark_highlight(mark)
    end

    list_pane:set_height(math.min(max_height, math.max(1, #lines)))

    local selected = state.selected_index
    if selected >= 1 and selected <= visible_count then list_pane:set_cursor({ selected, 0 }) end
  end

  if input_pane and input_pane:is_valid() then
    input_pane:clear_extmark_texts()
    input_pane:place_extmark_text({
      text = tostring(#self._entries),
      hl = 'UiMuted',
      row = 0,
      col = 0,
      pos = 'right_align',
    })
  end
end

function Picker:_filter_entries()
  local state = self._search.state
  local matches = self._filter:match(self._entries, state.query)
  local filtered = matches.items or {}

  self._positions = matches.positions or {}
  state.filtered_items = filtered
  state.selected_index = 1
  state.visible_count = math.min(Picker.PAGE_SIZE, #filtered)
  self:_render_results()
end

function Picker:_show(items, live)
  self._items = items
  self._entries = object.map(Picker._format_entry, items)

  if not self._mounted then return end

  local state = self._search.state

  if live then
    self._positions = {}
    state.filtered_items = self._entries
    state.selected_index = 1
    state.visible_count = math.min(Picker.PAGE_SIZE, #self._entries)
    self:_render_results()
  else
    local selected = state.selected_index
    self:_filter_entries()
    local count = #state.filtered_items
    if count > 0 and selected > 1 then
      state.selected_index = math.min(selected, count)
      self:_render_results()
    end
  end
end

function Picker:_is_current_collect(collect_id)
  return self._collect_id == collect_id and self.state ~= 'closed'
end

function Picker:_collect(query)
  self._collect_id = self._collect_id + 1
  local collect_id = self._collect_id

  if self._cancel then
    local cancel = self._cancel
    self._cancel = nil
    pcall(cancel)
  end

  local items, scheduled = {}, false
  local source = sources.get(self._opts.source)

  if not source then return console.notify_now('Picker: unknown source ' .. tostring(self._opts.source), 'warn') end

  self:set_state('loading')
  self._cancel = source.collect(source.live and query or '', self._opts.source_opts or {}, function(batch)
    if not self:_is_current_collect(collect_id) then return end

    list.extend(items, batch)

    if scheduled then return end

    scheduled = true
    Timer.defer(30, function()
      scheduled = false
      if not self:_is_current_collect(collect_id) then return end

      self:_show(items, source.live)
    end)
  end, function(err)
    if not self:_is_current_collect(collect_id) then return end

    self._cancel = nil
    self:_show(items, source.live)
    if self.state == 'loading' then self:set_state('ready') end
    if err then console.notify_now(self.title .. ': ' .. err, 'warn') end
  end)
end

function Picker:_apply_filter()
  local state = self._search.state
  local query = state.query

  if self._forced_query and query == '' then
    query = self._forced_query
    state.query = query
  end

  local source = self._opts.source and sources.get(self._opts.source)

  if source and source.live then
    if self._delay then self._delay:after(LIVE_DELAY_MS, function()
      self:_collect(query)
    end) end
    return
  end

  self:_filter_entries()
end

function Picker:hints()
  if self._opts.hints then return self._opts.hints end

  local hints = object.deep_copy(HINTS)

  for _, action in ipairs(self._opts.actions or {}) do
    table.insert(hints, #hints, { action.key, action.desc })
  end

  return hints
end

function Picker:selected()
  local state = self._search.state
  local selected = state.filtered_items[state.selected_index]

  return selected and selected.value
end

function Picker:_unmount_search()
  if not self._mounted then return end

  self._mounted = false

  local input = self._search.elements.input
  if input then input:stop_insert() end
end

function Picker:close()
  self._collect_id = self._collect_id + 1
  if self._delay then self._delay:close() end
  self._delay = nil
  if self._cancel then
    local cancel = self._cancel
    self._cancel = nil
    pcall(cancel)
  end

  self:_unmount_search()
  Surface.close(self)
end

function Picker:_choose(how)
  local item = self:selected()
  local origin = self._origin

  self._chosen = item
  self:close()
  if item then self:set_state('chosen') end

  if not item then return end

  Timer.schedule(function()
    self:emit('select', item, how)

    if self._opts.on_select then
      self._opts.on_select(item, how)
    else
      surfaces.jump(item, how, origin)
    end
  end)
end

function Picker:_send_to_list()
  local items = object.map(function(e)
    return e.value
  end, self._search.state.filtered_items or {})

  self:close()

  Timer.schedule(function()
    surfaces.list({ title = self.title, items = items, owner = self.owner })
  end)
end

function Picker:_write_query(query)
  local input = self._search.elements.input

  if not (input and input:is_valid()) then return end

  input:set_lines({ self._prompt .. query })
  input:set_cursor({ 1, #self._prompt + #query })
end

function Picker:_restore_forced_query()
  local forced = self._forced_query
  local input = self._search.elements.input

  if not forced or forced == '' or not (input and input:is_valid()) then return end

  local line = (input:get_lines() or {})[1] or ''
  local query = str.starts_with(line, self._prompt) and line:sub(#self._prompt + 1) or nil

  if query == forced then return end

  self:_write_query(forced)

  if self._search.state.query ~= forced then
    self._search.state.query = forced
    self:_apply_filter()
  end
end

function Picker:_set_query(query)
  query = query:gsub('[\r\n]+', ' ')

  self._search.state.query = query
  self._forced_gen = self._forced_gen + 1
  self._forced_query = query ~= '' and query or nil

  local gen = self._forced_gen
  local input = self._search.elements.input

  if input and input:is_valid() then
    self:_write_query(query)
    input:start_insert()
  end

  self:_apply_filter()

  if not self._forced_query then return end

  Timer.defer(QUERY_HOLD_MS, function()
    if self._forced_gen ~= gen or not self._mounted or not self._forced_query then return end

    self:_restore_forced_query()

    if self._search.state.query ~= self._forced_query then
      self._search.state.query = self._forced_query
      self:_apply_filter()
    end
  end)
end

function Picker:_move(direction)
  local state = self._search.state
  local items = state.filtered_items
  if #items == 0 then return end

  local visible_count = math.min(state.visible_count or #items, #items)
  if visible_count == 0 then return end

  local index = state.selected_index

  if direction == 'down' then
    index = index + 1
    if index > visible_count then
      if visible_count < #items then
        state.visible_count = math.min(visible_count + Picker.PAGE_SIZE, #items)
        state.selected_index = index
        self:_render_results()
        return
      end
      index = 1
    end
  elseif direction == 'up' then
    index = index - 1
    if index < 1 then index = visible_count end
  end

  state.selected_index = index
  self:_render_results()
end

function Picker:_bind_input()
  local input = self._search.elements.input
  local prompt = self._prompt

  input:attach_to_changes({
    on_lines = event.async(function()
      event.await()

      if not self._mounted or not input:is_valid() then return end

      local line = (input:get_lines() or {})[1] or ''

      if not str.starts_with(line, prompt) then
        if self._forced_query then
          self:_restore_forced_query()
        else
          input:set_lines({ prompt })
          input:set_cursor({ 1, #prompt })
        end
        return
      end

      local query = line:sub(#prompt + 1)
      local forced = self._forced_query

      if forced and query ~= forced then
        if query == '' then
          self:_restore_forced_query()
          return
        end
        self._forced_query = nil
      end

      if query ~= self._search.state.query then
        self._search.state.query = query
        self:_apply_filter()
      end
    end),
  })

  for _, key in ipairs({ '<C-n>', '<Down>' }) do
    input:set_keymap('i', key, function()
      self:_move('down')
    end, 'Move down')
  end
  for _, key in ipairs({ '<C-p>', '<Up>' }) do
    input:set_keymap('i', key, function()
      self:_move('up')
    end, 'Move up')
  end
  input:set_keymap('i', '<CR>', function()
    self:_choose('edit')
  end, 'Select item')
  for _, key in ipairs({ '<Esc>', '<C-c>' }) do
    input:set_keymap('i', key, function()
      self:close()
    end, 'Close')
    input:set_keymap('n', key, function()
      self:close()
    end, 'Close')
  end
  input:set_keymap('n', 'q', function()
    self:close()
  end, 'Close')

  if not self._opts.on_select then
    for key, how in pairs({ ['<C-v>'] = 'vsplit', ['<C-s>'] = 'split', ['<C-t>'] = 'tab' }) do
      input:set_keymap('i', key, function()
        self:_choose(how)
      end, 'Open in ' .. how)
    end

    input:set_keymap('i', '<C-q>', function()
      self:_send_to_list()
    end, 'Send matches to a list')
  end

  for _, action in ipairs(self._opts.actions or {}) do
    for _, mode in ipairs({ 'i', 'n' }) do
      input:set_keymap(mode, action.key, function()
        action.run(self:selected(), self)
      end, action.desc)
    end
  end
end

function Picker:open()
  local source = self._opts.source and sources.get(self._opts.source)
  local live = source and source.live

  self._delay = Timer()
  self._origin = Window.get_current().win_id
  self._items = self._opts.items or {}
  self._entries = object.map(Picker._format_entry, self._items)

  local winhl = 'Normal:UiNormal,FloatBorder:UiBorder'
  local list_winhl = winhl .. ',CursorLine:UiSelected'
  local input_pane = Pane({
    buf_options = { modifiable = true, buflisted = false, bufhidden = 'wipe' },
    win_options = { cursorline = false, number = false, relativenumber = false, wrap = false, winhl = winhl },
    win_plot = {
      focusable = true,
      border = { '', '', '', glyph.BOX.vertical, '', '', '', glyph.BOX.vertical },
    },
  })
  local list_pane = Pane({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = { cursorline = true, number = false, relativenumber = false, wrap = false, winhl = list_winhl },
    win_plot = {
      focusable = false,
      border = {
        glyph.GRID.middle[1],
        glyph.BOX.horizontal,
        glyph.GRID.middle[3],
        glyph.BOX.vertical,
        glyph.BOX.bottom_right,
        glyph.BOX.horizontal,
        glyph.BOX.bottom_left,
        glyph.BOX.vertical,
      },
    },
  })

  self._search.elements = { input = input_pane, list = list_pane }

  local width = self._opts.width or '60vw'
  width = LayoutBounds.convert_dimension(width) or width

  local layout = LayoutSpec.absolute(
    LayoutSpec.vertical({
      LayoutSpec.view(input_pane, { height = 1, zindex = 51 }),
      LayoutSpec.view(list_pane, { flex = 1, zindex = 50 }),
    }),
    {
      anchor = LayoutSpec.Anchor.TOP_CENTER,
      width = width,
      height = 1 + (self._opts.max_height or 20),
    }
  )

  self._view = Pane.open_group(layout, {
    mode = 'popup',
    before_destroy = function()
      self:_unmount_search()
    end,
    on_destroy = function()
      self:close()
    end,
  })
  self._mounted = true

  input_pane:set_buf_var('completion', false)
  input_pane:set_lines({ self._prompt })
  input_pane:set_cursor({ 1, #self._prompt })
  list_pane:set_footer(Picker.footer(self:hints()))

  self:_bind_input()
  self:_apply_filter()

  input_pane:focus()
  input_pane:start_insert()

  self:set_state('ready')

  if source and not live then self:_collect('') end
  if self._opts.query and self._opts.query ~= '' then keymap.type_text(self._opts.query) end

  return self
end

Picker.COMMANDS = {
  query = {
    summary = 'Type a query: the list filters, or a live source (grep) searches.',
    params = { { name = 'text', type = schema.str() } },
    run = function(self, args)
      self:_set_query(args.text)
    end,
  },
  move = {
    summary = 'Move the selection down (or up) count times.',
    params = {
      { name = 'direction', type = schema.literal({ 'down', 'up' }), optional = true },
      { name = 'count', type = schema.int(), optional = true },
    },
    run = function(self, args)
      for _ = 1, math.max(args.count or 1, 1) do
        self:_move(args.direction or 'down')
      end
    end,
  },
  select = {
    summary = 'Choose the selected item, as <CR> does (how: edit, split, vsplit, tab).',
    params = { { name = 'how', type = HOW, optional = true } },
    run = function(self, args)
      self:_choose(args.how or 'edit')
    end,
  },
}

function Picker:has_window(win)
  if not self._mounted then return false end

  for _, element in pairs(self._search.elements) do
    if element:is_valid() and element:get_window().win_id == win then return true end
  end

  return false
end

function Picker:set_items(items)
  self._opts.items = items
  self:_show(items, false)
end

function Picker:chosen()
  return self._chosen
end

function Picker:snapshot(budget)
  local state = self._search.state
  local matches = state.filtered_items or {}
  local selected = state.filtered_items[state.selected_index]
  local lines = {
    string.format(
      '%s: picker "%s" [%s], query "%s", %d of %d items',
      self.id,
      self.title,
      self.state,
      state.query or '',
      #matches,
      #self._items
    ),
  }

  if self._chosen then
    lines[#lines + 1] = 'chosen: ' .. (self._chosen.label or compact.path(self._chosen.path))
    return table.concat(lines, '\n')
  end

  if selected then lines[#lines + 1] = 'selected: ' .. selected.label end

  local labels = object.map(function(e)
    return { label = e.label }
  end, matches)

  lines[#lines + 1] = compact.rows(labels, { 'label' }, { budget = budget or compact.BUDGET }):gsub('^label\n?', '')

  return table.concat(lines, '\n')
end

return Picker
