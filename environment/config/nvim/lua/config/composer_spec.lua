local composer = require('config.composer')

describe('composer shortcuts', function()
  local buf

  before_each(function()
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('releases both shortcuts when an editor buffer becomes a plugin panel', function()
    composer.attach({ buf = buf })
    for _, key in ipairs({ '<leader>a', '<leader>i' }) do
      assert.are.equal(composer.open, vim.fn.maparg(key, 'n', false, true).callback)
      assert.are.equal(composer.open, vim.fn.maparg(key, 'x', false, true).callback)
    end

    vim.bo[buf].buftype = 'nofile'
    vim.bo[buf].filetype = 'unknown_panel'
    composer.attach({ buf = buf })
    for _, mode in ipairs({ 'n', 'x', 't' }) do
      assert.are.same({}, vim.api.nvim_buf_get_keymap(buf, mode))
    end
  end)

  it('preserves a plugin mapping on attach and detach', function()
    vim.bo[buf].buftype = 'nofile'
    vim.bo[buf].filetype = 'neo-tree'
    vim.keymap.set('n', '<leader>a', 'gg', { buffer = buf })
    composer.attach({ buf = buf })
    assert.are.equal('gg', vim.fn.maparg('<leader>a', 'n'))
    assert.are.equal(composer.open, vim.fn.maparg('<leader>i', 'n', false, true).callback)

    vim.bo[buf].filetype = 'another_panel'
    composer.attach({ buf = buf })
    assert.are.equal('gg', vim.fn.maparg('<leader>a', 'n'))
  end)
end)
