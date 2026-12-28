local lazy = require('core.lazy')

local object = require('core.utils.object')
local Timer = require('core.Timer')
local Window = require('core.editor.Window')
local keymap = require('core.editor.keymap')
local console = require('core.console')
local Surface = require('surfaces.Surface')
local surfaces = lazy('surfaces')
local list = require('core.utils.list')
local SearchComponent = require('ui.components.SearchComponent')
local pact_render = require('ui.pact.render')
local hint_bar = require('ui.pact.gen.hint_bar')
local compact = require('compact')
local sources = require('sources')

local schema = require('core.schema')

local Picker = Surface:extend()

local HOW = schema.literal({ 'edit', 'split', 'vsplit', 'tab' })

local LIVE_DELAY_MS = 120

Picker.PAGE_SIZE = 200

function Picker:constructor(opts)
  local instance = Surface.constructor(self, { kind = 'picker', title = opts.title or opts.source, owner = opts.owner })

  instance._opts = opts
  instance._items = {}
  instance._cancel = nil
  instance._delay = nil
  instance._collect_id = 0
  instance._origin = nil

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

  local projected, err = pact_render.build_view(hint_bar.HintBar, {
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

  return pact_render.build_chunks(projected.plan)[1]
end

function Picker._flatten_line(text)
  return text and (tostring(text):gsub('[\r\n]+', ' ')) or nil
end

function Picker._format_entry(item)
  return {
    label = Picker._flatten_line(item.label) or compact.path(item.path),
    description = Picker._flatten_line(item.description),
    value = item,
  }
end

function Picker:_show(items, live)
  self._items = items

  if not (self._search and self._search:is_mounted()) then return end

  if live then
    self._search:set_items(object.map(Picker._format_entry, items))
  else
    self._search:update_items(object.map(Picker._format_entry, items))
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

function Picker:hints()
  if self._opts.hints then return self._opts.hints end

  local hints = object.deep_copy(HINTS)

  for _, action in ipairs(self._opts.actions or {}) do
    table.insert(hints, #hints, { action.key, action.desc })
  end

  return hints
end

function Picker:selected()
  local selected = self._search and self._search:get_selected_item()

  return selected and selected.value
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

  Surface.close(self)
end

function Picker:_choose(how)
  local selected = self._search and self._search:get_selected_item()
  local item = selected and selected.value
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
  end, self._search and self._search.state.filtered_items or {})

  self:close()

  Timer.schedule(function()
    surfaces.list({ title = self.title, items = items, owner = self.owner })
  end)
end

function Picker:open()
  local source = self._opts.source and sources.get(self._opts.source)
  local live = source and source.live
  local delay = Timer()

  self._delay = delay

  self._origin = Window.get_current().win_id
  self._search = SearchComponent({
    prompt = (self.title or '') .. ' > ',
    items = self._opts.items and object.map(Picker._format_entry, self._opts.items) or {},
    width = self._opts.width,
    max_height = self._opts.max_height,
    page_size = Picker.PAGE_SIZE,
    footer = Picker.footer(self:hints()),
    placeholder = live and 'Type to search…' or 'No matches',
    on_select = function()
      self:_choose('edit')
    end,
    on_close = function()
      self:close()
    end,
    on_search_async = live and function(query)
      delay:after(LIVE_DELAY_MS, function()
        self:_collect(query)
      end)
    end or nil,
  })

  self:_render_view({ component = self._search, mode = 'popup' })

  if not self._opts.on_select then
    for key, how in pairs({ ['<C-v>'] = 'vsplit', ['<C-s>'] = 'split', ['<C-t>'] = 'tab' }) do
      self._search:set_keymap('i', key, function()
        self:_choose(how)
      end, 'Open in ' .. how)
    end

    self._search:set_keymap('i', '<C-q>', function()
      self:_send_to_list()
    end, 'Send matches to a list')
  end

  for _, action in ipairs(self._opts.actions or {}) do
    for _, mode in ipairs({ 'i', 'n' }) do
      self._search:set_keymap(mode, action.key, function()
        action.run(self:selected(), self)
      end, action.desc)
    end
  end

  if self._opts.items then self._items = self._opts.items end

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
      self._search:set_query(args.text)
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
        self._search:move(args.direction or 'down')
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
  if not self._search or not self._search:is_mounted() then return false end

  for _, element in pairs(self._search.elements) do
    if element:get_window().win_id == win then return true end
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
  local search = self._search
  local state = search and search.state or {}
  local matches = state.filtered_items or {}
  local selected = search and search:get_selected_item()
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
