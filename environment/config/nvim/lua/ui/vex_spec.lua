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

  it('resumes suspended Vex tasks on the main loop', function()
    local runtime = assert(vex.load_bundle())['std.async']
    local task = runtime.spawn_task(function()
      runtime.await_val(runtime.sleep_ms(5))
      return not vim.in_fast_event()
    end)
    assert.are.equal('pending', task.state)
    assert.is_true(runtime.run_sync(task))
    assert.are.equal('resolved', task.state)
  end)

  it('cancels a superseded derive and publishes only the latest result', function()
    local runtime = assert(vex.load_bundle())['std.async']
    local updates = 0
    local source = runtime.create_derive(function(selected)
      return runtime.spawn_task(function()
        runtime.await_val(runtime.sleep_ms(selected == 'old' and 60000 or 5))
        return selected
      end)
    end, function()
      updates = updates + 1
    end, 2, 0, false)
    runtime.select_key(source, 'old')
    local old = source.pending
    runtime.select_key(source, 'new')
    assert.are.equal('cancelled', old.state)
    assert.is_true(vim.wait(1000, function()
      return source.phase == 'ready'
    end, 1))
    assert.are.equal('new', source.value)
    assert.are.equal(3, updates)
    runtime.unmount_derive(source)
  end)

  it('closes the pending timer when its parent task is cancelled', function()
    local runtime = assert(vex.load_bundle())['std.async']
    local event = require('core.event')
    local defer = event.defer
    local timer
    event.defer = function(callback, ms)
      timer = defer(callback, ms)
      return timer
    end
    local ok, child = pcall(runtime.sleep_ms, 60000)
    event.defer = defer
    assert.is_true(ok)
    assert.is_false(timer:is_closing())
    local task = runtime.spawn_task(function()
      runtime.await_val(child)
    end)
    runtime.cancel_task(task)
    runtime.cancel_task(task)
    assert.is_true(timer:is_closing())
    assert.are.equal('cancelled', child.state)
    assert.are.equal('cancelled', task.state)
    assert.are.equal(0, #child.cancels)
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
