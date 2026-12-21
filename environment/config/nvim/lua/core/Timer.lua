local lazy = require('core.lazy')

local Object = lazy('core.Object')

local Timer = Object:extend()

function Timer:constructor()
  return { _handle = nil, _generation = 0 }
end

function Timer:_ensure()
  if not self._handle or self._handle:is_closing() then self._handle = vim.uv.new_timer() end

  return self._handle
end

function Timer:start(ms, repeat_ms, callback)
  local handle = self:_ensure()

  self._generation = self._generation + 1
  local gen = self._generation

  handle:stop()
  handle:start(
    ms,
    repeat_ms or 0,
    vim.schedule_wrap(function()
      if self._generation == gen then callback() end
    end)
  )

  return self
end

function Timer:after(ms, callback)
  return self:start(ms, 0, callback)
end

function Timer:every(ms, callback)
  return self:start(ms, ms, callback)
end

function Timer:stop()
  self._generation = self._generation + 1
  if self._handle and not self._handle:is_closing() then self._handle:stop() end

  return self
end

function Timer:is_active()
  return self._handle ~= nil and not self._handle:is_closing() and self._handle:is_active()
end

function Timer:close()
  self._generation = self._generation + 1
  if self._handle and not self._handle:is_closing() then
    self._handle:stop()
    self._handle:close()
  end

  self._handle = nil

  return self
end

function Timer.now()
  return vim.uv.now()
end

function Timer.hrtime()
  return vim.uv.hrtime()
end

function Timer.defer(ms, callback)
  vim.defer_fn(callback, ms)
end

function Timer.fast()
  return vim.in_fast_event()
end

function Timer.schedule(callback)
  vim.schedule(callback)
end

function Timer.wait(ms, condition, interval)
  return vim.wait(ms, condition, interval)
end

return Timer
