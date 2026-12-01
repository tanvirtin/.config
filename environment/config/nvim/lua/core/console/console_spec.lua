local console = require('core.console')

local eq = assert.are.same

describe('console:', function()
  describe('format', function()
    it('should add [Git] prefix to string messages', function()
      local result = console.format('Hello world')
      eq(result, '[Git] Hello world')
    end)

    it('should format single-item table as single line with prefix', function()
      local result = console.format({ 'Single line' })
      eq(result, '[Git] Single line')
    end)

    it('should format multi-line table with prefix and indentation', function()
      local result = console.format({ 'First line', 'Second line', 'Third line' })
      local expected = '[Git] First line\n       Second line\n       Third line'
      eq(result, expected)
    end)

    it('should handle two-item table correctly', function()
      local result = console.format({ 'Line 1', 'Line 2' })
      local expected = '[Git] Line 1\n       Line 2'
      eq(result, expected)
    end)

    it('should handle empty string', function()
      local result = console.format('')
      eq(result, '[Git] ')
    end)

    it('should handle nil input', function()
      local result = console.format(nil)
      eq(result, '[Git] ')
    end)

    it('should handle non-string non-table input', function()
      local result = console.format(42)
      eq(result, '[Git] ')
    end)

    it('should not include a timestamp', function()
      local result = console.format('msg')
      assert.is_nil(result:match('%[%d%d:%d%d:%d%d%]'))
    end)

    it('should not include a log type bracket', function()
      local result = console.format('msg')

      local count = 0
      for _ in result:gmatch('%[') do
        count = count + 1
      end
      eq(count, 1)
    end)
  end)

  describe('input', function()
    it('should call vim.fn.input and clear console', function()
      local original_input = vim.fn.input
      local input_called = false

      vim.fn.input = function(prompt)
        input_called = true
        return 'user_input'
      end

      local result = console.input('Test: ')

      vim.fn.input = original_input

      assert.is_true(input_called)
      eq(result, 'user_input')
    end)

    it('should return nil when vim.fn.input throws', function()
      local original_input = vim.fn.input

      vim.fn.input = function(prompt)
        error('Keyboard interrupt')
      end

      local result = console.input('Test: ')

      vim.fn.input = original_input

      assert.is_nil(result)
    end)
  end)

  describe('debug', function()
    after_each(function()
      console.debug.disable()
    end)

    describe('enable / disable', function()
      it('should enable debug logging', function()
        console.debug.disable()
        console.debug.enable()
        assert.is_true(console.debug.is_enabled())
      end)

      it('should disable debug logging', function()
        console.debug.enable()
        console.debug.disable()
        assert.is_false(console.debug.is_enabled())
      end)
    end)
  end)
  describe('notify', function()
    local original

    before_each(function()
      original = vim.notify
    end)

    after_each(function()
      vim.notify = original
    end)

    it('notifies now, or on the next tick, at the named level', function()
      local seen = {}

      vim.notify = function(msg, level)
        seen[#seen + 1] = { msg, level }
      end

      console.notify_now('now', 'warn')
      console.notify('later')

      assert.are.same({ { 'now', vim.log.levels.WARN } }, seen)
      vim.wait(100, function()
        return #seen == 2
      end)
      assert.are.same({ 'later', vim.log.levels.INFO }, seen[2])
    end)
  end)

  describe('select', function()
    it('hands the choice to vim.ui.select', function()
      local original = vim.ui.select
      local picked

      vim.ui.select = function(items, _, on_choice)
        on_choice(items[2])
      end

      console.select({ 'a', 'b' }, {}, function(choice)
        picked = choice
      end)

      vim.ui.select = original
      assert.are.same('b', picked)
    end)
  end)

  describe('set_select', function()
    it('replaces what asks the user to choose', function()
      local original = vim.ui.select
      local asked

      console.set_select(function(items)
        asked = items
      end)
      console.select({ 'a' }, {}, function() end)
      vim.ui.select = original

      assert.are.same({ 'a' }, asked)
    end)
  end)

  describe('echo', function()
    it('writes highlighted chunks to the message history', function()
      local echoed
      local echo = vim.api.nvim_echo

      vim.api.nvim_echo = function(chunks, history)
        echoed = { chunks, history }
      end

      console.echo({ { 'disk full', 'ErrorMsg' } })
      vim.api.nvim_echo = echo

      assert.are.same({ { { 'disk full', 'ErrorMsg' } }, true }, echoed)
    end)

    it('never raises when Neovim refuses the echo', function()
      local echo = vim.api.nvim_echo

      vim.api.nvim_echo = function()
        error('refused')
      end

      local ok = pcall(console.echo, { { 'x' } })

      vim.api.nvim_echo = echo

      assert.is_true(ok)
    end)
  end)
end)
