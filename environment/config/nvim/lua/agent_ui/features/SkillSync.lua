local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local event = lazy('core.event')
local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local console = lazy('core.console')
local process = lazy('core.system.process')
local FileWatch = lazy('core.system.FileWatch')
local settings = lazy('agent_ui.settings.skills')
local session_store = lazy('agent_ui.session.store')

local SkillSync = Object:extend()

SkillSync.GROUP = 'agent_ui_skills'

SkillSync.STATE = { idle = 'idle', running = 'running', running_dirty = 'running_dirty', disposed = 'disposed' }

function SkillSync:constructor()
  return { _group = nil, _dispose = nil, _stamp = nil, _state = SkillSync.STATE.idle }
end

function SkillSync:artifacts()
  return fs.expand(settings:get('artifacts'))
end

function SkillSync:stamp()
  local parts = {}

  for _, path in ipairs(fs.glob(fs.joinpath(self:artifacts(), '**', '*.yml'))) do
    parts[#parts + 1] = path .. '=' .. FileWatch.fingerprint(path)
  end

  return table.concat(parts, '|')
end

function SkillSync:sync()
  local command = settings:get('command')

  if self._state == SkillSync.STATE.disposed or fs.exepath(command[1]) == '' then return self end

  if self._state == SkillSync.STATE.running or self._state == SkillSync.STATE.running_dirty then
    self._state = SkillSync.STATE.running_dirty
    return self
  end

  local stamp = self:stamp()

  if stamp == self._stamp then return self end

  self._state = SkillSync.STATE.running

  process.system(command, { text = true }, function(result)
    Timer.schedule(function()
      if self._state == SkillSync.STATE.disposed then return end

      local dirty = self._state == SkillSync.STATE.running_dirty

      self._state = SkillSync.STATE.idle

      if result.code == 0 then
        self._stamp = stamp
      else
        console.debug.error('skill sync: ' .. (result.stderr or result.stdout or ''))
      end

      if dirty then self:sync() end
    end)
  end)

  return self
end

function SkillSync:cleanup()
  if self._group then self._group.dispose() end
  if self._dispose then self._dispose() end

  self._group, self._dispose = nil, nil
  self._state = SkillSync.STATE.disposed
end

function SkillSync:register_events()
  self:cleanup()
  self._state = SkillSync.STATE.idle

  self._group = event.augroup(SkillSync.GROUP)
  self._group
    .on('FocusGained', function()
      self:sync()
    end)
    .on('BufWritePost', function()
      self:sync()
    end, { pattern = self:artifacts() .. '/*' })
  self._dispose = session_store.on(session_store.EVENT.start, function()
    self:sync()
  end)

  Timer.defer(0, function()
    self:sync()
  end)

  return self
end

return SkillSync
