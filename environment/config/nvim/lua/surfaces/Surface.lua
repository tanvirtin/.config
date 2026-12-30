local Object = require('core.Object')
local console = require('core.console')
local commands = require('surfaces.commands')

local Surface = Object:extend()

function Surface:constructor(opts)
  return {
    id = nil,
    kind = opts.kind,
    title = opts.title or opts.kind,
    owner = opts.owner,
    state = 'opening',
    _listeners = {},
    _view = nil,
  }
end

function Surface:emit(event, ...)
  for _, fn in ipairs(self._listeners[event] or {}) do
    local ok, err = pcall(fn, ...)

    if not ok then
      console.notify_now('surface ' .. tostring(self.id) .. ' ' .. event .. ': ' .. tostring(err), 'warn')
    end
  end
end

Surface.is_open = commands.is_open
Surface.set_state = commands.set_state
Surface.close = commands.close
Surface.describe = commands.describe
Surface.commands = commands.commands
Surface._find_command = commands.find_command
Surface.command = commands.command
Surface.usage = commands.usage

function Surface:open()
  error('Surface:open() must be implemented by ' .. tostring(self.kind))
end

function Surface:snapshot()
  error('Surface:snapshot() must be implemented by ' .. tostring(self.kind))
end

Surface.COMMANDS = {
  close = {
    summary = 'Close it.',
    params = {},
    run = function(self)
      self:close()
    end,
  },
}

function Surface:on(event, fn)
  self._listeners[event] = self._listeners[event] or {}
  table.insert(self._listeners[event], fn)

  return self
end

return Surface
