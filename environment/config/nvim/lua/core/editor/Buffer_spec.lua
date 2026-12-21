local fs = require('core.system.fs')
local spy = require('luassert.spy')
local Window = require('core.editor.Window')
local Buffer = require('core.editor.Buffer')
local renderer = require('core.editor.renderer')

local eq = assert.are.same

describe('Buffer:', function()
  local bufnr
  local buffer

  before_each(function()
    bufnr = vim.api.nvim_create_buf(false, true)
    buffer = Buffer(bufnr)
  end)

  describe('constructor', function()
    it('should initialize buffer with a buffer number', function()
      eq(buffer.bufnr, bufnr)
    end)
  end)

  it('creates extmark helpers on demand and resets them when the buffer changes', function()
    assert.is_nil(buffer._sign_extmark)
    buffer:place_extmark_sign({ row = 0, name = 'GitSignsAdd' })
    local original = buffer._sign_extmark
    assert.is_nil(buffer._text_extmark)
    buffer:create()
    assert.is_nil(buffer._sign_extmark)
    buffer:place_extmark_sign({ row = 0, name = 'GitSignsAdd' })
    eq(bufnr, original.bufnr)
    eq(buffer.bufnr, buffer._sign_extmark.bufnr)
    buffer:delete()
  end)

  describe('call', function()
    it('should call the callback within the buffer context', function()
      local callback = spy.new(function() end)
      buffer:call(callback)

      assert.spy(callback).was.called(1)
    end)
  end)

  describe('attach_to_changes', function()
    it('should attach to buffer changes', function()
      local callback = spy.new(function() end)
      buffer:attach_to_changes({
        on_lines = function()
          callback()
        end,
      })
      buffer:set_lines({ 'sup' })

      assert.spy(callback).was.called(1)
    end)
  end)

  describe('attach_to_renderer', function()
    it('should attach to renderer', function()
      local on_render = function() end
      buffer:attach_to_renderer(on_render)

      eq(on_render, buffer.on_render)
      assert.is_true(buffer._is_attached_to_screen)
      assert.is_true(renderer.buffers[bufnr] ~= nil)
    end)
  end)

  describe('detach_from_renderer', function()
    it('should detach from renderer', function()
      buffer:attach_to_renderer(function() end)
      buffer:detach_from_renderer()

      eq(renderer.buffers[bufnr], nil)
    end)
  end)

  describe('on', function()
    it('should register an event callback', function()
      local works = false
      local callback = function()
        works = true
      end
      local window = Window(0):open(buffer, {
        relative = 'editor',
        width = 20,
        height = 10,
        row = 5,
        col = 5,
      })
      buffer:on('WinEnter', callback)
      window:focus()

      assert(works)
    end)
  end)

  describe('on_render', function()
    it('should call on_render function with correct parameters', function()
      local top, bot = 1, 10
      buffer.on_render = spy.new(function() end)
      buffer.on_render(top, bot)
      assert.spy(buffer.on_render).was.called_with(top, bot)
    end)
  end)

  describe('get_name', function()
    it('should return buffer name', function()
      vim.api.nvim_buf_set_name(bufnr, 'test')
      assert.equals(buffer:get_name(), string.format('%s/test', vim.uv.cwd()))
    end)
  end)

  describe('create', function()
    it('should create a new buffer with valid bufnr', function()
      buffer = Buffer():create(false, true)

      assert.is_number(buffer.bufnr, 'bufnr should be a number')
      assert.is_true(buffer.bufnr > 0, 'bufnr should be positive')
      assert.are_not.same(buffer.bufnr, bufnr, 'new buffer should have different ID')

      assert.is_true(vim.api.nvim_buf_is_valid(buffer.bufnr), 'buffer should exist in Neovim')
    end)
  end)

  describe('is_valid', function()
    it('should return if buffer is valid', function()
      assert.is_true(buffer:is_valid())
      vim.api.nvim_buf_delete(buffer.bufnr, { force = true })
      assert.is_false(buffer:is_valid())
    end)
  end)

  describe('delete', function()
    it('should delete buffer', function()
      assert.is_true(buffer:is_valid())
      buffer:delete()
      assert.is_false(buffer:is_valid())
    end)
  end)

  describe('get_lines', function()
    it('should get buffer lines', function()
      vim.api.nvim_buf_set_lines(buffer.bufnr, 0, -1, false, { 'line1', 'line2' })
      eq(buffer:get_lines(), { 'line1', 'line2' })
    end)
  end)

  describe('set_lines', function()
    it('should set buffer lines', function()
      buffer:set_lines({ 'line1', 'line2' })
      eq(buffer:get_lines(), { 'line1', 'line2' })
    end)
  end)

  describe('set_extmark and get_extmark_row', function()
    it('keeps a mark on its line as rows come and go above it', function()
      local namespace = Buffer.namespace('spec.buffer.extmark')

      buffer:set_lines({ 'one', 'two', 'three' })

      local id = buffer:set_extmark(namespace, 1, 0, {})

      eq(1, buffer:get_extmark_row(namespace, id))

      buffer:set_lines({ 'above' }, 0, 0)
      eq(2, buffer:get_extmark_row(namespace, id))

      buffer:set_lines({}, 0, 1)
      eq(1, buffer:get_extmark_row(namespace, id))
    end)

    it('returns nil for a mark that is gone', function()
      buffer:set_lines({ 'one' })

      assert.is_nil(buffer:get_extmark_row(Buffer.namespace('spec.buffer.gone'), 999))
    end)
  end)

  describe('set_option', function()
    it('should set buffer option', function()
      vim.api.nvim_set_option_value('ft', 'lua', { buf = buffer.bufnr })
      assert.equals(buffer:get_option('ft'), 'lua')
    end)

    it('should track modifiable state', function()
      buffer:set_option('modifiable', false)
      assert.is_false(buffer._modifiable)

      buffer:set_option('modifiable', true)
      assert.is_true(buffer._modifiable)
    end)
  end)

  describe('get_option', function()
    it('should get buffer option', function()
      buffer:set_option('ft', 'lua')
      assert.equals(buffer:get_option('ft'), 'lua')
    end)
  end)

  describe('assign_options', function()
    it('should assign multiple buffer options', function()
      buffer:assign_options({
        ft = 'lua',
        bufhidden = 'wipe',
      })
      assert.equals(buffer:get_option('ft'), 'lua')
      assert.equals(buffer:get_option('bufhidden'), 'wipe')
    end)

    it('should track modifiable when assigned', function()
      buffer:assign_options({ modifiable = false })
      assert.is_false(buffer._modifiable)
    end)
  end)

  describe('modifiable caching in set_lines', function()
    it('should use cached modifiable state', function()
      buffer:set_option('modifiable', true)
      assert.is_true(buffer._modifiable)

      buffer:set_lines({ 'test' })
      eq({ 'test' }, buffer:get_lines())
    end)

    it('should handle non-modifiable buffer via cache', function()
      buffer:set_option('modifiable', false)
      assert.is_false(buffer._modifiable)

      buffer:set_lines({ 'test' })
      eq({ 'test' }, buffer:get_lines())
    end)

    it('should lazily determine modifiable when not cached', function()
      assert.is_nil(buffer._modifiable)

      buffer:set_lines({ 'hello' })
      assert.is_not_nil(buffer._modifiable)
      eq({ 'hello' }, buffer:get_lines())
    end)
  end)

  describe('syntax_root', function()
    it('returns the root of the syntax tree, or nil without a parser', function()
      local buf = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'return 1' })
      assert.is_nil(Buffer(buf):syntax_root())

      vim.bo[buf].filetype = 'lua'
      assert.equals('chunk', Buffer(buf):syntax_root():type())
    end)
  end)

  describe('get_line_count', function()
    it('should get buffer line count', function()
      buffer:set_lines({ 'line1', 'line2' })
      assert.equals(buffer:get_line_count(), 2)
    end)
  end)

  describe('is_modified', function()
    it('should return false for non-modified buffer', function()
      assert.is_false(buffer:is_modified())
    end)
  end)

  describe('get_filetype', function()
    it('should return detected filetype for named buffer', function()
      vim.api.nvim_buf_set_name(buffer.bufnr, 'test_file.lua')
      local ft = buffer:get_filetype()
      assert.are.equal('lua', ft)
    end)
  end)

  describe('set_keymap', function()
    it('should register a keymap on the buffer', function()
      buffer:set_keymap({
        mode = 'n',
        key = 'gz',
        desc = 'test keymap',
      }, function() end)

      local keymaps = vim.api.nvim_buf_get_keymap(buffer.bufnr, 'n')
      local found = false
      for _, km in ipairs(keymaps) do
        if km.lhs == 'gz' then
          found = true
          break
        end
      end
      assert.is_true(found)
    end)
  end)

  describe('place_extmark_sign', function()
    it('should place a sign extmark on valid buffer', function()
      buffer:set_lines({ 'test line' })

      buffer:place_extmark_sign({
        row = 0,
        name = 'GitSignsAdd',
      })

      local ns_id = buffer._sign_extmark.ns_id
      local extmarks = vim.api.nvim_buf_get_extmarks(buffer.bufnr, ns_id, 0, -1, {})
      assert.is_true(#extmarks > 0)
    end)
  end)

  describe('clear_extmarks', function()
    it('should clear all extmarks from the buffer', function()
      buffer:set_lines({ 'test line' })

      buffer:place_extmark_sign({ row = 0, name = 'GitSignsAdd' })
      local ns_id = buffer._sign_extmark.ns_id
      local before = vim.api.nvim_buf_get_extmarks(buffer.bufnr, ns_id, 0, -1, {})
      assert.is_true(#before > 0)

      buffer:clear_extmarks()

      local after = vim.api.nvim_buf_get_extmarks(buffer.bufnr, ns_id, 0, -1, {})
      assert.are.equal(0, #after)
    end)
  end)

  describe('clear_extmark_signs', function()
    it('should clear sign extmarks from the buffer', function()
      buffer:set_lines({ 'test line' })

      buffer:place_extmark_sign({ row = 0, name = 'GitSignsAdd' })
      local ns_id = buffer._sign_extmark.ns_id
      local before = vim.api.nvim_buf_get_extmarks(buffer.bufnr, ns_id, 0, -1, {})
      assert.is_true(#before > 0)

      buffer:clear_extmark_signs()

      local after = vim.api.nvim_buf_get_extmarks(buffer.bufnr, ns_id, 0, -1, {})
      assert.are.equal(0, #after)
    end)
  end)

  describe('set_var', function()
    it('should set buffer variable', function()
      buffer:set_var('git_status', {
        added = 0,
        changed = 0,
        removed = 0,
      })
      eq(vim.api.nvim_buf_get_var(buffer.bufnr, 'git_status'), {
        added = 0,
        changed = 0,
        removed = 0,
      })
    end)
  end)

  describe('append', function()
    it('appends lines at the end of a read-only buffer', function()
      buffer:assign_options({ modifiable = false })
      buffer:set_lines({ 'base' })
      buffer:append({ 'first' })
      buffer:append({ 'second', 'third' })

      eq({ 'base', 'first', 'second', 'third' }, vim.api.nvim_buf_get_lines(buffer.bufnr, 0, -1, false))
    end)
  end)

  describe('set_text', function()
    it('replaces a range within a line on a read-only buffer', function()
      buffer:assign_options({ modifiable = false })
      buffer:set_lines({ 'hello world' })
      buffer:set_text(0, 6, 'there', 0, 11)

      eq({ 'hello there' }, vim.api.nvim_buf_get_lines(buffer.bufnr, 0, -1, false))
    end)

    it('inserts at a position when no end range is given', function()
      buffer:assign_options({ modifiable = false })
      buffer:set_lines({ 'ab' })
      buffer:set_text(0, 1, 'X')

      eq({ 'aXb' }, vim.api.nvim_buf_get_lines(buffer.bufnr, 0, -1, false))
    end)

    it('restores modifiable to false when editing a read-only buffer fails', function()
      buffer:set_lines({ 'ab' })
      buffer:set_option('modifiable', false)

      assert.has_error(function()
        buffer:set_text(0, 50, 'X', 0, 55)
      end)
      eq(false, vim.api.nvim_get_option_value('modifiable', { buf = buffer.bufnr }))
    end)
  end)

  describe('place_extmark_virt_lines', function()
    it('places a virt_lines extmark without colliding with text extmarks on the same row', function()
      buffer:set_lines({ 'anchor' })
      buffer:place_extmark_text({ row = 0, col = 0, text = 'badge', hl = 'Comment' })
      buffer:place_extmark_virt_lines({
        row = 0,
        lines = { { { 'added line', 'DiffAdd' } } },
      })

      local text_marks =
        vim.api.nvim_buf_get_extmarks(buffer.bufnr, buffer._text_extmark.ns_id, 0, -1, { details = true })
      local virt_marks =
        vim.api.nvim_buf_get_extmarks(buffer.bufnr, buffer._virt_lines_extmark.ns_id, 0, -1, { details = true })
      eq(1, #text_marks)
      eq(1, #virt_marks)
      eq('added line', virt_marks[1][4].virt_lines[1][1][1])
    end)
  end)
  describe('set_decoration_provider', function()
    it('calls back with the buffer and the drawn rows for each window', function()
      local namespace = Buffer.namespace('core.Buffer.spec.provider')
      local buf = vim.api.nvim_create_buf(false, true)
      local seen

      Buffer.set_decoration_provider(namespace, function(bufnr, top, bottom)
        if bufnr == buf then seen = { top, bottom } end
      end)

      local win_id =
        vim.api.nvim_open_win(buf, false, { relative = 'editor', width = 10, height = 5, row = 1, col = 1 })

      vim.cmd.redraw()
      vim.api.nvim_set_decoration_provider(namespace, {})
      vim.api.nvim_win_close(win_id, true)

      assert.truthy(seen)
      eq(0, seen[1])
    end)
  end)
  describe('marks and lookup', function()
    it('reads marks, the current buffer and whether a number is a live buffer', function()
      local current = Buffer.current()

      eq(vim.api.nvim_get_current_buf(), current.bufnr)
      eq(current.bufnr, Buffer.current_number())
      eq(vim.api.nvim_buf_get_mark(current.bufnr, '"'), current:get_mark('"'))
      eq(true, Buffer.exists(current.bufnr))
      eq(false, Buffer.exists(nil))
      eq(false, Buffer.exists(999999))
    end)
  end)

  describe('break_undo', function()
    it('makes the next change its own undo step', function()
      local listed = Buffer(vim.api.nvim_create_buf(true, false))

      listed:set_lines({ 'a' })
      listed:break_undo()
      listed:set_lines({ 'b' })
      listed:break_undo()
      listed:set_lines({ 'c' })
      listed:call(function()
        vim.cmd('silent undo')
      end)

      eq({ 'b' }, listed:get_lines())
      vim.api.nvim_buf_delete(listed.bufnr, { force = true })
    end)
  end)

  describe('checktime', function()
    it('reloads a changed file after a textlocked pump releases', function()
      local path = vim.fn.tempname() .. '.txt'
      local target = Buffer(vim.fn.bufadd(path))
      local other = Buffer(vim.api.nvim_create_buf(false, true))
      local autoread = vim.o.autoread

      vim.o.autoread = true
      vim.fn.writefile({ 'before' }, path)
      target:load()
      eq({ 'before' }, target:get_lines())
      vim.fn.writefile({ 'after' }, path)

      other:attach_to_changes({
        on_lines = function()
          vim.wait(30, function()
            return false
          end)
        end,
      })

      vim.schedule(function()
        target:checktime()
      end)

      assert.has_no_error(function()
        vim.api.nvim_buf_set_lines(other.bufnr, 0, -1, false, { 'edit' })
      end)
      eq(
        true,
        vim.wait(500, function()
          return target:get_lines()[1] == 'after'
        end)
      )

      target:delete()
      other:delete()
      vim.o.autoread = autoread
      vim.fn.delete(path)
    end)
  end)

  describe('strict edits', function()
    it('replaces lines, and raises where set_lines would stay quiet', function()
      local buffer = Buffer():create(true, true)

      buffer:replace_lines(0, -1, { 'a', 'b' })
      eq({ 'a', 'b' }, buffer:get_lines())

      buffer:set_option('modifiable', false)
      assert.has_error(function()
        buffer:replace_lines(0, -1, { 'c' })
      end)

      buffer:delete()
    end)

    it('lists, loads and writes a file buffer, making missing directories', function()
      local dir = vim.fn.tempname()
      local path = dir .. '/deep/file.txt'
      local buffer = Buffer(vim.fn.bufadd(path))

      buffer:load():set_listed(true)
      eq(true, buffer:is_listed())
      buffer:set_listed(false)
      eq(false, buffer:is_listed())

      buffer:replace_lines(0, -1, { 'saved' }):write()
      eq({ 'saved' }, vim.fn.readfile(path))

      buffer:delete()
      vim.fn.delete(dir, 'rf')
    end)
  end)
end)
