local object = require('core.utils.object')
local fs = require('core.system.fs')
local Timer = require('core.Timer')
local settings = require('agent_ui.settings.skills')
local SkillSync = require('agent_ui.features.SkillSync')

local eq = assert.are.same

describe('agent_ui.features.SkillSync:', function()
  local dir, log, saved

  local function runs()
    return #(fs.read_file(log) or {})
  end

  local function sync_until(count)
    return Timer.wait(5000, function()
      return runs() >= count
    end, 10)
  end

  before_each(function()
    saved = object.deep_copy(settings.data)
    dir = vim.fn.tempname()
    log = dir .. '.log'
    vim.fn.mkdir(dir .. '/skills', 'p')
    vim.fn.writefile({ 'description: a' }, dir .. '/skills/a.yml')
    settings:assign({ artifacts = dir, command = { 'sh', '-c', 'echo x >> ' .. log } })
  end)

  after_each(function()
    settings.data = saved
    vim.fn.delete(dir, 'rf')
    vim.fn.delete(log)
  end)

  it('exports once for an unchanged tree and again when an artifact changes', function()
    local feature = SkillSync()

    feature:sync()
    eq(true, sync_until(1))
    feature:sync()
    Timer.wait(100, function()
      return false
    end, 10)
    eq(1, runs())

    vim.fn.writefile({ 'description: b, longer' }, dir .. '/skills/a.yml')
    feature:sync()
    eq(true, sync_until(2))
  end)

  it('does nothing when the command is not installed', function()
    settings:assign({ command = { 'tin-not-installed-xyz' } })
    SkillSync():sync()
    eq(0, runs())
  end)

  it('syncs on a session start once however often it is registered, and not after cleanup', function()
    local session_store = require('agent_ui.session.store')
    local feature = SkillSync()

    feature:register_events():register_events()
    sync_until(1)

    local before = runs()

    session_store.dispatch(session_store.EVENT.start, {})
    vim.wait(300)
    eq(before, runs())

    vim.fn.writefile({ 'description: changed' }, dir .. '/skills/a.yml')
    session_store.dispatch(session_store.EVENT.start, {})
    eq(true, sync_until(before + 1))

    feature:cleanup()
    feature:cleanup()
    vim.fn.writefile({ 'description: changed again' }, dir .. '/skills/a.yml')
    session_store.dispatch(session_store.EVENT.start, {})
    vim.wait(300)
    eq(before + 1, runs())
  end)

  it('retries after a failing sync instead of committing the failed stamp', function()
    settings:assign({ artifacts = dir, command = { 'sh', '-c', 'echo fail >> ' .. log .. '; exit 1' } })
    local feature = SkillSync()

    feature:sync()
    eq(true, sync_until(1))

    feature:sync()
    eq(true, sync_until(2))
  end)
end)
