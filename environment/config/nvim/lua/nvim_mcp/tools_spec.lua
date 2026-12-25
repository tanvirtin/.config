local tools = require('nvim_mcp.tools')

local eq = assert.are.same

local function run(name, args)
  return tools.run(name, args or {})
end

local function lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe('nvim_mcp.tools:', function()
  local buf

  before_each(function()
    vim.cmd('silent! tabonly!')
    vim.cmd('enew!')
    buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local x = 1', 'local y = x', 'return y' })
    vim.bo[buf].modified = false
    tools.set_focus(nil)
  end)

  it('gives every entry a tier, a summary and a runner', function()
    for _, entry in ipairs(tools.entries()) do
      assert.is_truthy(({ read = true, write = true, exec = true, destructive = true })[entry.risk], entry.name)
      assert.is_truthy(entry.summary ~= '', entry.name)
      eq('editor', entry.kind)
      eq(entry.risk, tools.risk(entry.name))
    end

    eq(nil, tools.risk('nvim_buf_get_lines'))
  end)

  describe('arguments', function()
    it('rejects an unknown argument instead of ignoring it', function()
      local ok, err = pcall(run, 'buffer_read', { buffer = buf })

      eq(false, ok)
      assert.is_truthy(err:find('invalid arguments for buffer_read', 1, true))
    end)

    it('rejects a missing required argument', function()
      local ok = pcall(run, 'buffer_edit', { old_string = 'x' })

      eq(false, ok)
    end)

    it('raises on an unknown tool', function()
      local ok, err = pcall(run, 'nope')

      eq(false, ok)
      eq('unknown editor tool: nope', err)
    end)
  end)

  describe('focus', function()
    it('targets the focused window, not the current one', function()
      local win = vim.api.nvim_get_current_win()

      tools.set_focus(win)
      vim.cmd('tabnew')

      assert.is_truthy(run('editor_state'):find('bufnr ' .. buf .. ',', 1, true))
      assert.is_truthy(run('buffer_read'):find('local x = 1', 1, true))
    end)

    it('falls back to the current window when the focus is gone', function()
      vim.cmd('tabnew')
      local win = vim.api.nvim_get_current_win()

      tools.set_focus(win)
      vim.cmd('tabclose')

      assert.is_truthy(run('editor_state'):find('bufnr ' .. buf .. ',', 1, true))
    end)
  end)

  describe('editor_state', function()
    it('refreshes unsaved markers and omits unlisted and unloaded buffers', function()
      local hidden = vim.api.nvim_create_buf(false, true)
      local unloaded = vim.fn.bufadd(vim.fn.tempname())
      vim.bo[unloaded].buflisted = true
      vim.bo[buf].modified = true
      local state = run('editor_state')
      vim.bo[buf].modified = false
      local clean = run('editor_state')
      vim.api.nvim_buf_delete(hidden, { force = true })
      vim.api.nvim_buf_delete(unloaded, { force = true })

      assert.is_truthy(state:find('(' .. buf .. ') [+]', 1, true))
      assert.is_nil(clean:find('(' .. buf .. ') [+]', 1, true))
      assert.is_nil(state:find('(' .. hidden .. ')', 1, true))
      assert.is_nil(state:find('(' .. unloaded .. ')', 1, true))
    end)

    it('reports the cursor 1-based and every listed buffer', function()
      vim.api.nvim_win_set_cursor(0, { 2, 3 })

      local state = run('editor_state')

      assert.is_truthy(state:find('cursor 2:4 of 3 lines', 1, true))
      assert.is_truthy(state:find('^cwd '))
      assert.is_truthy(state:find('\ntabs %(%* focus%):\n  1: win %d+ '))
    end)
  end)

  describe('buffer_read', function()
    it('numbers lines 1-based and inclusive', function()
      local out = run('buffer_read', { bufnr = buf, start_line = 2, end_line = 3 })

      assert.is_truthy(out:find('lines 2-3 of 3', 1, true))
      assert.is_truthy(out:find('\n2\tlocal y = x\n3\treturn y', 1, true))
      assert.is_falsy(out:find('local x = 1', 1, true))
    end)

    it('says when the buffer has unsaved changes', function()
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'changed' })

      assert.is_truthy(run('buffer_read', { bufnr = buf }):find('unsaved changes', 1, true))
    end)

    it('loads a file by path', function()
      local path = debug.getinfo(1, 'S').source:sub(2)

      assert.is_truthy(
        run('buffer_read', { path = path, end_line = 1 }):find('local tools = require(\'nvim_mcp.tools\')', 1, true)
      )
    end)

    it('fails on a path that does not exist', function()
      local ok, err = pcall(run, 'buffer_read', { path = '/nonexistent/agent_ui.lua' })

      eq(false, ok)
      assert.is_truthy(err:find('no buffer or file', 1, true))
    end)
  end)

  describe('definitions', function()
    before_each(function()
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        'local M = {}',
        '',
        'local function helper(a)',
        '  return a',
        'end',
        '',
        'function M.run(a)',
        '  return helper(a)',
        'end',
        '',
        'return M',
      })
      vim.bo[buf].filetype = 'lua'
    end)

    it('outlines a buffer with the lines of each definition', function()
      local out = run('outline', { bufnr = buf })

      assert.is_truthy(out:find('(11 lines)\n3-5 local function helper(a)\n7-9 function M.run(a)', 1, true))
    end)

    it('reads one definition by name', function()
      local out = run('buffer_read', { bufnr = buf, symbol = 'run' })

      assert.is_truthy(out:find('lines 7-9 of 11', 1, true))
      assert.is_truthy(vim.endswith(out, '\n7\tfunction M.run(a)\n8\t  return helper(a)\n9\tend'))
    end)

    it('says when a buffer has no definition of that name, or no syntax tree', function()
      local ok, err = pcall(run, 'buffer_read', { bufnr = buf, symbol = 'nope' })

      eq(false, ok)
      assert.is_truthy(err:find('no definition of nope', 1, true))

      ok, err = pcall(run, 'outline', { bufnr = vim.api.nvim_create_buf(false, true) })

      eq(false, ok)
      assert.is_truthy(err:find('no syntax tree', 1, true))
    end)
  end)

  describe('buffers the agent opens', function()
    it('keeps background reads and edits unlisted while preserving unsaved text', function()
      local read_path, edit_path = vim.fn.tempname() .. '.lua', vim.fn.tempname() .. '.lua'

      vim.fn.writefile({ 'a' }, read_path)
      vim.fn.writefile({ 'b' }, edit_path)
      run('buffer_read', { path = read_path })
      run('buffer_edit', { path = edit_path, old_string = 'b', new_string = 'c' })

      eq(false, vim.bo[vim.fn.bufnr(read_path)].buflisted)
      local edited = vim.fn.bufnr(edit_path)
      eq(false, vim.bo[edited].buflisted)
      eq(true, vim.bo[edited].modified)
      eq({ 'b' }, vim.fn.readfile(edit_path))
      eq({ 'c' }, lines(edited))

      run('buffer_save', { path = edit_path })

      eq(false, vim.bo[edited].buflisted)
      eq(false, vim.bo[edited].modified)
      eq({ 'c' }, vim.fn.readfile(edit_path))
    end)

    it('keeps new files unlisted and preserves the listing of a buffer the user opened', function()
      local path = vim.fn.tempname() .. '.lua'

      run('buffer_write', { path = path, content = 'return 1' })
      local created = vim.fn.bufnr(path)
      eq(false, vim.bo[created].buflisted)
      eq(true, vim.bo[created].modified)
      eq({ 'return 1' }, lines(created))

      vim.bo[buf].buflisted = true
      run('buffer_edit', { bufnr = buf, old_string = 'return y', new_string = 'return x' })
      run('buffer_write', { bufnr = buf, content = 'return 2' })

      eq(true, vim.bo[buf].buflisted)
      eq({ 'return 2' }, lines(buf))
    end)

    it('never reads a buffer whose name only contains the path', function()
      local path = vim.fn.tempname() .. '.lua'
      local other = vim.fn.bufadd(path .. '.bak')

      vim.fn.writefile({ 'on disk' }, path)
      vim.fn.bufload(other)
      vim.api.nvim_buf_set_lines(other, 0, -1, false, { 'other' })

      assert.is_truthy(run('buffer_read', { path = path }):find('on disk', 1, true))
    end)
  end)

  describe('edit reports', function()
    after_each(function()
      tools.observe_edits('spec', nil)
    end)

    it('tells observers what an edit and a write changed, and who asked', function()
      local seen = {}
      local path = vim.fn.tempname() .. '.lua'

      vim.api.nvim_buf_set_name(buf, path)
      tools.observe_edits('spec', function(caller, diff)
        seen[#seen + 1] = { caller, diff.old, diff.new, diff.path == vim.api.nvim_buf_get_name(buf) }
      end)

      tools.run('buffer_edit', { bufnr = buf, old_string = 'return y', new_string = 'return x' }, 'h1')
      tools.run('buffer_write', { bufnr = buf, content = 'one\ntwo\n' }, '')

      eq({
        { 'h1', 'return y', 'return x', true },
        { nil, 'local x = 1\nlocal y = x\nreturn x', 'one\ntwo', true },
      }, seen)
    end)
  end)

  describe('notes', function()
    after_each(function()
      tools.attach_notes('spec', nil)
    end)

    it('appends what a note source has for the caller to the tool result', function()
      local callers = {}

      tools.attach_notes('spec', function(caller)
        callers[#callers + 1] = caller or 'none'

        return caller == 'h1' and { '<user-steer>go left</user-steer>' } or nil
      end)

      local noted = tools.run('buffer_read', { bufnr = buf }, 'h1')
      local plain = tools.run('buffer_read', { bufnr = buf }, '')

      eq(plain .. '\n\n<user-steer>go left</user-steer>', noted)
      assert.falsy(plain:find('user-steer', 1, true))
      eq({ 'h1', 'none' }, callers)
    end)

    it('leaves a retry alone, so the note waits for the real result', function()
      tools.attach_notes('spec', function()
        return { 'never' }
      end)

      local entry = { name = 'spec_retry', risk = 'read', summary = 's', params = {} }

      entry.fn = function()
        return { [tools.RETRY] = 10 }
      end
      tools.register('spec_retry', { entry })

      local ok, value = pcall(tools.run, 'spec_retry', {}, 'h1')

      tools.unregister('spec_retry')

      eq(true, ok)
      eq({ [tools.RETRY] = 10 }, value)
    end)
  end)

  describe('an observer that fails', function()
    after_each(function()
      tools.observe_edits('broken', nil)
      tools.observe_edits('after', nil)
    end)

    it('is reported, and does not stop the edit or the other observers', function()
      local console = require('core.console')
      local original = console.warn
      local warnings, seen = {}, 0

      vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '.lua')

      console.warn = function(message)
        warnings[#warnings + 1] = message
      end
      tools.observe_edits('broken', function()
        error('boom')
      end)
      tools.observe_edits('after', function()
        seen = seen + 1
      end)

      local result = run('buffer_edit', { bufnr = buf, old_string = 'return y', new_string = 'return x' })

      console.warn = original

      assert.is_truthy(result:find('1 replacement', 1, true))
      eq(1, seen)
      eq(1, #warnings)
      assert.truthy(warnings[1]:find('broken', 1, true))
      assert.truthy(warnings[1]:find('boom', 1, true))
    end)
  end)

  describe('buffer_edit', function()
    it('replaces a unique match as one undo step and leaves the buffer unsaved', function()
      local result = run('buffer_edit', { bufnr = buf, old_string = 'local y = x', new_string = 'local y = x + 1' })

      eq({ 'local x = 1', 'local y = x + 1', 'return y' }, lines(buf))
      eq('edited bufnr ' .. buf .. ' lines 2-2 (1 replacement), unsaved', result)
      eq(true, vim.bo[buf].modified)

      vim.api.nvim_buf_call(buf, function()
        vim.cmd('silent undo')
      end)

      eq({ 'local x = 1', 'local y = x', 'return y' }, lines(buf))
    end)

    it('edits across lines', function()
      run('buffer_edit', { bufnr = buf, old_string = 'x = 1\nlocal y', new_string = 'x = 2\nlocal z' })

      eq({ 'local x = 2', 'local z = x', 'return y' }, lines(buf))
    end)

    it('refuses an ambiguous match unless replace_all', function()
      local ok, err = pcall(run, 'buffer_edit', { bufnr = buf, old_string = 'local', new_string = 'var' })

      eq(false, ok)
      assert.is_truthy(err:find('matches 2 times', 1, true))

      assert.is_truthy(
        run('buffer_edit', { bufnr = buf, old_string = 'local', new_string = 'var', replace_all = true }):find(
          '2 replacements',
          1,
          true
        )
      )
      eq({ 'var x = 1', 'var y = x', 'return y' }, lines(buf))
    end)

    it('treats the strings literally, not as patterns', function()
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'a.b(%1)' })

      run('buffer_edit', { bufnr = buf, old_string = '.b(%1)', new_string = '%2' })

      eq({ 'a%2' }, lines(buf))
    end)

    it('applies a batch in order, as one undo step', function()
      local result = run('buffer_edit', {
        bufnr = buf,
        edits = {
          { old_string = 'local x = 1', new_string = 'local x = 2' },
          { old_string = 'return y', new_string = 'return y + x' },
          { old_string = 'x = 2', new_string = 'x = 3' },
        },
      })

      eq({ 'local x = 3', 'local y = x', 'return y + x' }, lines(buf))
      eq('edited bufnr ' .. buf .. ' lines 1-3 (3 replacements, 3 edits), unsaved', result)

      vim.api.nvim_buf_call(buf, function()
        vim.cmd('silent undo')
      end)

      eq({ 'local x = 1', 'local y = x', 'return y' }, lines(buf))
    end)

    it('applies none of a batch when one edit fails, and says which', function()
      local ok, err = pcall(run, 'buffer_edit', {
        bufnr = buf,
        edits = {
          { old_string = 'local x = 1', new_string = 'local x = 2' },
          { old_string = 'nope', new_string = 'x' },
        },
      })

      eq(false, ok)
      assert.is_truthy(err:find('edit 2: old_string not found', 1, true))
      eq({ 'local x = 1', 'local y = x', 'return y' }, lines(buf))
      eq(false, vim.bo[buf].modified)
    end)

    it('tells observers about every edit of a batch', function()
      local seen = {}

      tools.observe_edits('spec', function(_, diff)
        seen[#seen + 1] = diff.new
      end)
      vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '.lua')
      run('buffer_edit', {
        bufnr = buf,
        edits = { { old_string = 'x = 1', new_string = 'x = 2' }, { old_string = 'return y', new_string = 'return x' } },
      })
      tools.observe_edits('spec', nil)

      eq({ 'x = 2', 'return x' }, seen)
    end)

    it('refuses an unclear request', function()
      for _, args in ipairs({
        {},
        { old_string = 'a' },
        { edits = {} },
        { old_string = 'a', new_string = 'b', edits = { { old_string = 'x', new_string = 'y' } } },
      }) do
        args.bufnr = buf
        eq(false, (pcall(run, 'buffer_edit', args)))
      end

      eq({ 'local x = 1', 'local y = x', 'return y' }, lines(buf))
    end)

    it('fails when old_string is missing', function()
      local ok, err = pcall(run, 'buffer_edit', { bufnr = buf, old_string = 'nope', new_string = 'x' })

      eq(false, ok)
      assert.is_truthy(err:find('old_string not found', 1, true))
    end)
  end)

  describe('buffer_write', function()
    it('replaces the whole buffer without a trailing empty line', function()
      run('buffer_write', { bufnr = buf, content = 'one\ntwo\n' })

      eq({ 'one', 'two' }, lines(buf))
      eq(true, vim.bo[buf].modified)
    end)

    it('creates a buffer for a new path without saving it', function()
      local path = vim.fn.tempname() .. '/new.lua'
      local result = run('buffer_write', { path = path, content = 'return 1' })

      assert.is_truthy(result:find(', 1 lines), unsaved', 1, true))
      eq({ 'return 1' }, lines(vim.fn.bufnr(path)))
      eq(nil, vim.uv.fs_stat(path))
    end)
  end)

  describe('buffer_save', function()
    it('writes the buffer to disk, creating directories', function()
      local path = vim.fn.tempname() .. '/dir/saved.lua'

      run('buffer_write', { path = path, content = 'return 2' })

      assert.is_truthy(run('buffer_save', { path = path }):find('^saved '))
      eq({ 'return 2' }, vim.fn.readfile(path))
    end)

    it('saves several files in one call', function()
      local dir = vim.fn.tempname()
      local first, second = dir .. '/a.lua', dir .. '/b.lua'

      run('buffer_write', { path = first, content = 'return 1' })
      run('buffer_write', { path = second, content = 'return 2' })

      local result = run('buffer_save', { paths = { first, second } })

      assert.is_truthy(result:find('a.lua, ', 1, true))
      assert.is_truthy(result:find('b.lua', 1, true))
      eq({ 'return 1' }, vim.fn.readfile(first))
      eq({ 'return 2' }, vim.fn.readfile(second))
    end)

    it('saves every path when a scheduled checktime runs under textlock during a write', function()
      local dir = vim.fn.tempname()
      local first, second = dir .. '/a.lua', dir .. '/b.lua'
      local Buffer = require('core.editor.Buffer')

      run('buffer_write', { path = first, content = 'return 1' })
      run('buffer_write', { path = second, content = 'return 2' })

      local first_buf, second_buf = vim.fn.bufnr(first), vim.fn.bufnr(second)
      local group = vim.api.nvim_create_augroup('BufferSaveLockedChecktime', { clear = true })

      vim.api.nvim_buf_attach(second_buf, false, {
        on_lines = function()
          vim.wait(30, function()
            return false
          end)
        end,
      })
      vim.api.nvim_create_autocmd('BufWritePre', {
        group = group,
        buffer = second_buf,
        callback = function()
          vim.schedule(function()
            Buffer(first_buf):checktime()
          end)
          vim.api.nvim_buf_set_text(second_buf, 0, 0, 0, 0, { '-- ' })
        end,
      })

      local result = run('buffer_save', { paths = { first, second } })

      assert.is_truthy(result:find('a.lua', 1, true))
      assert.is_truthy(result:find('b.lua', 1, true))
      eq({ 'return 1' }, vim.fn.readfile(first))
      eq({ '-- return 2' }, vim.fn.readfile(second))
      vim.wait(150)

      vim.api.nvim_del_augroup_by_id(group)
      vim.api.nvim_buf_delete(first_buf, { force = true })
      vim.api.nvim_buf_delete(second_buf, { force = true })
      vim.fn.delete(dir, 'rf')
    end)

    it('saves the other paths and reports the saved and failed ones when a write fails', function()
      local dir = vim.fn.tempname()
      local first, second = dir .. '/a.lua', dir .. '/b.lua'

      run('buffer_write', { path = first, content = 'return 1' })
      run('buffer_write', { path = second, content = 'return 2' })

      local group = vim.api.nvim_create_augroup('BufferSaveFail', { clear = true })

      vim.api.nvim_create_autocmd('BufWritePre', {
        group = group,
        buffer = vim.fn.bufnr(second),
        callback = function()
          error('refused to write')
        end,
      })

      local ok, err = pcall(run, 'buffer_save', { paths = { first, second } })

      eq(false, ok)
      assert.is_truthy(err:find('saved ', 1, true))
      assert.is_truthy(err:find('a.lua', 1, true))
      assert.is_truthy(err:find('failed ', 1, true))
      assert.is_truthy(err:find('b.lua', 1, true))
      assert.is_truthy(err:find('refused to write', 1, true))
      eq({ 'return 1' }, vim.fn.readfile(first))

      vim.api.nvim_del_augroup_by_id(group)
      vim.fn.delete(dir, 'rf')
    end)

    it('saves nothing when one of the paths names no file', function()
      local dir = vim.fn.tempname()
      local path = dir .. '/a.lua'

      run('buffer_write', { path = path, content = 'return 1' })

      assert.has_error(function()
        run('buffer_save', { paths = { path, dir .. '/missing.lua' } })
      end)
      eq(nil, vim.uv.fs_stat(path))
    end)
  end)

  describe('open and cursor_set', function()
    it('opens a file in a new tab at a line and focuses it', function()
      local tabs = #vim.api.nvim_list_tabpages()
      local path = debug.getinfo(1, 'S').source:sub(2)

      local result = run('open', { path = path, line = 3 })

      eq(tabs + 1, #vim.api.nvim_list_tabpages())
      local opened, win = result:match('%(bufnr (%d+), win (%d+)%)$')

      eq(3, vim.api.nvim_win_get_cursor(tonumber(win))[1])
      assert.is_truthy(run('editor_state'):find('bufnr ' .. opened .. ',', 1, true))
    end)

    it('moves the cursor 1-based', function()
      assert.is_truthy(run('cursor_set', { line = 2, col = 3 }):find('^cursor 2:3 in win '))

      eq({ 2, 2 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  describe('show and hide', function()
    local dir = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':h')
    local guides = require('ui.guides')

    after_each(function()
      run('hide')
      vim.cmd('silent! only!')
    end)

    it('opens a symbol beside the chat as numbered steps, keeping focus', function()
      local here = vim.api.nvim_get_current_win()

      local out = run('show', {
        spots = {
          { at = dir .. '/outline.lua#outline.find', note = 'match a symbol' },
          { at = '#outline.span' },
        },
      })

      eq(here, vim.api.nvim_get_current_win())
      eq(2, #vim.api.nvim_tabpage_list_wins(0))
      assert.is_truthy(out:find('^1%. code .-outline%.lua:%d+%-%d+  match a symbol\n2%. code .-outline%.lua:%d+%-%d+$'))
      eq(2, #guides.list('agent'))
    end)

    it('keeps temporary code panes out of the buffer list after hiding them', function()
      local path = vim.fn.tempname() .. '.lua'
      vim.fn.writefile({ 'return 1' }, path)

      run('show', { spots = { { at = path } } })

      local shown = vim.fn.bufnr(path)
      eq(false, vim.bo[shown].buflisted)
      eq({ 'return 1' }, lines(shown))
      eq(1, #vim.fn.win_findbuf(shown))

      run('hide')

      eq(false, vim.bo[shown].buflisted)
      eq(0, #vim.fn.win_findbuf(shown))
    end)

    it('puts a second file in the peek pane and paints a third', function()
      local out = run('show', {
        spots = {
          { at = dir .. '/outline.lua:3' },
          { at = dir .. '/spots.lua:1-2' },
          { at = dir .. '/run.lua' },
        },
      })

      eq(3, #vim.api.nvim_tabpage_list_wins(0))
      assert.is_truthy(out:find('2%. peek .-spots%.lua:1%-2'))
      assert.is_truthy(out:find('3%. painted .-run%.lua:1%-1'))
    end)

    it('replaces the last guides unless asked to keep them', function()
      run('show', { spots = { { at = dir .. '/outline.lua:1' }, { at = dir .. '/outline.lua:2' } } })
      run('show', { spots = { { at = dir .. '/outline.lua:3', note = 'c' } } })

      eq(1, #guides.list('agent'))

      run('show', { spots = { { at = dir .. '/outline.lua:4', note = 'd' } }, keep = true })

      eq(2, #guides.list('agent'))
    end)

    it('shows what it can and names the spots it could not find', function()
      local out =
        run('show', { spots = { { at = dir .. '/outline.lua#no_such_thing' }, { at = dir .. '/outline.lua:1' } } })

      assert.is_truthy(
        out:find('^1%. code .-outline%.lua:1%-1\nfailed: ".-#no_such_thing": no definition of no_such_thing$')
      )
    end)

    it('lists panes and guides in editor_state, and hide clears both', function()
      run('show', { spots = { { at = dir .. '/outline.lua:3', note = 'here' } } })

      local state = run('editor_state')

      assert.is_truthy(state:find('pane code: .-outline%.lua:3 %(win %d+%)'))
      assert.is_truthy(state:find('guides: 1 painted', 1, true))
      eq('cleared 1 guide, closed 1 pane', run('hide'))
      eq(1, #vim.api.nvim_tabpage_list_wins(0))
    end)
  end)

  describe('diagnostics and lsp', function()
    it('reports diagnostics 1-based', function()
      vim.diagnostic.set(vim.api.nvim_create_namespace('tools_spec'), buf, {
        { lnum = 1, col = 2, message = 'boom', severity = vim.diagnostic.severity.ERROR },
      })

      local out = run('diagnostics', { bufnr = buf })

      assert.is_truthy(out:find('  2:3: ERROR boom', 1, true))
    end)

    it('fails clearly when no language server is attached', function()
      local ok, err = pcall(run, 'lsp_hover', { bufnr = buf, line = 1 })

      eq(false, ok)
      assert.is_truthy(err:find('no language server attached', 1, true))
    end)

    it('converts LSP locations to 1-based positions', function()
      eq(
        { { path = '/a.lua', line = 3, col = 5 } },
        tools.locations({
          uri = 'file:///a.lua',
          range = { start = { line = 2, character = 4 }, ['end'] = { line = 2, character = 6 } },
        })
      )
      eq(1, #tools.locations({
        { targetUri = 'file:///b.lua', targetSelectionRange = { start = { line = 0, character = 0 } } },
      }))
    end)
  end)

  describe('exec', function()
    before_each(function()
      require('nvim_mcp.script').reset()
    end)

    it('runs a multi-line script and returns printed output and values', function()
      local code = table.concat({
        'local items = {}',
        'for i = 1, 2 do',
        '  items[#items + 1] = i',
        'end',
        'print("built", #items)',
        'return items',
      }, '\n')

      eq('built\n2\n{ 1, 2 }', run('lua', { code = code }))
      eq('', run('lua', { code = 'local _ = 1' }))
    end)

    it('reports a runtime error with a traceback into the script', function()
      local ok, err = pcall(run, 'lua', { code = 'local function inner()\n  error("bad")\nend\ninner()' })

      eq(false, ok)
      assert.is_truthy(err:find('script:2: bad', 1, true))
      assert.is_truthy(err:find('stack traceback:', 1, true))
      assert.is_falsy(err:find('nvim_mcp/tools', 1, true))
    end)

    it('reports a syntax error', function()
      local ok, err = pcall(run, 'lua', { code = 'return (' })

      eq(false, ok)
      assert.is_truthy(err:find('syntax error: script:1', 1, true))
    end)

    it('keeps globals between scripts without touching _G', function()
      run('lua', { code = 'helper = function(x) return x * 2 end' })

      eq('42', run('lua', { code = 'return helper(21)' }))
      eq(nil, rawget(_G, 'helper'))
      eq(true, run('lua', { code = 'return vim ~= nil' }) == 'true')
    end)

    it('leaves the real print alone', function()
      local original = print

      run('lua', { code = 'print("x")' })
      pcall(run, 'lua', { code = 'print("x") error("y")' })

      eq(original, print)
    end)

    it('stops a runaway script at its timeout', function()
      local ok, err = pcall(run, 'lua', { code = 'while true do end', timeout_ms = 50 })

      eq(false, ok)
      assert.is_truthy(err:find('script timed out after 50 ms', 1, true))
      eq('1', run('lua', { code = 'return 1' }))
    end)

    it('runs an Ex command and returns its output', function()
      eq('42', run('ex', { command = 'echo 42' }))
    end)
  end)
  describe('registry', function()
    local function entry(name, fn)
      return {
        name = name,
        risk = 'read',
        summary = 'test tool',
        params = { { name = 'n', type = require('core.schema').int(), optional = true } },
        fn = fn or function(args, ctx)
          return { n = args.n, caller = ctx.caller }
        end,
      }
    end

    after_each(function()
      tools.unregister('spec')
    end)

    it('lists the built-in toolsets in order', function()
      local names = vim.tbl_map(function(e)
        return e.name
      end, tools.entries())

      eq('editor_state', names[1])
      eq('git_run', names[#names])
    end)

    it('runs a registered tool with validated arguments and the caller', function()
      tools.register('spec', { entry('spec_echo') })

      eq({ n = 3, caller = 'h4' }, tools.run('spec_echo', { n = '3' }, 'h4'))
      eq({ n = nil, caller = nil }, tools.run('spec_echo', {}, ''))
      eq('read', tools.risk('spec_echo'))
    end)

    it('replaces a toolset of the same name and removes it', function()
      tools.register('spec', { entry('spec_one') })
      tools.register('spec', { entry('spec_two') })

      eq(nil, tools.risk('spec_one'))
      eq('read', tools.risk('spec_two'))

      tools.unregister('spec')

      eq(nil, tools.risk('spec_two'))
    end)

    it('refuses malformed tools and names another toolset has', function()
      local bad = entry('spec_bad')
      bad.risk = 'maybe'

      eq(false, pcall(tools.register, 'spec', { bad }))
      eq(false, pcall(tools.register, 'spec', { entry('buffer_read') }))
      eq(false, pcall(tools.register, 'spec', { entry('spec_x'), entry('spec_x') }))
    end)

    it('gives the server definitions it can receive over RPC', function()
      tools.register('spec', { entry('spec_echo') })

      local found

      for _, definition in ipairs(tools.definitions()) do
        eq(nil, definition.fn)
        if definition.name == 'spec_echo' then found = definition end
      end

      eq(
        { name = 'spec_echo', kind = 'editor', risk = 'read', summary = 'test tool', params = entry('x').params },
        found
      )
      eq(found, vim.mpack.decode(vim.mpack.encode(found)))
    end)
  end)
end)
