local Window = require('core.editor.Window')
local context = require('agent_ui.context')
local providers = require('agent_ui.context.providers')

local eq = assert.are.same

describe('composer context providers', function()
  before_each(function()
    vim.cmd('enew!')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one', 'two', 'three' })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
  end)

  it('adds a file chip without replacing the file or affecting plugin panels', function()
    local window = Window.get_current()
    local remove = providers.register({
      scope = 'file',
      capture = function()
        return { { label = '@extra', text = 'extra' } }
      end,
    })
    local items = providers.capture(window)
    vim.bo.buftype = 'nofile'
    local panel = providers.capture(window)
    remove()
    vim.bo.buftype = ''
    eq('@extra', items[2].label)
    eq(1, #panel)
    eq(1, #providers.capture(window))
  end)

  it('falls through broken integrations and can unregister a provider', function()
    local window = Window.get_current()
    local remove = providers.register({
      capture = function()
        return { { label = '@custom', text = 'custom' } }
      end,
    })
    local broken = providers.register({
      capture = function()
        error('integration unavailable')
      end,
    })
    local items = providers.capture(window)
    broken()
    remove()
    eq('@custom', items[1].label)
    assert.are_not.equal('@custom', providers.capture(window)[1].label)
  end)

  it('snapshots cursor diagnostics with the offending line', function()
    local ns = vim.api.nvim_create_namespace('context.test')
    vim.diagnostic.set(ns, 0, {
      { lnum = 0, col = 0, message = 'unrelated' },
      { lnum = 1, col = 0, message = 'broken' },
    })
    local source = context.get_source(Window.get_current())
    vim.diagnostic.reset(ns)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    local where = context.capture_source(source).where
    assert.is_truthy(where:find('line 2, col 1', 1, true))
    assert.is_truthy(where:find('two\nbroken', 1, true))
    assert.is_nil(where:find('unrelated', 1, true))
  end)

  it('keeps terminal output opt-in and never includes the launch command', function()
    local buf = vim.api.nvim_get_current_buf()
    local channel = vim.api.nvim_open_term(buf, {})
    vim.api.nvim_chan_send(channel, 'private output')
    vim.wait(500, function()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false)):find('private output')
    end)
    local source = context.get_source(Window.get_current())
    local selection = context.select(source)
    vim.api.nvim_buf_delete(buf, { force = true })
    eq('@terminal', selection:get(1).label)
    assert.is_nil(context.capture_source(source).where:find('private output', 1, true))
    selection:toggle(2)
    assert.is_truthy(context.build_prompt(selection:snapshot()).where:find('private output', 1, true))
    selection:toggle(1)
    selection:toggle(2)
    assert.is_nil(context.build_prompt(selection:snapshot()))
  end)

  it('selects the quickfix row under the cursor', function()
    vim.fn.setqflist({
      { bufnr = vim.api.nvim_get_current_buf(), lnum = 1, text = 'first' },
      { bufnr = vim.api.nvim_get_current_buf(), lnum = 3, text = 'second' },
    })
    vim.cmd('copen')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local source = context.get_source(Window.get_current())
    vim.cmd('cclose')
    assert.is_truthy(source.items[1].text:find('second', 1, true))
  end)

  it('limits the diff excerpt to the selected hunk', function()
    vim.bo.filetype = 'diff'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '@@ first', '+chosen', '@@ next', '+other' })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local items = providers.capture(Window.get_current())
    eq('Diff hunk:\n@@ first\n+chosen', items[2].text)
  end)

  it('uses the selected Telescope path and row', function()
    local previous = package.loaded['telescope.actions.state']
    package.loaded['telescope.actions.state'] = {
      get_selected_entry = function()
        return { filename = '/w/example.lua', lnum = 12 }
      end,
    }
    vim.bo.filetype = 'TelescopePrompt'
    local items = providers.capture(Window.get_current())
    package.loaded['telescope.actions.state'] = previous
    eq('@example.lua', items[1].label)
    assert.is_truthy(items[1].text:find('/w/example.lua:12', 1, true))
  end)

  it('distinguishes the transcript from its source without enabling private items', function()
    local source = {
      items = {
        { label = '@file', text = 'Saved location.' },
        { label = '@terminal', text = 'private output', disabled = true },
      },
    }
    local view = { session = { key = 'h1' } }
    local selection = context.select(source, Window.get_current(), view)
    eq(
      { 'The user is in the transcript for session h1, line 2.', 'Source snapshot: Saved location.' },
      selection:snapshot()
    )
    eq({ 'Saved location.' }, context.select(source):snapshot())
    eq(3, selection:count())
  end)

  it('captures only the transcript block at the cursor', function()
    local view = {
      document = {
        block_at = function(_, row)
          if row == 1 then return { start = 1, lines = { 'selected message' } } end
        end,
      },
    }
    local item = require('agent_ui.context.transcript').capture(Window.get_current(), view)
    eq('@message', item.label)
    assert.is_truthy(item.text:find('selected message', 1, true))
  end)

  it('uses a tracked VGit hunk only on the cursor line', function()
    local previous = package.loaded['vgit.git.git_buffer_store']
    package.loaded['vgit.git.git_buffer_store'] = {
      current = function()
        return {
          get_hunks = function()
            return { { top = 2, bot = 2, diff = { '-old', '+new' } } }
          end,
        }
      end,
    }
    local items = providers.capture(Window.get_current())
    package.loaded['vgit.git.git_buffer_store'] = previous
    assert.is_truthy(items[2].text:find('-old\n+new', 1, true))
  end)

  it('falls back to metadata without copying arbitrary plugin text', function()
    vim.bo.buftype = 'nofile'
    vim.bo.filetype = 'unknown_plugin'
    local source = context.get_source(Window.get_current())
    local where = context.capture_source(source).where
    assert.is_truthy(where:find('unknown_plugin', 1, true))
    assert.is_nil(where:find('two', 1, true))
  end)
end)
