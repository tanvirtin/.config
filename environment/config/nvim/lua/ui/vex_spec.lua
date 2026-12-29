local vex = require('ui.vex')

describe('ui.vex:', function()
  after_each(function()
    vex.stop_statusline()
    vex.stop_plugins()
  end)

  it('loads the compiled bytecode bundle and exposes all production modules', function()
    local bundle, err = vex.load_bundle()
    assert.is_nil(err)
    assert.is_table(bundle)
    assert.are.equal('1 rule', bundle['std.primitives'].format_count(1, 'rule', 'rules'))
    assert.are.equal('3 rules', bundle['std.primitives'].format_count(3, 'rule', 'rules'))
    assert.is_table(bundle['plugins.statusline'].EditorStatusline)
    assert.is_table(bundle['plugins.diagnostics'].DiagnosticsPopup)
    assert.is_table(bundle['plugins.permissions'].PermissionsStore)
    assert.is_table(bundle['plugins.permissions'].PermissionsPopup)
  end)

  it('activates and deactivates popup plugins and statusline cleanly', function()
    local activated, err = vex.activate_plugins()
    assert.is_nil(err)
    assert.are.same({ 'DiagnosticsPopup', 'PermissionsPopup' }, activated)

    local prev_sl = vim.o.statusline
    local handle, sl_err = vex.activate_statusline()
    assert.is_nil(sl_err)
    assert.is_table(handle)
    assert.truthy(vim.o.statusline:find('__VEX_STATUSLINES.EditorStatusline', 1, true))

    vex.stop_statusline()
    assert.are.equal(prev_sl, vim.o.statusline)
  end)

  it('rebuilds and reloads the bytecode bundle without breaking active plugins', function()
    assert.is_truthy(vex.activate_plugins())
    local reloaded, err = vex.reload()
    assert.is_nil(err)
    assert.is_table(reloaded)
    assert.are.equal(2, #vex._active_plugins)
  end)

  it('keeps Lua controllers distinct from bundled Vex views', function()
    vex.install_loader()
    local controller = require('agent_ui.transcript.status_line')
    local view = assert(vex.get_module('agent_ui.transcript.status_line'))
    assert.is_function(controller.lines)
    assert.are_not.equal(controller, view)
  end)

  it('resolves hierarchical .vex modules via package.loaders without Lua files on disk', function()
    local prev_clipboard = vim.o.clipboard
    vex.install_loader()
    vex._bundle = nil
    package.loaded['config.jit'] = nil
    package.loaded['config.diagnostics'] = nil
    package.loaded['config.options'] = nil
    package.loaded['vim.fs'] = nil

    assert.is_table(require('config.jit'))
    assert.is_table(require('config.diagnostics'))
    assert.is_table(require('config.options'))
    assert.are.equal(',', vim.g.mapleader)
    assert.are.equal(2, vim.o.tabstop)
    vim.o.clipboard = prev_clipboard
  end)
end)
