local lazy = require('core.lazy')

local Window = require('core.editor.Window')
local Surface = require('surfaces.Surface')
local surfaces = lazy('surfaces')
local list = require('core.utils.list')
local pact = require('ui.pact')
local compact = require('compact')
local schema = require('core.schema')

local List = Surface:extend()

function List:constructor(opts)
  local instance = Surface.constructor(self, { kind = 'list', title = opts.title or 'List', owner = opts.owner })

  instance._items = list.extend({}, opts.items or {})
  instance._height = opts.height
  instance._rows = {}
  instance._lnums = {}
  instance._handle = nil
  instance._pending_how = 'edit'

  return instance
end

function List:_build_model()
  local entries = {}
  local current

  for index, item in ipairs(self._items) do
    local key = item.path or '[No Name]'
    local show_header = key ~= current
    if show_header then current = key end

    entries[#entries + 1] = {
      id = tostring(index),
      item_index = index,
      show_header = show_header,
      header = show_header and compact.path(item.path) or '',
      where = string.format('  %4s', item.line or ''),
      body = '  ' .. compact.line(item.text or '', 200),
    }
  end

  return {
    id = tostring(self.id or 'list'),
    heading = string.format('%s (%d)', self.title, #self._items),
    entries = entries,
  }
end

function List:_build_rows(plan)
  local rows, lnums = {}, {}

  for _, hit in ipairs(plan.hits) do
    local index = tonumber(hit.key)
    if index and self._items[index] then
      local lnum = hit.row_start + 1
      rows[lnum] = self._items[index]
      lnums[index] = lnum
    end
  end

  self._rows, self._lnums = rows, lnums

  return { rows = rows, lnums = lnums }
end

function List:_open(item, how)
  self:emit('select', item, how)
  surfaces.jump(item, how, self._origin)
end

function List:render()
  local projected, err = pact.render('location_list', 'LocationList', {
    initial_ports = { list_port = { model = self:_build_model() } },
    on_intent = function(envelope)
      if envelope.intent == 'open_item' then
        local item = self._items[envelope.args[1]]
        if item then self:_open(item, self._pending_how or 'edit') end
      end
    end,
  })
  if err then error(err) end

  local plan = projected.plan
  local indexed = self:_build_rows(plan)

  return {
    lines = plan.lines,
    highlights = pact.build_highlights(plan),
    rows = indexed.rows,
    lnums = indexed.lnums,
  }
end

function List:_refresh()
  if self._handle and self._handle:is_valid() then
    self._handle.ports.list_port:push('model', self:_build_model())
    self:_build_rows(self._handle.plan)
    return self._handle.plan.lines
  end

  return self:render().lines
end

function List:_index(index)
  local item = self._items[index]

  if not item then error(string.format('no item %d (the list has %d)', index, #self._items), 0) end

  return item
end

function List:item_at(lnum)
  return self._rows[lnum]
end

function List:_open_current(how)
  self._pending_how = how
  if not (self._handle and self._handle:dispatch('open')) then
    local item = self:item_at(self._body:get_lnum())
    if item then self:_open(item, how) end
  end
end

function List:open()
  self._origin = Window.get_current().win_id

  local handle, err = pact.mount('location_list', 'LocationList', {
    filetype = 'surface_list',
    initial_ports = { list_port = { model = self:_build_model() } },
    window = {
      mode = 'split',
      height = self._height,
      max_height = 15,
    },
    on_intent = function(envelope)
      if envelope.intent == 'open_item' then
        local item = self._items[envelope.args[1]]
        if item then self:_open(item, self._pending_how or 'edit') end
      end
    end,
    keys = {
      ['<CR>'] = {
        function()
          self:_open_current('edit')
        end,
        desc = 'Open',
      },
      ['<2-LeftMouse>'] = {
        function()
          self:_open_current('edit')
        end,
        desc = 'Open',
      },
      ['<C-v>'] = {
        function()
          self:_open_current('vsplit')
        end,
        desc = 'Open in a vertical split',
      },
      q = {
        function()
          self:close()
        end,
        desc = 'Close',
      },
    },
    on_close = function()
      self:close()
    end,
  })
  if err then error(err) end

  self._handle = handle
  self._view = handle
  self._body = handle
  self:_build_rows(handle.plan)

  for lnum = 1, #handle.plan.lines do
    if self._rows[lnum] then
      handle:set_lnum(lnum)
      break
    end
  end

  self:set_state('ready')

  return self
end

local LOCATION = schema.model({
  { name = 'path', type = schema.str() },
  { name = 'line', type = schema.int(), optional = true },
  { name = 'col', type = schema.int(), optional = true },
  { name = 'text', type = schema.str(), optional = true },
})

List.LOCATION = LOCATION

List.COMMANDS = {
  cursor = {
    summary = 'Put the cursor on item index (1-based, in the order shown), to point the user at it.',
    params = { { name = 'index', type = schema.int() } },
    run = function(self, args)
      self:_index(args.index)
      self._body:set_lnum(self._lnums[args.index])
    end,
  },
  open = {
    summary = 'Open item index (default: the one under the cursor) in the window above (how: edit, split, vsplit, tab).',
    params = {
      { name = 'index', type = schema.int(), optional = true },
      { name = 'how', type = schema.literal({ 'edit', 'split', 'vsplit', 'tab' }), optional = true },
    },
    run = function(self, args)
      local item = args.index and self:_index(args.index) or self:item_at(self._body:get_lnum())

      if item then self:_open(item, args.how or 'edit') end
    end,
  },
  add = {
    summary = 'Add locations to the list, to build it up as results arrive.',
    params = { { name = 'items', type = schema.list(LOCATION) } },
    run = function(self, args)
      list.extend(self._items, args.items)
      self:_refresh()
    end,
  },
}

function List:snapshot(budget)
  local selected = self._body and self._body:is_valid() and self:item_at(self._body:get_lnum())
  local head = string.format('%s: list "%s" [%s]', self.id, self.title, self.state)

  if selected then
    head = head .. string.format(', cursor on %s:%d', compact.path(selected.path), selected.line or 0)
  end

  return head .. '\n' .. compact.locations(self._items, { budget = budget }).text
end

return List
