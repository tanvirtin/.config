local lazy = require('core.lazy')

local Object = lazy('core.Object')
local Buffer = lazy('core.editor.Buffer')
local object = lazy('core.utils.object')
local assertion = lazy('core.testing.assertion')

local Window = Object:extend()

function Window.get_current()
  return Window(vim.api.nvim_get_current_win())
end

function Window.find(win_id)
  if type(win_id) ~= 'number' or not vim.api.nvim_win_is_valid(win_id) then return nil end

  return Window(win_id)
end

function Window.set_current(win_id)
  vim.api.nvim_set_current_win(win_id)
end

function Window.tab_with(buffer)
  vim.cmd('tab sbuffer ' .. buffer.bufnr)
  return Window(0)
end

function Window.tab_edit(path)
  vim.cmd('tabnew ' .. vim.fn.fnameescape(path))
  return Window(vim.api.nvim_get_current_win())
end

function Window.redraw_bars()
  vim.cmd('redrawstatus!')
end

function Window.screen_height()
  return vim.o.lines
end

Window.OPEN = { edit = 'edit', split = 'split', vsplit = 'vsplit', tab = 'tabedit' }

function Window.open_path(path, how)
  vim.cmd((Window.OPEN[how or 'edit'] or 'edit') .. ' ' .. vim.fn.fnameescape(path))

  return Window.get_current()
end

function Window.screen_width()
  return vim.o.columns
end

function Window.command_rows()
  return vim.o.cmdheight
end

function Window.split_rows()
  local status = vim.o.laststatus

  if status == 0 then return 0 end
  if status ~= 1 then return 1 end

  local tiled = 0

  for _, win_id in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win_id).relative == '' then tiled = tiled + 1 end
  end

  return tiled == 1 and 2 or 1
end

function Window.list()
  return vim.tbl_map(Window, vim.api.nvim_list_wins())
end

function Window.list_tab()
  return vim.tbl_map(Window, vim.api.nvim_tabpage_list_wins(0))
end

function Window.new_tab()
  vim.cmd('tabnew')

  return Window.get_current()
end

function Window.split(command)
  vim.cmd(command)

  return Window.get_current()
end

function Window:get_screen_line()
  return vim.fn.winline()
end

function Window.split_top()
  vim.cmd('topleft split')
  return Window(vim.api.nvim_get_current_win())
end

function Window.drawn()
  return vim.g.statusline_winid
end

function Window.current_tab()
  return vim.api.nvim_get_current_tabpage()
end

function Window:get_tab()
  return vim.api.nvim_win_get_tabpage(self.win_id)
end

function Window:call(callback)
  pcall(vim.api.nvim_win_call, self.win_id, callback)
  return self
end

function Window:is_valid()
  return vim.api.nvim_win_is_valid(self.win_id)
end

function Window:focus()
  vim.api.nvim_set_current_win(self.win_id)
  return self
end

function Window:get_position()
  return vim.api.nvim_win_get_position(self.win_id)
end

function Window:get_width()
  return vim.api.nvim_win_get_width(self.win_id)
end

function Window:set_cursor(cursor)
  return self:call(function()
    pcall(vim.api.nvim_win_set_cursor, self.win_id, cursor)
  end)
end

function Window:neighbour(direction)
  local win_id

  self:call(function()
    win_id = vim.fn.win_getid(vim.fn.winnr(direction))
  end)

  return win_id and win_id ~= 0 and win_id ~= self.win_id and Window(win_id) or nil
end

function Window:is_below(window)
  if not (self:is_valid() and window:is_valid()) then return false end

  local above = self:neighbour('k')

  return above ~= nil
    and above.win_id == window.win_id
    and self:get_position()[2] == window:get_position()[2]
    and self:get_width() == window:get_width()
end

function Window:place_below(window, height)
  pcall(vim.api.nvim_win_set_config, self.win_id, { split = 'below', win = window.win_id, height = height })

  return self
end

function Window:reset_options(names)
  return self:call(function()
    vim.cmd('setlocal ' .. table.concat(
      vim.tbl_map(function(name)
        return name .. '<'
      end, names),
      ' '
    ))
  end)
end

function Window:get_buffer()
  return Buffer(vim.api.nvim_win_get_buf(self.win_id))
end

function Window:select_lines(top, bottom)
  return self:call(function()
    if vim.api.nvim_get_mode().mode:match('^[vV\22]') then vim.cmd('normal! \27') end

    vim.cmd(string.format('normal! %dGV%dG', top, bottom))
  end)
end

function Window:normal(keys)
  return self:call(function()
    vim.cmd('normal! ' .. keys)
  end)
end

function Window:push_jump()
  return self:call(function()
    vim.cmd('normal! m\'')
  end)
end

function Window:jump_to(cursor)
  self:push_jump()

  return self:set_cursor(cursor)
end

function Window:visual_lines()
  if not vim.api.nvim_get_mode().mode:match('^[vV\22]') then return nil end

  local from, to

  self:call(function()
    from, to = vim.fn.line('v'), vim.fn.line('.')
  end)

  return { math.min(from, to), math.max(from, to) }
end

function Window:fold_closed(lnum)
  local closed

  self:call(function()
    closed = vim.fn.foldclosed(lnum)
  end)

  return closed ~= nil and closed ~= -1
end

function Window:set_fold(lnum, closed)
  return self:call(function()
    vim.cmd(string.format('silent! %d%s', lnum, closed and 'foldclose' or 'foldopen'))
  end)
end

function Window:fold_level(lnum)
  local level = 0

  self:call(function()
    level = vim.fn.foldlevel(lnum)
  end)

  return level
end

function Window:split_right(buffer)
  self:focus()
  vim.cmd('vertical rightbelow sbuffer ' .. buffer.bufnr)

  return Window(0)
end

function Window:open_split(buffer, side)
  return Window(vim.api.nvim_open_win(buffer.bufnr, false, { split = side, win = self.win_id }))
end

function Window:is_floating()
  local ok, config = pcall(vim.api.nvim_win_get_config, self.win_id)

  return ok and config.relative ~= ''
end

function Window:get_var(name)
  local ok, value = pcall(vim.api.nvim_win_get_var, self.win_id, name)

  return ok and value or nil
end

function Window:set_var(name, value)
  pcall(vim.api.nvim_win_set_var, self.win_id, name, value)

  return self
end

function Window:diff_this()
  self:call(function()
    vim.cmd('diffthis')
  end)

  return self
end

function Window:constructor(win_id)
  assertion.assert_number(win_id)
  if win_id == 0 then win_id = vim.api.nvim_get_current_win() end
  return { ['$win_id'] = win_id }
end

function Window.open_screen(buffer, config)
  local win_id = vim.api.nvim_get_current_win()
  local window = Window(win_id)

  vim.api.nvim_win_set_buf(win_id, buffer.bufnr)

  if config.win_options then
    for key, value in pairs(config.win_options) do
      pcall(vim.api.nvim_set_option_value, key, value, { scope = 'local', win = win_id })
    end
  end

  if config.width then window:set_width(config.width) end
  if config.height then window:set_height(config.height) end

  return window
end

function Window:open(buffer, opts)
  if not buffer then error('buffer is required') end

  opts = opts or {}
  local mode = opts.mode or 'floating'
  local focus = opts.focus

  opts = object.extend(opts, {})
  opts.mode = nil
  opts.focus = nil

  if mode == 'screen' or mode == 'split' then return Window.open_screen(buffer, opts) end

  local win_id = vim.api.nvim_open_win(buffer.bufnr, focus ~= nil and focus or false, opts)

  return Window(win_id)
end

function Window:get_cursor()
  local ok, cursor = pcall(vim.api.nvim_win_get_cursor, self.win_id)
  if not ok or not cursor then return { 1, 0 } end

  return cursor
end

function Window:move_cursor(row, col)
  vim.api.nvim_win_set_cursor(self.win_id, { row, col })

  return self
end

function Window:get_word()
  local ok, word = pcall(vim.api.nvim_win_call, self.win_id, function()
    return vim.fn.expand('<cword>')
  end)

  return ok and word or ''
end

function Window:get_lnum()
  return self:get_cursor()[1]
end

function Window:get_visible_range()
  return { top = vim.fn.line('w0', self.win_id) - 1, bottom = vim.fn.line('w$', self.win_id) }
end

function Window:get_height()
  return vim.api.nvim_win_get_height(self.win_id)
end

function Window:get_text_height(first, last, start_vcol)
  local opts = { start_row = first, end_row = last }

  if start_vcol ~= nil then opts.start_vcol = start_vcol end

  local ok, height = pcall(vim.api.nvim_win_text_height, self.win_id, opts)

  return ok and height.all or last - first + 1
end

function Window:has_scrolled()
  local scrolled = vim.v.event

  if type(scrolled) ~= 'table' or next(scrolled) == nil then return true end

  return scrolled[tostring(self.win_id)] ~= nil
end

function Window:get_text_width()
  local info = vim.fn.getwininfo(self.win_id)[1]

  return self:get_width() - (info and info.textoff or 0)
end

function Window:set_lnum(lnum)
  local cursor = self:get_cursor()
  return self:set_cursor({ lnum, cursor[2] })
end

function Window:get_option(key)
  local ok, value = pcall(vim.api.nvim_get_option_value, key, { win = self.win_id })
  if ok then return value end
  return nil
end

function Window:set_option(key, value)
  pcall(vim.api.nvim_set_option_value, key, value, { scope = 'local', win = self.win_id })
  return self
end

function Window:set_buffer(buffer)
  vim.api.nvim_win_set_buf(self.win_id, buffer.bufnr)
  return self
end

function Window:set_height(height)
  vim.api.nvim_win_resize(self.win_id, -1, height)
  return self
end

function Window:set_width(width)
  vim.api.nvim_win_resize(self.win_id, width, -1)
  return self
end

function Window:set_config(config)
  config = object.extend(config, {})
  config.focus = nil
  vim.api.nvim_win_set_config(self.win_id, config)
  return self
end

function Window:get_config()
  return vim.api.nvim_win_get_config(self.win_id)
end

function Window.border_sides(border)
  if type(border) == 'string' then
    if border == '' or border == 'none' then return { top = 0, right = 0, bottom = 0, left = 0 } end
    if border == 'shadow' then return { top = 0, right = 1, bottom = 1, left = 0 } end

    return { top = 1, right = 1, bottom = 1, left = 1 }
  end

  if type(border) ~= 'table' or #border == 0 then return { top = 0, right = 0, bottom = 0, left = 0 } end

  local function side(position)
    local item = border[(position - 1) % #border + 1]

    if type(item) == 'table' then item = item[1] end

    return item ~= nil and item ~= '' and 1 or 0
  end

  return { top = side(2), right = side(4), bottom = side(6), left = side(8) }
end

function Window:get_screen_rect()
  local config = self:get_config()
  local top, right, bottom, left = 0, 0, 0, 0

  if config.relative ~= '' then
    local bounds = Window.border_sides(config.border)
    top, right, bottom, left = bounds.top, bounds.right, bounds.bottom, bounds.left
  end

  local position = self:get_position()

  return {
    row = position[1],
    col = position[2],
    width = self:get_width() + left + right,
    height = self:get_height() + top + bottom,
  }
end

function Window:get_zindex()
  local config = self:get_config()

  if config.relative == '' then return 0 end

  return config.zindex or 50
end

function Window:is_visible()
  if not self:is_valid() then return false end

  return self:get_tab() == Window.current_tab() and not self:get_config().hide
end

function Window:assign_options(options)
  for key, value in pairs(options) do
    pcall(vim.api.nvim_set_option_value, key, value, { scope = 'local', win = self.win_id })
  end
  return self
end

function Window:is_shown()
  return self:is_valid() and vim.api.nvim_win_get_tabpage(self.win_id) == vim.api.nvim_get_current_tabpage()
end

function Window:close()
  if not self:is_valid() then return self end

  local win_count = #vim.api.nvim_list_wins()
  if win_count <= 1 then return self end

  pcall(vim.api.nvim_win_close, self.win_id, true)
  return self
end

function Window:is_focused()
  return self.win_id == vim.api.nvim_get_current_win()
end

function Window:is_same(window)
  return self.win_id == window.win_id
end

function Window:scroll_to(placement, offset)
  placement = placement or 'center'
  offset = offset or 0

  local scroll_commands = { top = 'norm! zt', center = 'norm! zz', bottom = 'norm! zb' }

  return self:call(function()
    local cmd = scroll_commands[placement]
    if cmd then vim.cmd(cmd) end
    if offset > 0 then vim.cmd(string.format('norm! %d\25', offset)) end
  end)
end

function Window:get_view()
  local ok, view = pcall(vim.api.nvim_win_call, self.win_id, vim.fn.winsaveview)

  return ok and view or { topline = 1, topfill = 0, lnum = 1, col = 0 }
end

function Window:set_view(view)
  return self:call(function()
    vim.fn.winrestview(view)
  end)
end

function Window:scroll_down(rows)
  if rows < 1 then return self end

  return self:call(function()
    vim.cmd(string.format('norm! %d\5', rows))
  end)
end

function Window:scroll_up(rows)
  if rows < 1 then return self end

  return self:call(function()
    vim.cmd(string.format('norm! %d\25', rows))
  end)
end

function Window:start_insert()
  if not self:is_valid() then return self end

  self:focus()
  vim.cmd('startinsert!')

  return self
end

function Window.stop_insert()
  vim.cmd('stopinsert')
end

function Window.inserting()
  return vim.api.nvim_get_mode().mode:sub(1, 1) == 'i'
end

function Window.completion()
  if vim.fn.pumvisible() == 0 then return nil end

  local info = vim.fn.complete_info({ 'selected', 'items' })

  return { selected = info.items[info.selected + 1], items = info.items }
end

return Window
