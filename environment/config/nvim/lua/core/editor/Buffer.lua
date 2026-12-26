local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local event = lazy('core.event')
local object = lazy('core.utils.object')
local Extmark = lazy('core.editor.Extmark')
local Window = lazy('core.editor.Window')
local Object = lazy('core.Object')
local keymap = lazy('core.editor.keymap')
local renderer = lazy('core.editor.renderer')

local Buffer = Object:extend()

function Buffer:constructor(bufnr)
  if bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end

  return {
    bufnr = bufnr,
    _modifiable = nil,
    on_render = function() end,
    _is_attached_to_screen = false,
  }
end

function Buffer:is_valid()
  local bufnr = self.bufnr
  return vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr)
end

function Buffer:get_option(key)
  return vim.api.nvim_get_option_value(key, { buf = self.bufnr })
end

function Buffer:set_option(key, value)
  local ok = pcall(vim.api.nvim_set_option_value, key, value, { buf = self.bufnr })
  if ok and key == 'modifiable' then self._modifiable = value end
  return self
end

function Buffer:break_undo()
  self:set_option('undolevels', self:get_option('undolevels'))

  return self
end

function Buffer:call(callback)
  vim.api.nvim_buf_call(self.bufnr, callback)
  return self
end

function Buffer:attach_to_changes(opts)
  vim.api.nvim_buf_attach(self.bufnr, false, opts)
  return self
end

function Buffer:attach_to_renderer(on_render)
  self.on_render = on_render or function() end

  if not self._is_attached_to_screen then
    renderer.attach(self)
    self._is_attached_to_screen = true
    event.buffer_on(self, 'BufWipeout', function()
      renderer.detach(self)
      self._is_attached_to_screen = false
    end)
  end

  return self
end

function Buffer:detach_from_renderer()
  renderer.detach(self)
  self._is_attached_to_screen = false
  return self
end

function Buffer:on(event_type, callback)
  event.buffer_on(self, event_type, callback)
  return self
end

function Buffer:render(top, bot)
  self.on_render(top, bot)
  return self
end

function Buffer:get_name()
  return vim.api.nvim_buf_get_name(self.bufnr)
end

function Buffer:set_name(name)
  vim.api.nvim_buf_set_name(self.bufnr, name)
  return self
end

function Buffer:_get_extmark(kind)
  local key = '_' .. kind .. '_extmark'
  local mark = self[key]
  if not mark then
    mark = Extmark(self.bufnr, kind)
    self[key] = mark
  end
  return mark
end

function Buffer:place_extmark_text(opts)
  return self:_get_extmark('text'):text(opts)
end

function Buffer:place_extmark_sign(opts)
  return self:_get_extmark('sign'):sign(opts)
end

function Buffer:place_extmark_lnum(opts)
  return self:_get_extmark('lnum'):lnum(opts)
end

function Buffer:place_extmark_highlight(opts)
  return self:_get_extmark('highlight'):highlight(opts)
end

function Buffer:place_extmark_virt_lines(opts)
  return self:_get_extmark('virt_lines'):virt_lines(opts)
end

function Buffer:clear_extmark_texts()
  if not self:is_valid() then return self end
  self:_get_extmark('text'):clear()
  self:_get_extmark('virt_lines'):clear()
  return self
end

function Buffer:clear_extmark_lnums()
  if not self:is_valid() then return self end
  self:_get_extmark('lnum'):clear()
  return self
end

function Buffer:clear_extmark_signs()
  if not self:is_valid() then return self end
  self:_get_extmark('sign'):clear()
  return self
end

function Buffer:clear_extmark_highlights(from, to)
  if not self:is_valid() then return self end
  self:_get_extmark('highlight'):clear(from, to)
  return self
end

function Buffer:clear_extmarks()
  self:clear_extmark_texts()
  self:clear_extmark_lnums()
  self:clear_extmark_signs()
  self:clear_extmark_highlights()

  return self
end

function Buffer:create(listed, scratch)
  listed = listed == nil and false or listed
  scratch = scratch == nil and true or scratch
  local bufnr = vim.api.nvim_create_buf(listed, scratch)

  self.bufnr = bufnr
  self._text_extmark, self._virt_lines_extmark, self._lnum_extmark = nil, nil, nil
  self._sign_extmark, self._highlight_extmark = nil, nil
  self._is_attached_to_screen = false
  self._modifiable = nil

  return self
end

function Buffer.namespace(name)
  return vim.api.nvim_create_namespace(name)
end

function Buffer.set_decoration_provider(namespace, on_win)
  vim.api.nvim_set_decoration_provider(namespace, {
    on_win = function(_, _, bufnr, top, bottom)
      on_win(bufnr, top, bottom)
      return false
    end,
  })
end

function Buffer:get_mark(name)
  return vim.api.nvim_buf_get_mark(self.bufnr, name)
end

function Buffer.current()
  return Buffer(vim.api.nvim_get_current_buf())
end

function Buffer.current_number()
  return vim.api.nvim_get_current_buf()
end

function Buffer.exists(bufnr)
  return type(bufnr) == 'number' and vim.api.nvim_buf_is_valid(bufnr)
end

function Buffer.get_all()
  return vim.tbl_map(Buffer, vim.api.nvim_list_bufs())
end

function Buffer:get_windows()
  return vim.tbl_map(Window, vim.fn.win_findbuf(self.bufnr))
end

function Buffer:is_loaded()
  return self:is_valid() and vim.api.nvim_buf_is_loaded(self.bufnr)
end

function Buffer:get_changedtick()
  return vim.api.nvim_buf_get_changedtick(self.bufnr)
end

function Buffer:_guard_checktime(attempt)
  if not Buffer.exists(self.bufnr) then return self end

  local ok, err = pcall(vim.cmd.checktime, self.bufnr)

  if ok then return self end

  local message = tostring(err)

  if not message:find('E565', 1, true) and not message:find('Not allowed to change text', 1, true) then
    error(err, 0)
  end

  local retries = (attempt or 0) + 1
  if retries > 20 then return self end

  vim.defer_fn(function()
    self:_guard_checktime(retries)
  end, math.min(10 * 2 ^ (retries - 1), 100))

  return self
end

function Buffer:checktime()
  return self:_guard_checktime(0)
end

function Buffer:set_extmark(namespace, row, col, opts)
  local ok, id = pcall(vim.api.nvim_buf_set_extmark, self.bufnr, namespace, row, col, opts)
  return ok and id or nil
end

function Buffer:get_extmarks(namespace, from, to, opts)
  return vim.api.nvim_buf_get_extmarks(self.bufnr, namespace, from or 0, to or -1, opts or {})
end

function Buffer:get_extmark_row(namespace, id)
  local ok, mark = pcall(vim.api.nvim_buf_get_extmark_by_id, self.bufnr, namespace, id, {})

  return ok and mark[1] or nil
end

function Buffer:del_extmark(namespace, id)
  local ok, err = pcall(vim.api.nvim_buf_del_extmark, self.bufnr, namespace, id)
  if not ok then return false, err end
  return true
end

function Buffer:clear_namespace(namespace, from, to)
  if self:is_valid() then vim.api.nvim_buf_clear_namespace(self.bufnr, namespace, from or 0, to or -1) end
  return self
end

function Buffer:save()
  self:call(function()
    vim.cmd('update')
  end)

  return self
end

function Buffer:node_at(row, col)
  return vim.treesitter.get_node({ bufnr = self.bufnr, pos = { row, col } })
end

function Buffer:syntax_root()
  local ok, parser = pcall(vim.treesitter.get_parser, self.bufnr, nil, { error = false })

  if not ok or not parser then return nil end

  local tree = parser:parse()[1]

  return tree and tree:root() or nil
end

function Buffer:write()
  self:call(function()
    vim.cmd('silent write ++p')
  end)

  return self
end

function Buffer:load()
  vim.fn.bufload(self.bufnr)

  return self
end

function Buffer:is_listed()
  return self:get_option('buflisted')
end

function Buffer:set_listed(listed)
  vim.api.nvim_set_option_value('buflisted', listed, { buf = self.bufnr })

  return self
end

function Buffer:replace_lines(top, bot, lines)
  vim.api.nvim_buf_set_lines(self.bufnr, top, bot, false, lines)

  return self
end

function Buffer:delete(opts)
  opts = opts or {}
  opts = object.extend({ force = true }, opts)
  vim.api.nvim_buf_delete(self.bufnr, opts)

  return self
end

function Buffer:get_lines(top, bot)
  top = top or 0
  bot = bot or -1

  return vim.api.nvim_buf_get_lines(self.bufnr, top, bot, false)
end

function Buffer:set_lines(lines, top, bot)
  top = top or 0
  bot = bot or -1
  local bufnr = self.bufnr

  local modifiable = self._modifiable
  if modifiable == nil then
    local ok_mod, value = pcall(vim.api.nvim_get_option_value, 'modifiable', { buf = bufnr })
    if not ok_mod then return self end
    modifiable = value
    self._modifiable = modifiable
  end

  if modifiable then
    pcall(vim.api.nvim_buf_set_lines, bufnr, top, bot, false, lines)
    return self
  end

  vim.api.nvim_set_option_value('modifiable', true, { buf = bufnr })
  local ok, err = pcall(vim.api.nvim_buf_set_lines, bufnr, top, bot, false, lines)
  pcall(vim.api.nvim_set_option_value, 'modifiable', false, { buf = bufnr })
  if not ok then error(err, 0) end

  return self
end

function Buffer:append(lines)
  local line_count = vim.api.nvim_buf_line_count(self.bufnr)
  return self:set_lines(lines, line_count, line_count)
end

function Buffer:set_text(row, col, text, end_row, end_col)
  local bufnr = self.bufnr
  end_row = end_row or row
  end_col = end_col or col

  local modifiable = self._modifiable
  if modifiable == nil then
    local ok_mod, value = pcall(vim.api.nvim_get_option_value, 'modifiable', { buf = bufnr })
    if not ok_mod then return self end
    modifiable = value
    self._modifiable = modifiable
  end

  if modifiable then
    pcall(vim.api.nvim_buf_set_text, bufnr, row, col, end_row, end_col, { text })
    return self
  end

  vim.api.nvim_set_option_value('modifiable', true, { buf = bufnr })
  local ok, err = pcall(vim.api.nvim_buf_set_text, bufnr, row, col, end_row, end_col, { text })
  pcall(vim.api.nvim_set_option_value, 'modifiable', false, { buf = bufnr })
  if not ok then error(err, 0) end

  return self
end

function Buffer:assign_options(options)
  local bufnr = self.bufnr

  for key, value in pairs(options) do
    local ok = pcall(vim.api.nvim_set_option_value, key, value, { buf = bufnr })
    if ok and key == 'modifiable' then self._modifiable = value end
  end

  return self
end

function Buffer:get_line_count()
  return vim.api.nvim_buf_line_count(self.bufnr)
end

function Buffer:is_modified()
  return self:get_option('modified')
end

function Buffer:get_filetype()
  return fs.detect_filetype(self:get_name())
end

function Buffer:set_keymap(opts, callback)
  keymap.buffer_set(self, opts, callback)
  return self
end

function Buffer:set_var(name, value)
  vim.api.nvim_buf_set_var(self.bufnr, name, value)
  return self
end

return Buffer
