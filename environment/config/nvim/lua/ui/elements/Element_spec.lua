local Element = require('ui.elements.Element')

local eq = assert.are.same

local function create_element(overrides)
  overrides = overrides or {}
  return Element(vim.tbl_deep_extend('force', {
    win_plot = {
      relative = 'editor',
      width = 40,
      height = 10,
      row = 1,
      col = 1,
      style = 'minimal',
    },
    buf_options = {
      modifiable = false,
      buflisted = false,
      bufhidden = 'wipe',
    },
    win_options = {
      wrap = false,
      number = false,
      cursorline = false,
    },
  }, overrides))
end

describe('Element:', function()
  after_each(function()
    pcall(function()
      for _, win_id in ipairs(vim.api.nvim_list_wins()) do
        local config = vim.api.nvim_win_get_config(win_id)
        if config.relative and config.relative ~= '' then pcall(vim.api.nvim_win_close, win_id, true) end
      end
    end)
    pcall(function()
      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_delete, bufnr, { force = true }) end
      end
    end)
  end)

  describe('constructor', function()
    it('should start unmounted', function()
      local el = create_element()
      assert.is_false(el._mounted)
    end)

    it('should have nil buffer and window before mount', function()
      local el = create_element()
      assert.is_nil(el._buffer)
      assert.is_nil(el._window)
    end)
  end)

  describe('apply_layout_win_plot', function()
    local slot = { relative = 'editor', row = 2, col = 3, width = 20, height = 8 }

    it('fits a bordered view inside its slot of a row or column, border and all', function()
      local el = create_element({ win_plot = { border = 'rounded' } })

      el:apply_layout_win_plot(vim.tbl_extend('force', slot, { slot = true }))
      el:mount()

      local rect = el:get_window():get_screen_rect()

      eq({ 18, 6, nil }, { el._plot.win_plot.width, el._plot.win_plot.height, el._plot.win_plot.slot })
      eq({ 20, 8 }, { rect.width, rect.height })
    end)

    it('leaves a lone popup its size, with the border drawn outside it', function()
      local el = create_element({ win_plot = { border = 'rounded' } })

      el:apply_layout_win_plot(slot)

      eq({ 20, 8 }, { el._plot.win_plot.width, el._plot.win_plot.height })
    end)

    it('leaves a borderless view in a slot its full size', function()
      local el = create_element()

      el:apply_layout_win_plot(vim.tbl_extend('force', slot, { slot = true }))

      eq({ 20, 8 }, { el._plot.win_plot.width, el._plot.win_plot.height })
    end)
  end)

  describe('mount', function()
    it('should set mounted to true', function()
      local el = create_element()
      el:mount()
      assert.is_true(el._mounted)
    end)

    it('should create buffer and window', function()
      local el = create_element()
      el:mount()
      assert.is_not_nil(el._buffer)
      assert.is_not_nil(el._window)
    end)

    it('should return self for chaining', function()
      local el = create_element()
      local result = el:mount()
      assert.are.equal(el, result)
    end)

    it('should be idempotent', function()
      local el = create_element()
      el:mount()
      local buf = el._buffer
      local win = el._window
      el:mount()
      assert.are.equal(buf, el._buffer)
      assert.are.equal(win, el._window)
    end)
  end)

  describe('unmount', function()
    it('should set mounted to false', function()
      local el = create_element()
      el:mount()
      el:unmount()
      assert.is_false(el._mounted)
    end)

    it('should return self for chaining', function()
      local el = create_element()
      el:mount()
      local result = el:unmount()
      assert.are.equal(el, result)
    end)

    it('should be idempotent when not mounted', function()
      local el = create_element()
      local result = el:unmount()
      assert.are.equal(el, result)
      assert.is_false(el._mounted)
    end)
  end)

  describe('is_valid', function()
    it('should return false before mount', function()
      local el = create_element()
      assert.is_false(el:is_valid())
    end)

    it('should return true after mount', function()
      local el = create_element()
      el:mount()
      assert.is_true(el:is_valid())
    end)

    it('should return false after unmount', function()
      local el = create_element()
      el:mount()
      el:unmount()
      assert.is_false(el:is_valid())
    end)
  end)

  describe('buffer operations', function()
    it('should set and get lines', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'line1', 'line2', 'line3' })
      local lines = el:get_lines()
      eq({ 'line1', 'line2', 'line3' }, lines)
    end)

    it('should clear lines', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'line1', 'line2' })
      el:clear_lines()
      local lines = el:get_lines()
      eq({ '' }, lines)
    end)

    it('should get line count', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'a', 'b', 'c' })
      assert.are.equal(3, el:get_line_count())
    end)

    it('should return empty table for get_lines when not valid', function()
      local el = create_element()
      eq({}, el:get_lines())
    end)

    it('should return 0 for get_line_count when not valid', function()
      local el = create_element()
      assert.are.equal(0, el:get_line_count())
    end)

    it('should return self for set_lines when not valid', function()
      local el = create_element()
      local result = el:set_lines({ 'a' })
      assert.are.equal(el, result)
    end)
  end)

  describe('cursor operations', function()
    it('should set and get cursor', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'line1', 'line2', 'line3' })
      el:set_cursor({ 2, 0 })
      local cursor = el:get_cursor()
      assert.are.equal(2, cursor[1])
      assert.are.equal(0, cursor[2])
    end)

    it('should set and get lnum', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'line1', 'line2', 'line3' })
      el:set_lnum(3)
      assert.are.equal(3, el:get_lnum())
    end)

    it('should reset cursor to {1, 0}', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'line1', 'line2' })
      el:set_cursor({ 2, 0 })
      el:reset_cursor()
      local cursor = el:get_cursor()
      assert.are.equal(1, cursor[1])
    end)

    it('should return default cursor when not valid', function()
      local el = create_element()
      local cursor = el:get_cursor()
      eq({ 1, 0 }, cursor)
    end)

    it('should return 1 for get_lnum when not valid', function()
      local el = create_element()
      assert.are.equal(1, el:get_lnum())
    end)
  end)

  describe('window dimensions', function()
    it('should get width', function()
      local el = create_element()
      el:mount()
      local width = el:get_width()
      assert.are.equal(40, width)
    end)

    it('should get height', function()
      local el = create_element()
      el:mount()
      local height = el:get_height()
      assert.are.equal(10, height)
    end)

    it('should return 0 for width when not valid', function()
      local el = create_element()
      assert.are.equal(0, el:get_width())
    end)

    it('should return 0 for height when not valid', function()
      local el = create_element()
      assert.are.equal(0, el:get_height())
    end)
  end)

  describe('focus', function()
    it('should focus the element window', function()
      local el = create_element()
      el:mount()
      el:focus()
      assert.is_true(el:is_focused())
    end)

    it('should return false for is_focused when not valid', function()
      local el = create_element()
      assert.is_false(el:is_focused())
    end)
  end)

  describe('filetype', function()
    it('should set and get filetype', function()
      local el = create_element()
      el:mount()
      el:set_filetype('lua')
      assert.are.equal('lua', el:get_filetype())
    end)

    it('should return empty string for get_filetype when not valid', function()
      local el = create_element()
      assert.are.equal('', el:get_filetype())
    end)
  end)

  describe('get_buffer and get_window', function()
    it('should return valid Buffer after mount', function()
      local el = create_element()
      el:mount()
      local buf = el:get_buffer()
      assert.is_not_nil(buf)
      assert.is_true(vim.api.nvim_buf_is_valid(buf.bufnr))
    end)

    it('should return valid Window after mount', function()
      local el = create_element()
      el:mount()
      local win = el:get_window()
      assert.is_not_nil(win)
      assert.is_true(vim.api.nvim_win_is_valid(win.win_id))
    end)

    it('should return nil for buffer before mount', function()
      local el = create_element()
      assert.is_nil(el:get_buffer())
    end)

    it('should return nil for window before mount', function()
      local el = create_element()
      assert.is_nil(el:get_window())
    end)
  end)

  describe('window options', function()
    it('should enable cursorline', function()
      local el = create_element()
      el:mount()
      el:enable_cursorline()

      local ok, value = pcall(vim.api.nvim_get_option_value, 'cursorline', { win = el:get_window().win_id })
      if ok then assert.is_true(value) end
    end)

    it('should disable cursorline', function()
      local el = create_element()
      el:mount()
      el:enable_cursorline()
      el:disable_cursorline()
      local ok, value = pcall(vim.api.nvim_get_option_value, 'cursorline', { win = el:get_window().win_id })
      if ok then assert.is_false(value) end
    end)
  end)

  describe('extmarks', function()
    it('should place and clear extmarks without error', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'hello world' })
      assert.has_no.errors(function()
        el:clear_extmarks()
      end)
    end)

    it('should return nil for place_extmark_highlight when not valid', function()
      local el = create_element()
      assert.is_nil(el:place_extmark_highlight({}))
    end)

    it('should return nil for place_extmark_text when not valid', function()
      local el = create_element()
      assert.is_nil(el:place_extmark_text({}))
    end)

    it('should return nil for place_extmark_lnum when not valid', function()
      local el = create_element()
      assert.is_nil(el:place_extmark_lnum({}))
    end)
  end)

  describe('guards when not valid', function()
    it('should return self for set_cursor', function()
      local el = create_element()
      assert.are.equal(el, el:set_cursor({ 1, 0 }))
    end)

    it('should return self for set_lnum', function()
      local el = create_element()
      assert.are.equal(el, el:set_lnum(1))
    end)

    it('should return self for focus', function()
      local el = create_element()
      assert.are.equal(el, el:focus())
    end)

    it('should return self for set_filetype', function()
      local el = create_element()
      assert.are.equal(el, el:set_filetype('lua'))
    end)

    it('should return self for clear_extmarks', function()
      local el = create_element()
      assert.are.equal(el, el:clear_extmarks())
    end)

    it('should return self for set_keymap', function()
      local el = create_element()
      assert.are.equal(el, el:set_keymap('n', 'q', function() end))
    end)

    it('should return self for on', function()
      local el = create_element()
      assert.are.equal(el, el:on('BufEnter', function() end))
    end)

    it('should return self for set_width', function()
      local el = create_element()
      assert.are.equal(el, el:set_width(50))
    end)

    it('should return self for set_height', function()
      local el = create_element()
      assert.are.equal(el, el:set_height(20))
    end)

    it('should return self for scroll_to', function()
      local el = create_element()
      assert.are.equal(el, el:scroll_to('center'))
    end)
  end)

  describe('append', function()
    it('appends lines to a read-only element buffer', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'base' })
      el:append({ 'one' })
      el:append({ 'two' })

      eq({ 'base', 'one', 'two' }, el:get_lines())
    end)
  end)

  describe('set_text', function()
    it('replaces a range within a line', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'hello world' })
      el:set_text(0, 6, 'there', 0, 11)

      eq({ 'hello there' }, el:get_lines())
    end)
  end)

  describe('place_extmark_virt_lines', function()
    it('places a virt_lines extmark on the element buffer', function()
      local el = create_element()
      el:mount()
      el:set_lines({ 'anchor' })
      el:place_extmark_virt_lines({
        row = 0,
        lines = { { { 'added', 'DiffAdd' } } },
      })

      local marks =
        vim.api.nvim_buf_get_extmarks(el._buffer.bufnr, el._buffer._text_extmark.ns_id, 0, -1, { details = true })
      eq(1, #marks)
      eq('added', marks[1][4].virt_lines[1][1][1])
    end)
  end)

  describe('surface', function()
    local graphics = require('core.editor.graphics')
    local Backdrop = require('ui.pixel.Backdrop')

    local original, drawn

    local function floating(opts)
      return create_element(vim.tbl_deep_extend('force', {
        window_mode = 'floating',
        win_plot = { relative = 'editor', row = 2, col = 2, width = 30, height = 6, border = 'rounded' },
        win_options = { winhl = 'Normal:UiNormal,FloatBorder:UiMuted', wrap = false },
      }, opts or {}))
    end

    local function splitting(opts)
      return Element(vim.tbl_deep_extend('force', {
        win_plot = { split = 'below', win = vim.api.nvim_get_current_win(), height = 6 },
        win_options = { winhl = 'Normal:UiComposer,EndOfBuffer:UiComposer', winbar = 'HEADER', wrap = false },
        surface = { elevation = 'raised', fill = 'UiComposer', focus = 'UiAccent' },
      }, opts or {}))
    end

    local function border_chars(el)
      return vim.tbl_map(function(item)
        return type(item) == 'table' and item[1] or item
      end, el:get_window():get_config().border)
    end

    before_each(function()
      drawn = {}
      original = { draw = graphics.draw, delete = graphics.delete, supported = graphics.supported }
      graphics.supported = function()
        return true
      end
      graphics.draw = function()
        drawn[#drawn + 1] = true
      end
      graphics.delete = function() end
    end)

    after_each(function()
      graphics.draw, graphics.delete, graphics.supported = original.draw, original.delete, original.supported
    end)

    it('mounts a surfaced floating element with a blank border, a remapped winhl and one backdrop', function()
      local before = Backdrop.count()
      local el = floating({ surface = { elevation = 'raised' } }):mount()

      eq({ ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ' }, border_chars(el))
      eq('Normal:UiBackdropNormal,FloatBorder:UiBackdropNormal', el:get_window():get_option('winhl'))
      eq(before + 1, Backdrop.count())
      eq(true, #drawn > 0)

      el:unmount()
    end)

    it('repaints the backdrop when the surfaced element is resized', function()
      local el = floating({ surface = true }):mount()
      local painted = #drawn

      el:set_width(20)

      eq(true, #drawn > painted)

      el:unmount()
    end)

    it('destroys the backdrop when the surfaced element unmounts', function()
      local el = floating({ surface = true }):mount()
      local before = Backdrop.count()

      el:unmount()

      eq(before - 1, Backdrop.count())
    end)

    it('keeps the given border and winhl when there are no pixels', function()
      graphics.supported = function()
        return false
      end

      local before = Backdrop.count()
      local el = floating({ surface = { elevation = 'raised' } }):mount()

      eq('╭', border_chars(el)[1])
      eq('Normal:UiNormal,FloatBorder:UiMuted', el:get_window():get_option('winhl'))
      eq(before, Backdrop.count())

      el:unmount()
    end)

    it('mounts a surfaced split with its winbar groups remapped, a blank status column and one backdrop', function()
      local before = Backdrop.count()
      local el = splitting():mount()

      eq(
        'Normal:UiBackdropNormal,EndOfBuffer:UiBackdropNormal,WinBar:UiBackdropNormal,WinBarNC:UiBackdropNormal',
        el:get_window():get_option('winhl')
      )
      eq(' ', el:get_window():get_option('statuscolumn'))
      eq(before + 1, Backdrop.count())
      eq(true, #drawn > 0)

      el:unmount()
    end)

    it('remaps only the normal groups of a surfaced split without a winbar', function()
      local el =
        splitting({ win_options = { winhl = 'Normal:UiComposer,EndOfBuffer:UiComposer', winbar = '' } }):mount()

      eq('Normal:UiBackdropNormal,EndOfBuffer:UiBackdropNormal', el:get_window():get_option('winhl'))

      el:unmount()
    end)

    it('repaints the split backdrop when the current window changes', function()
      local origin = vim.api.nvim_get_current_win()
      local el = splitting():mount()
      local painted = #drawn

      vim.api.nvim_set_current_win(el:get_window().win_id)
      Backdrop.refresh_all()

      local focused = #drawn

      eq(true, focused > painted)

      vim.api.nvim_set_current_win(origin)
      Backdrop.refresh_all()

      eq(true, #drawn > focused)

      el:unmount()
    end)

    it('keeps a split without pixels as it is, with no status column padding', function()
      graphics.supported = function()
        return false
      end

      local before = Backdrop.count()
      local el = splitting():mount()

      eq('Normal:UiComposer,EndOfBuffer:UiComposer', el:get_window():get_option('winhl'))
      eq('', el:get_window():get_option('statuscolumn'))
      eq(before, Backdrop.count())

      el:unmount()
    end)
  end)
end)
