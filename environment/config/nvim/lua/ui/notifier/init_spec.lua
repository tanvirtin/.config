local eq = assert.are.same

describe('ui.notifier:', function()
  local notifier, shown, live, failing

  before_each(function()
    shown, live, failing = {}, {}, false

    package.loaded['ui.notifier.Stack'] = function()
      return {
        show = function(_, item)
          if failing then error('no screen') end

          shown[#shown + 1] = item
          live[item.id] = true
        end,
        has = function(_, id)
          return live[id] == true
        end,
        dismiss = function(_, id)
          live[id] = nil
        end,
        dismiss_all = function()
          live = {}
        end,
        visible = function()
          return shown
        end,
      }
    end
    package.loaded['ui.notifier'] = nil
    notifier = require('ui.notifier')
  end)

  after_each(function()
    notifier.uninstall()
    notifier.reset()
    package.loaded['ui.notifier.Stack'] = nil
    package.loaded['ui.notifier'] = nil
  end)

  it('shows a message with its level, title and the configured timeout', function()
    notifier.notify('reloaded 3 modules\n', vim.log.levels.WARN, { title = 'LiveReload' })

    eq(1, #shown)
    eq('reloaded 3 modules', shown[1].message)
    eq('warn', shown[1].level)
    eq('LiveReload', shown[1].title)
    eq(4000, shown[1].timeout)
    eq(1, shown[1].count)
  end)

  it('reads levels by number or name, and drops a notification at OFF', function()
    notifier.notify('a', vim.log.levels.ERROR)
    notifier.notify('b', 'warning')
    notifier.notify('c', vim.log.levels.TRACE)
    notifier.notify('d', 'nonsense')
    notifier.notify('e', vim.log.levels.OFF)

    eq(
      { 'error', 'warn', 'debug', 'info' },
      vim.tbl_map(function(item)
        return item.level
      end, shown)
    )
  end)

  it('turns a repeat of the visible message into a count on the same toast', function()
    notifier.notify('saved', vim.log.levels.INFO, { title = 'Write' })
    notifier.notify('saved', vim.log.levels.INFO, { title = 'Write' })

    eq(2, #shown)
    eq(shown[1].id, shown[2].id)
    eq(2, shown[2].count)

    notifier.notify('saved', vim.log.levels.WARN, { title = 'Write' })

    assert.are_not.equal(shown[1].id, shown[3].id)
    eq(1, shown[3].count)
  end)

  it('starts a new toast when the repeated one has already gone', function()
    notifier.notify('saved')
    notifier.dismiss(shown[1].id)
    notifier.notify('saved')

    assert.are_not.equal(shown[1].id, shown[2].id)
    eq(1, shown[2].count)
  end)

  it('replaces the toast with the same id while it is visible', function()
    notifier.notify('indexing 10%', nil, { id = 'lsp' })
    notifier.notify('indexing 60%', nil, { id = 'lsp' })

    eq(shown[1].id, shown[2].id)
    eq('indexing 60%', shown[2].message)
  end)

  it('turns tables and other values into text', function()
    notifier.notify({ a = 1 })
    notifier.notify(42)
    notifier.notify(nil)

    eq(vim.inspect({ a = 1 }), shown[1].message)
    eq('42', shown[2].message)
    eq('', shown[3].message)
  end)

  it('falls back to a plain echo when the stack cannot draw', function()
    local echoed
    local echo = vim.api.nvim_echo

    failing = true
    vim.api.nvim_echo = function(chunks)
      echoed = chunks
    end

    local ok = pcall(notifier.notify, 'disk full', vim.log.levels.ERROR, { title = 'Write' })

    vim.api.nvim_echo = echo

    eq(true, ok)
    eq({ { 'Write: disk full', 'ErrorMsg' } }, echoed)
  end)

  it('takes over vim.notify on setup and gives it back when uninstalled', function()
    local original = vim.notify

    notifier.setup()
    vim.notify('through vim.notify', vim.log.levels.INFO)

    eq('through vim.notify', shown[1].message)

    notifier.uninstall()

    eq(original, vim.notify)
  end)

  it('applies configuration to later notifications', function()
    notifier.configure({ timeout_ms = 2500 })
    notifier.notify('soon gone')

    eq(2500, shown[1].timeout)

    notifier.configure({ timeout_ms = notifier.DEFAULTS.timeout_ms })
  end)
end)
