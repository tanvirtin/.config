local eq = assert.are.same

local fs = require('core.system.fs')
local plugins = require('ui.pact.plugins')

describe('ui.pact.plugins:', function()
  after_each(function()
    plugins.unload_all()
  end)

  it(
    'loads a standalone .pact plugin, hot-reloads valid edits, preserves live plugin on error, and cleans up',
    function()
      local prev_stl = vim.o.statusline
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        'statusline HotStatus {',
        '  <svg>',
        '    <text>',
        '      <tspan fill="UiTitle">v1:</tspan>',
        '      <tspan fill="UiNormal">{editor.buffer.name}</tspan>',
        '    </text>',
        '  </svg>',
        '}',
      })

      local ok, test_err = pcall(function()
        local entry, err = plugins.load(tmp)
        assert.is_nil(err)
        assert.is_table(entry)
        assert.is_truthy(vim.api.nvim_eval_statusline(vim.o.statusline, {}).str:find('v1:', 1, true))

        local initial_autocmds = #vim.api.nvim_get_autocmds({ group = 'PactStatusline_HotStatus' })
        assert.is_true(initial_autocmds > 0)

        fs.write_file(tmp, {
          'statusline HotStatus {',
          '  <svg>',
          '    <text>{editor.buffer.modifed}</text>',
          '  </svg>',
          '}',
        })
        local bad_ok, bad_err = plugins.reload(tmp)
        assert.is_false(bad_ok)
        assert.is_truthy(bad_err and bad_err:find('unknown field \'modifed\'', 1, true))
        assert.is_truthy(vim.api.nvim_eval_statusline(vim.o.statusline, {}).str:find('v1:', 1, true))
        eq(initial_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_HotStatus' }))

        fs.write_file(tmp, {
          'statusline HotStatus {',
          '  <svg>',
          '    <text>',
          '      <tspan fill="UiTitle">v2:</tspan>',
          '      <tspan fill="UiNormal">{editor.buffer.name}</tspan>',
          '    </text>',
          '  </svg>',
          '}',
        })
        local good_ok, good_err = plugins.reload(tmp)
        assert.is_true(good_ok, good_err)
        assert.is_truthy(vim.api.nvim_eval_statusline(vim.o.statusline, {}).str:find('v2:', 1, true))
        eq(initial_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_HotStatus' }))

        local unloaded, unload_err = plugins.unload(tmp)
        assert.is_true(unloaded, unload_err)
        eq(prev_stl, vim.o.statusline)
        eq(0, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_HotStatus' }))
      end)

      plugins.unload_all()
      fs.remove_file(tmp)
      assert.is_true(ok, test_err)
    end
  )

  it('auto-discovers and activates all .pact plugins in a directory', function()
    local dir = fs.tmpname() .. '_dir'
    vim.fn.mkdir(dir, 'p')
    local popup_file = fs.joinpath(dir, 'auto_diag.pact')
    fs.write_file(popup_file, {
      'popup AutoDiag(title = "Auto", command = "PactAutoDiagTest") {',
      '  <svg>',
      '    <text fill="UiMuted">ready</text>',
      '  </svg>',
      '}',
    })

    local ok, test_err = pcall(function()
      local report = plugins.load_dir(dir)
      eq(1, #report.loaded)
      eq(0, #report.errors)
      assert.is_not_nil(vim.api.nvim_get_commands({})['PactAutoDiagTest'])
      eq(1, #plugins.list())
    end)

    plugins.unload_all()
    assert.is_nil(vim.api.nvim_get_commands({})['PactAutoDiagTest'])
    vim.fn.delete(dir, 'rf')
    assert.is_true(ok, test_err)
  end)
end)
