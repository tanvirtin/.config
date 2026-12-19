local Window = require('core.editor.Window')
local links = require('agent_ui.transcript.view.links')

local eq = assert.are.same

describe('agent_ui.transcript.view.links:', function()
  local dir

  before_each(function()
    links.clear_cache()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/lua', 'p')
    vim.fn.writefile({ 'one', 'two', 'three' }, dir .. '/lua/a.lua')
  end)

  after_each(function()
    vim.fn.delete(dir, 'rf')
  end)

  it('resolves nvim:// file links, with a line, relative to the session directory', function()
    eq({ path = dir .. '/lua/a.lua', line = 2 }, links.resolve('link', 'nvim://file/lua/a.lua#L2', dir))
    eq(true, links.resolve('link', 'nvim://file/lua/gone.lua', dir).missing)
  end)

  it('resolves buffer links, urls and plain paths', function()
    local buf = vim.api.nvim_create_buf(false, true)

    eq({ bufnr = buf }, links.resolve('link', 'nvim://buf/' .. buf, dir))
    eq({ url = 'https://x.dev' }, links.resolve('link', 'https://x.dev', dir))
    eq({ path = dir .. '/lua/a.lua', line = 3 }, links.resolve('link', 'lua/a.lua:3', dir))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('treats code spans as links only when they name a file that exists', function()
    eq({ path = dir .. '/lua/a.lua', line = 3 }, links.resolve('code', 'lua/a.lua:3', dir))
    assert.is_nil(links.resolve('code', 'lua/missing.lua', dir))
    assert.is_nil(links.resolve('code', 'local x = 1', dir))
    assert.is_nil(links.resolve('code', 'x', dir))
  end)

  it('never resolves or opens a directory as a file', function()
    assert.is_nil(links.resolve('link', 'lua', dir))
    eq(false, links.open({ path = dir .. '/lua' }))
  end)

  it('opens transcript file and buffer links in the same window', function()
    vim.cmd('tabnew')
    local window = Window.get_current()
    local original = window:get_buffer()
    local tabs = #vim.api.nvim_list_tabpages()

    eq(true, links.open({ path = dir .. '/lua/a.lua', line = 2 }, window))
    eq(2, window:get_cursor()[1])
    eq(vim.uv.fs_realpath(dir .. '/lua/a.lua'), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
    eq(true, links.open({ bufnr = original.bufnr }, window))
    eq(original.bufnr, vim.api.nvim_get_current_buf())
    eq({ window.win_id }, vim.api.nvim_tabpage_list_wins(0))
    eq(tabs, #vim.api.nvim_list_tabpages())
    vim.cmd('tabclose')
  end)

  it('opens a file in a new tab at its line', function()
    local tabs = #vim.api.nvim_list_tabpages()

    eq(true, links.open({ path = dir .. '/lua/a.lua', line = 2 }))
    eq(tabs + 1, #vim.api.nvim_list_tabpages())
    eq(vim.uv.fs_realpath(dir .. '/lua/a.lua'), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
    eq(2, vim.api.nvim_win_get_cursor(0)[1])
    eq(false, links.open({ path = 'x', missing = true }))
    vim.cmd('tabclose')
  end)
end)
