local event = require('core.event')
local Buffer = require('core.editor.Buffer')
local shutdown = require('core.system.shutdown')

local eq = assert.are.same

local function count_augroup_deletions(fn)
  local original = vim.api.nvim_del_augroup_by_name
  local calls = 0

  vim.api.nvim_del_augroup_by_name = function(name)
    calls = calls + 1
    return original(name)
  end

  local ok, err = pcall(fn)

  vim.api.nvim_del_augroup_by_name = original

  assert.is_true(ok, tostring(err))

  return calls
end

describe('event:', function()
  describe('on', function()
    it('should create an autocmd for the specified event', function()
      local callback_called = false
      event.on('BufRead', function()
        callback_called = true
      end)
      vim.api.nvim_exec_autocmds('BufRead', { modeline = false })

      assert.is_true(callback_called)
    end)
  end)

  describe('buffer_on', function()
    it('should create an autocmd for the specified buffer event', function()
      local callback_called = false
      local buffer = Buffer(0)
      event.buffer_on(buffer, 'BufRead', function()
        callback_called = true
      end)
      vim.api.nvim_exec_autocmds('BufRead', { buffer = buffer.bufnr, modeline = false })

      assert.is_true(callback_called)
    end)

    it('keeps earlier callbacks on the same buffer and event', function()
      local calls = {}
      local buffer = Buffer(vim.api.nvim_create_buf(false, true))

      event.buffer_on(buffer, 'BufRead', function()
        calls[#calls + 1] = 'first'
      end)
      event.buffer_on(buffer, 'BufRead', function()
        calls[#calls + 1] = 'second'
      end)

      vim.api.nvim_exec_autocmds('BufRead', { buffer = buffer.bufnr, modeline = false })
      vim.api.nvim_buf_delete(buffer.bufnr, { force = true })

      eq({ 'first', 'second' }, calls)
    end)

    it('reuses the shared augroup instead of minting per-buffer augroups', function()
      local created = 0
      local original = vim.api.nvim_create_augroup

      rawset(vim.api, 'nvim_create_augroup', function(...)
        created = created + 1
        return original(...)
      end)

      local ok, err = pcall(function()
        local first = Buffer(vim.api.nvim_create_buf(false, true))
        local second = Buffer(vim.api.nvim_create_buf(false, true))

        event.buffer_on(first, 'BufWipeout', function() end)
        local after_first = created
        event.buffer_on(second, 'BufWipeout', function() end)
        eq(after_first, created)

        vim.api.nvim_buf_delete(first.bufnr, { force = true })
        vim.api.nvim_buf_delete(second.bufnr, { force = true })
      end)

      rawset(vim.api, 'nvim_create_augroup', original)
      assert.is_true(ok, tostring(err))
    end)
  end)

  describe('emit', function()
    it('fires a User autocmd with the data', function()
      local received
      local id = vim.api.nvim_create_autocmd('User', {
        pattern = 'CustomEvent',
        callback = function(args)
          received = args.data
        end,
      })

      event.emit('CustomEvent', { a = 1 })
      vim.api.nvim_del_autocmd(id)

      eq({ a = 1 }, received)
    end)
  end)

  it('releases pending arguments on cleanup even when the debouncer is reused', function()
    local pending = setmetatable({}, { __mode = 'v' })
    local leading = event.debounce(function() end, 1000)
    local trailing = event.debounce_trailing(function() end, 1000)

    for _, handler in ipairs({ leading, trailing }) do
      handler.run()
      pending[handler] = {}
      handler.run(pending[handler])
      handler.cleanup()
    end

    assert.is_true(vim.wait(500, function()
      collectgarbage('collect')
      return pending[leading] == nil and pending[trailing] == nil
    end, 10))
  end)

  describe('debounce', function()
    it('should execute first call immediately', function()
      local call_count = 0
      local run_result = event.debounce(function()
        call_count = call_count + 1
      end, 100)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      assert.are.equal(1, call_count)
      cleanup()
    end)

    it('should defer second call within cooldown period', function()
      local call_count = 0
      local run_result = event.debounce(function()
        call_count = call_count + 1
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      assert.are.equal(1, call_count)

      debounced()
      assert.are.equal(1, call_count)

      vim.wait(200, function()
        return call_count >= 2
      end, 10)
      assert.are.equal(2, call_count)

      cleanup()
    end)

    it('should forward arguments correctly', function()
      local received_args = {}
      local run_result = event.debounce(function(a, b)
        received_args = { a, b }
      end, 100)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced('hello', 42)
      assert.are.same({ 'hello', 42 }, received_args)
      cleanup()
    end)

    it('cleanup should stop timer and reset state', function()
      local call_count = 0
      local run_result = event.debounce(function()
        call_count = call_count + 1
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      assert.are.equal(1, call_count)

      debounced()
      assert.are.equal(1, call_count)

      cleanup()

      vim.wait(150, function()
        return false
      end, 10)
      assert.are.equal(1, call_count)
    end)
  end)

  describe('debounce_trailing', function()
    it('should NOT execute first call immediately', function()
      local call_count = 0
      local run_result = event.debounce_trailing(function()
        call_count = call_count + 1
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      assert.are.equal(0, call_count)

      vim.wait(200, function()
        return call_count >= 1
      end, 10)
      assert.are.equal(1, call_count)

      cleanup()
    end)

    it('should only fire once after rapid calls', function()
      local call_count = 0
      local run_result = event.debounce_trailing(function()
        call_count = call_count + 1
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      debounced()
      debounced()
      assert.are.equal(0, call_count)

      vim.wait(200, function()
        return call_count >= 1
      end, 10)
      assert.are.equal(1, call_count)

      cleanup()
    end)

    it('should forward the last arguments', function()
      local received_args = {}
      local run_result = event.debounce_trailing(function(a, b)
        received_args = { a, b }
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced('first', 1)
      debounced('second', 2)
      debounced('last', 3)

      vim.wait(200, function()
        return #received_args > 0
      end, 10)
      assert.are.same({ 'last', 3 }, received_args)

      cleanup()
    end)

    it('cleanup should cancel pending invocation', function()
      local call_count = 0
      local run_result = event.debounce_trailing(function()
        call_count = call_count + 1
      end, 50)
      local debounced, cleanup = run_result.run, run_result.cleanup

      debounced()
      cleanup()

      vim.wait(150, function()
        return false
      end, 10)
      assert.are.equal(0, call_count)
    end)
  end)

  describe('disposable_on', function()
    it('should remove augroup when cleanup is called', function()
      local call_count = 0
      local cleanup = event.disposable_on('BufRead', function()
        call_count = call_count + 1
      end)

      vim.api.nvim_exec_autocmds('BufRead', { modeline = false })
      assert.are.equal(1, call_count)

      cleanup()

      vim.api.nvim_exec_autocmds('BufRead', { modeline = false })
      assert.are.equal(1, call_count)
    end)

    it('should be safe to call cleanup twice', function()
      local cleanup = event.disposable_on('BufRead', function() end)

      cleanup()

      assert.has_no.errors(function()
        cleanup()
      end)
    end)

    it('should delete the augroup only once', function()
      local calls = count_augroup_deletions(function()
        local cleanup = event.disposable_on('BufRead', function() end)

        cleanup()
        cleanup()
        cleanup()
      end)

      eq(1, calls)
    end)
  end)

  describe('async error reporting', function()
    local original_schedule

    before_each(function()
      original_schedule = vim.schedule
      shutdown.reset()
    end)

    after_each(function()
      vim.schedule = original_schedule
      shutdown.reset()
    end)

    it('schedules the report while running', function()
      local scheduled = 0
      vim.schedule = function()
        scheduled = scheduled + 1
      end
      event.async(function()
        error('boom')
      end)()
      eq(1, scheduled)
    end)

    it('drops the report while exiting so :qa is never blocked', function()
      local scheduled = 0
      vim.schedule = function()
        scheduled = scheduled + 1
      end
      shutdown.mark()
      event.async(function()
        error('boom-exit')
      end)()
      eq(0, scheduled)
    end)
  end)
  describe('augroup', function()
    it('groups autocmds, scoped to a buffer and optionally once, and disposes them together', function()
      local buffer = Buffer(vim.api.nvim_create_buf(false, true))
      local fired = 0
      local group = event.augroup('core.event.spec.augroup')

      group.on('User', function()
        fired = fired + 1
      end, { pattern = 'CoreEventSpec', once = true })
      group.on('BufWipeout', function() end, { buffer = buffer })

      vim.api.nvim_exec_autocmds('User', { pattern = 'CoreEventSpec' })
      vim.api.nvim_exec_autocmds('User', { pattern = 'CoreEventSpec' })

      assert.are.same(1, fired)
      assert.are.same(1, #vim.api.nvim_get_autocmds({ group = group.id }))

      group.dispose()
      group.dispose()

      assert.is_false(pcall(vim.api.nvim_get_autocmds, { group = group.id }))
    end)
  end)
  describe('has_command and run_command', function()
    it('finds a user command and runs it with arguments', function()
      local got

      vim.api.nvim_create_user_command('CoreEventSpecCmd', function(args)
        got = args.fargs
      end, { nargs = '*' })

      assert.is_true(event.has_command('CoreEventSpecCmd'))
      assert.is_false(event.has_command('CoreEventSpecNope'))

      event.run_command('CoreEventSpecCmd', { 'a', 'b c' })
      vim.api.nvim_del_user_command('CoreEventSpecCmd')

      assert.are.same({ 'a', 'b c' }, got)
    end)
  end)
end)
