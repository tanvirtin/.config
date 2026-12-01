local Window = require('core.editor.Window')
local Buffer = require('core.editor.Buffer')

local eq = assert.are.same

describe('Window:', function()
  local buffer, win

  local function create_test_buffer()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'Line 1', 'Line 2', 'Line 3' })
    return Buffer(buf)
  end

  local default_float_opts = {
    relative = 'editor',
    width = 20,
    height = 10,
    row = 5,
    col = 5,
  }

  before_each(function()
    buffer = create_test_buffer()
  end)

  after_each(function()
    if win and win.win_id and vim.api.nvim_win_is_valid(win.win_id) then win:close() end
    if buffer and buffer.bufnr and vim.api.nvim_buf_is_valid(buffer.bufnr) then
      vim.api.nvim_buf_delete(buffer.bufnr, { force = true })
    end
  end)

  describe('find', function()
    it('should give a Window for a live id', function()
      local current = vim.api.nvim_get_current_win()

      eq(current, Window.find(current).win_id)
    end)

    it('should give nothing for nil, a closed window, or something that is not an id', function()
      vim.cmd('vsplit')

      local closed = vim.api.nvim_get_current_win()

      vim.cmd('close')

      eq(nil, Window.find(nil))
      eq(nil, Window.find(closed))
      eq(nil, Window.find('1000'))
      eq(nil, Window.find(false))
    end)

    it('should treat 0 as the current window, as the constructor does', function()
      eq(vim.api.nvim_get_current_win(), Window.find(0).win_id)
    end)
  end)

  describe('constructor', function()
    it('should create a new Window instance with given win_id', function()
      win = Window(vim.api.nvim_get_current_win())

      assert(win:is(Window))
      assert.are.equal(vim.api.nvim_get_current_win(), win.win_id)
    end)

    it('should use current window if win_id is 0', function()
      local current_win = vim.api.nvim_get_current_win()
      win = Window(0)

      assert.are.equal(current_win, win.win_id)
    end)

    it('should throw an error if win_id is not a number', function()
      assert.has_error(function()
        Window('not a number')
      end)
    end)
  end)

  describe('open', function()
    it('should open a new window with given buffer', function()
      win = Window:open(buffer, default_float_opts)

      assert(win:is(Window))
      assert(vim.api.nvim_win_is_valid(win.win_id))
    end)

    it('should focus the new window if focus option is true', function()
      win = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { focus = true }))

      assert.are.equal(win.win_id, vim.api.nvim_get_current_win())
    end)

    it('should throw an error if buffer is not provided', function()
      assert.has_error(function()
        Window:open()
      end, 'buffer is required')
    end)
  end)

  describe('open_screen', function()
    it('sets window options locally, without changing the global defaults', function()
      local number, cursorline = vim.go.number, vim.go.cursorline

      vim.go.number, vim.go.cursorline = true, true
      vim.cmd('botright 5split')
      win = Window.open_screen(buffer, { win_options = { number = false, cursorline = false } })

      local after_number, after_cursorline = vim.go.number, vim.go.cursorline

      vim.go.number, vim.go.cursorline = number, cursorline

      eq(false, win:get_option('number'))
      eq(true, after_number)
      eq(true, after_cursorline)
    end)
  end)

  describe('get_cursor', function()
    it('should return cursor position', function()
      win = Window:open(buffer, default_float_opts)
      local cursor = win:get_cursor()

      assert.is_table(cursor)
      assert.are.equal(2, #cursor)
    end)

    it('should return {1, 0} if get_cursor fails', function()
      win = Window(-1)

      local cursor = win:get_cursor()
      eq({ 1, 0 }, cursor)
    end)
  end)

  describe('jump_to', function()
    it('records where it left so <C-o> returns', function()
      vim.cmd('enew!')
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c', 'd' })

      local window = Window.get_current()

      window:set_cursor({ 1, 0 })
      window:jump_to({ 4, 0 })
      eq(4, window:get_cursor()[1])

      window:normal('\15')
      eq(1, window:get_cursor()[1])
    end)
  end)

  describe('get_lnum', function()
    it('should return the current line number', function()
      win = Window:open(buffer, default_float_opts)
      win:set_cursor({ 2, 0 })

      assert.are.equal(2, win:get_lnum())
    end)
  end)

  describe('get_position', function()
    it('should return the window position', function()
      win = Window:open(buffer, default_float_opts)
      local position = win:get_position()

      assert.is_table(position)
      assert.are.equal(2, #position)
    end)
  end)

  describe('get_height', function()
    it('should return the window height', function()
      win = Window:open(buffer, default_float_opts)
      local height = win:get_height()

      assert.is_number(height)
      assert.are.equal(default_float_opts.height, height)
    end)
  end)

  describe('get_width', function()
    it('should return the window width', function()
      win = Window:open(buffer, default_float_opts)
      local width = win:get_width()

      assert.is_number(width)
      assert.are.equal(default_float_opts.width, width)
    end)
  end)

  describe('get_text_width', function()
    it('should leave out the columns drawn before the text', function()
      win = Window:open(buffer, default_float_opts)
      win:set_option('number', true)
      win:set_option('numberwidth', 4)

      assert.are.equal(default_float_opts.width - 4, win:get_text_width())
    end)
  end)

  describe('set_cursor', function()
    it('should set cursor position', function()
      win = Window:open(buffer, default_float_opts)
      win:set_cursor({ 2, 0 })
      local cursor = win:get_cursor()

      eq({ 2, 0 }, cursor)
    end)
  end)

  describe('set_lnum', function()
    it('should set the line number while maintaining column position', function()
      win = Window:open(buffer, default_float_opts)
      win:set_cursor({ 1, 2 })
      win:set_lnum(2)

      eq({ 2, 2 }, win:get_cursor())
    end)
  end)

  describe('set_option', function()
    it('should set a window option', function()
      win = Window:open(buffer, default_float_opts)
      win:set_option('wrap', false)

      assert.is_false(vim.api.nvim_get_option_value('wrap', { win = win.win_id }))
    end)
  end)

  describe('set_height', function()
    it('should set the window height', function()
      win = Window:open(buffer, default_float_opts)
      win:set_height(15)

      assert.are.equal(15, win:get_height())
    end)
  end)

  describe('set_width', function()
    it('should set the window width', function()
      win = Window:open(buffer, default_float_opts)
      win:set_width(25)

      assert.are.equal(25, win:get_width())
    end)
  end)

  describe('set_config and get_config', function()
    it('should set and get window configuration', function()
      win = Window:open(buffer, default_float_opts)
      local config = { relative = 'editor', row = 6, col = 11, width = 31, height = 16 }
      win:set_config(config)
      local new_config = win:get_config()

      eq(6, new_config.row)
      eq(11, new_config.col)
      eq(31, new_config.width)
      eq(16, new_config.height)
    end)
  end)

  describe('assign_options', function()
    it('should set multiple window options', function()
      win = Window:open(buffer, default_float_opts)
      win:assign_options({ wrap = false, number = true })

      assert.is_false(vim.api.nvim_get_option_value('wrap', { win = win.win_id }))
      assert.is_true(vim.api.nvim_get_option_value('number', { win = win.win_id }))
    end)
  end)

  describe('is_valid', function()
    it('should return true for valid window', function()
      win = Window:open(buffer, default_float_opts)

      assert.is_true(win:is_valid())
    end)

    it('should return false for invalid window', function()
      win = Window(-1)

      assert.is_false(win:is_valid())
    end)
  end)

  describe('close', function()
    it('should close the window', function()
      win = Window:open(buffer, default_float_opts)
      local win_id = win.win_id
      win:close()

      assert.is_false(vim.api.nvim_win_is_valid(win_id))
    end)
  end)

  describe('is_focused', function()
    it('should return true if window is focused', function()
      win = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { focus = true }))

      assert.is_true(win:is_focused())
    end)

    it('should return false if window is not focused', function()
      win = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { focus = false }))

      assert.is_false(win:is_focused())
    end)
  end)

  describe('focus', function()
    it('should focus the window', function()
      win = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { focus = false }))
      win:focus()

      assert.is_true(win:is_focused())
    end)
  end)

  describe('is_same', function()
    it('should return true for the same window', function()
      win = Window:open(buffer, default_float_opts)
      local win2 = Window(win.win_id)

      assert.is_true(win:is_same(win2))
    end)

    it('should return false for different windows', function()
      win = Window:open(buffer, default_float_opts)
      local buffer2 = create_test_buffer()
      local win2 = Window:open(buffer2, default_float_opts)

      assert.is_false(win:is_same(win2))
    end)
  end)

  describe('scroll_to', function()
    local big_buffer

    before_each(function()
      local lines = {}
      for i = 1, 100 do
        lines[i] = 'Line ' .. i
      end
      big_buffer = Buffer(vim.api.nvim_create_buf(false, true))
      big_buffer:set_lines(lines)
    end)

    after_each(function()
      if big_buffer and big_buffer.bufnr and vim.api.nvim_buf_is_valid(big_buffer.bufnr) then
        vim.api.nvim_buf_delete(big_buffer.bufnr, { force = true })
      end
    end)

    it('should scroll to the center and preserve cursor line', function()
      win = Window:open(big_buffer, vim.tbl_extend('force', default_float_opts, { focus = true }))
      win:set_cursor({ 50, 0 })
      win:scroll_to('center')

      local cursor = win:get_cursor()
      assert.are.equal(50, cursor[1])
    end)

    it('should scroll to the top and preserve cursor line', function()
      win = Window:open(big_buffer, vim.tbl_extend('force', default_float_opts, { focus = true }))
      win:set_cursor({ 50, 0 })
      win:scroll_to('top')

      local cursor = win:get_cursor()
      assert.are.equal(50, cursor[1])
    end)

    it('should scroll to the bottom and preserve cursor line', function()
      win = Window:open(big_buffer, vim.tbl_extend('force', default_float_opts, { focus = true }))
      win:set_cursor({ 50, 0 })
      win:scroll_to('bottom')

      local cursor = win:get_cursor()
      assert.are.equal(50, cursor[1])
    end)
  end)

  describe('call', function()
    it('should execute a callback in the context of the window', function()
      win = Window:open(buffer, default_float_opts)
      local called = false
      win:call(function()
        called = true
        assert.are.equal(win.win_id, vim.api.nvim_get_current_win())
      end)

      assert.is_true(called)
    end)
  end)
  describe('get_visible_range', function()
    it('returns the zero-based top row and the last shown line', function()
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = {}

      for i = 1, 40 do
        lines[i] = tostring(i)
      end

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

      local win_id = vim.api.nvim_open_win(buf, false, default_float_opts)
      local window = Window(win_id)

      eq({ 0, 10 }, { window:get_visible_range() })
      window:close()
    end)
  end)
  describe('get_view and set_view', function()
    it('reads and restores the top line and the filler rows shown above it', function()
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = {}

      for i = 1, 40 do
        lines[i] = tostring(i)
      end

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

      local ns = vim.api.nvim_create_namespace('core.Window_spec.view')

      vim.api.nvim_buf_set_extmark(buf, ns, 20, 0, { virt_lines = { { { 'above' } } }, virt_lines_above = true })

      local window = Window(vim.api.nvim_open_win(buf, false, default_float_opts))

      window:set_view({ topline = 21, topfill = 1, lnum = 22 })

      local view = window:get_view()

      eq({ 21, 1 }, { view.topline, view.topfill })
      window:close()
    end)
  end)
  describe('tabs and folds', function()
    after_each(function()
      vim.cmd('silent! tabonly!')
      vim.cmd('silent! only!')
    end)

    it('opens a path in a new tab and lists the tab\'s windows', function()
      local path = vim.fn.tempname()

      vim.fn.writefile({ 'a' }, path)

      local tabs = #vim.api.nvim_list_tabpages()
      local window = Window.tab_edit(path)

      eq(tabs + 1, #vim.api.nvim_list_tabpages())
      eq(vim.fn.resolve(path), vim.fn.resolve(window:get_buffer():get_name()))
      eq(1, #Window.list_tab())
      assert.is_true(#Window.list() >= 2)
      os.remove(path)
    end)

    it('reads and toggles folds, and runs normal commands in the window', function()
      local window = Window.get_current()

      window:get_buffer():set_lines({ 'a', 'b', 'c', 'd' })
      window:set_option('foldmethod', 'manual')
      vim.cmd('2,3fold')

      eq(true, window:fold_closed(2))
      eq(1, window:fold_level(2))
      window:set_cursor({ 2, 0 })
      window:normal('zo')
      eq(false, window:fold_closed(2))
    end)

    it('splits at the top and resets local options to their global values', function()
      vim.o.signcolumn = 'no'

      local origin = Window.get_current()

      origin:set_option('signcolumn', 'yes')

      local window = Window.split_top()

      window:reset_options({ 'signcolumn' })

      eq(2, #Window.list_tab())
      eq('no', window:get_option('signcolumn'))
    end)
  end)

  describe('select_lines', function()
    it('selects whole lines for an operator, so a text object can be built on it', function()
      vim.cmd('enew!')
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one', 'two', 'three', 'four' })
      vim.keymap.set('o', '<F9>', function()
        Window.get_current():select_lines(2, 3)
      end, { buffer = 0 })

      vim.api.nvim_feedkeys('d' .. vim.keycode('<F9>'), 'x', false)

      eq({ 'one', 'four' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    end)
  end)

  describe('placement', function()
    before_each(function()
      vim.cmd('silent! only!')
    end)

    after_each(function()
      vim.cmd('silent! only!')
    end)

    it('knows a window split under another, and only with the same width', function()
      local top = Window(0)

      vim.cmd('belowright split')

      local bottom = Window(0)

      eq(true, bottom:is_below(top))
      eq(false, top:is_below(bottom))

      top:focus()
      vim.cmd('vsplit')

      eq(false, bottom:is_below(Window(0)))
    end)

    it('moves a window back under another', function()
      local anchor = Window(0)

      vim.cmd('belowright split')

      local under = Window(0)

      anchor:focus()
      vim.cmd('wincmd L')

      eq(false, under:is_below(anchor))

      under:place_below(anchor, 5)

      eq(true, under:is_below(anchor))
      eq(5, under:get_height())
    end)

    it('names the tab a window is in', function()
      eq(Window.current_tab(), Window(0):get_tab())
    end)
  end)

  describe('opening a path', function()
    it('opens it the way it is asked to, and reports the screen height', function()
      local path = vim.fn.tempname()

      vim.fn.writefile({ 'a', 'b' }, path)

      local before = #vim.api.nvim_tabpage_list_wins(0)
      local window = Window.open_path(path, 'split')

      eq(before + 1, #vim.api.nvim_tabpage_list_wins(0))
      local buffer = window:get_buffer()

      eq(vim.fn.resolve(path), vim.fn.resolve(buffer:get_name()))
      eq(vim.o.lines, Window.screen_height())

      window:close()
      buffer:delete()
      os.remove(path)
    end)
  end)

  describe('move_cursor', function()
    it('moves the cursor, and raises for a window that is gone', function()
      local buffer = Buffer():create(true, true)

      buffer:set_lines({ 'one', 'two' })
      Window.get_current():set_buffer(buffer)

      local window = Window.get_current():move_cursor(2, 1)

      eq({ 2, 1 }, window:get_cursor())
      assert.has_error(function()
        Window(99999):move_cursor(1, 0)
      end)
    end)
  end)

  describe('get_screen_rect', function()
    it('is the text box of a float without a border', function()
      win = Window:open(buffer, default_float_opts)

      eq({ row = 5, col = 5, width = 20, height = 10 }, win:get_screen_rect())
    end)

    it('takes in the border of a float, one cell on each bordered side', function()
      win = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { border = 'rounded' }))

      eq({ row = 5, col = 5, width = 22, height = 12 }, win:get_screen_rect())
    end)

    it('reads a border list, where an empty item means no border on that side', function()
      win = Window:open(
        buffer,
        vim.tbl_extend('force', default_float_opts, { border = { '', '', '', '|', '', '', '', '' } })
      )

      eq({ row = 5, col = 5, width = 21, height = 10 }, win:get_screen_rect())
    end)

    it('is the box of a split without a winbar, from its first text row', function()
      win = Window.split('botright split')
      win:set_height(6)

      local position = win:get_position()
      local rect = win:get_screen_rect()

      eq({ position[1], position[2], win:get_width(), 6 }, { rect.row, rect.col, rect.width, rect.height })
    end)

    it('takes the winbar row of a split into its box, on the row the window starts on', function()
      win = Window.split('botright split')
      win:set_height(6)
      win:set_option('winbar', 'HEADER')

      local position = win:get_position()
      local rect = win:get_screen_rect()

      eq({ position[1], position[2], win:get_width(), 6 }, { rect.row, rect.col, rect.width, rect.height })
    end)

    it('is the plain box of a normal window', function()
      local current = Window(vim.api.nvim_get_current_win())
      local position = current:get_position()
      local rect = current:get_screen_rect()

      eq(
        { position[1], position[2], current:get_width(), current:get_height() },
        { rect.row, rect.col, rect.width, rect.height }
      )
    end)
  end)

  describe('get_zindex', function()
    it('is 50 for a float unless it says otherwise, and 0 for a normal window', function()
      win = Window:open(buffer, default_float_opts)
      local high = Window:open(buffer, vim.tbl_extend('force', default_float_opts, { zindex = 200 }))

      eq(50, win:get_zindex())
      eq(200, high:get_zindex())
      eq(0, Window(vim.api.nvim_get_current_win()):get_zindex())

      high:close()
    end)
  end)

  describe('is_visible', function()
    it('is true for a float in the current tabpage, and false once it is closed', function()
      win = Window:open(buffer, default_float_opts)

      eq(true, win:is_visible())

      win:close()

      eq(false, win:is_visible())
    end)
  end)

  it('reports the rows the command line takes', function()
    local height = vim.o.cmdheight

    vim.o.cmdheight = 2
    assert.are.same(2, Window.command_rows())
    vim.o.cmdheight = height
  end)
end)
