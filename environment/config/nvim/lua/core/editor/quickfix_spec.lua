local quickfix = require('core.editor.quickfix')

local eq = assert.are.same

describe('core.editor.quickfix:', function()
  after_each(function()
    vim.cmd('silent! cclose')
    vim.fn.setqflist({}, 'r')
  end)

  it('fills the quickfix list with titled locations and reads them back', function()
    local path = vim.fn.tempname()

    vim.fn.writefile({ 'a', 'b', 'c' }, path)

    eq(
      2,
      quickfix.set(
        { { path = path, line = 2, text = 'second' }, { path = path, line = 3, col = 2 } },
        { title = 'edits' }
      )
    )

    local list = quickfix.get()

    path = vim.fn.resolve(path)
    list.items[1].path = vim.fn.resolve(list.items[1].path)
    list.items[2].path = vim.fn.resolve(list.items[2].path)

    eq('edits', list.title)
    eq({ path = path, line = 2, col = 1, text = 'second' }, list.items[1])
    eq({ path = path, line = 3, col = 2, text = '' }, list.items[2])
    os.remove(path)
  end)

  it('opens the quickfix window when asked', function()
    quickfix.set({}, { title = 'empty', open = true })

    local found = false

    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == 'quickfix' then found = true end
    end

    eq(true, found)
  end)

  it('returns an empty path for bufferless quickfix entries instead of the current buffer name', function()
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_name(buf, '/tmp/current-file-should-not-leak.txt')
    vim.api.nvim_set_current_buf(buf)
    vim.fn.setqflist({ { bufnr = 0, lnum = 1, col = 1, text = 'note only' } }, 'r')

    local list = quickfix.get()

    eq('', list.items[1].path)
    eq('note only', list.items[1].text)
    assert.is_nil(quickfix.get_entry(999999, 1))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
