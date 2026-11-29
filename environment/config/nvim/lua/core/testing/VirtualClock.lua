local Timer = require('core.Timer')

local VirtualClock = {}

VirtualClock.__index = VirtualClock

VirtualClock.START = 1000000

local PATCHED = { 'now', 'defer', 'start', 'after', 'every', 'stop', 'close', 'is_active' }

function VirtualClock.install(start)
  local clock = setmetatable({ time = start or VirtualClock.START, timers = {}, serial = 0, saved = {} }, VirtualClock)

  for _, name in ipairs(PATCHED) do
    clock.saved[name] = Timer[name]
  end

  Timer.now = function()
    return clock.time
  end

  Timer.defer = function(ms, callback)
    clock:_arm({}, ms, 0, callback)
  end

  Timer.start = function(self, ms, repeat_ms, callback)
    clock:_arm(self, ms, repeat_ms or 0, callback)

    return self
  end

  Timer.after = function(self, ms, callback)
    return self:start(ms, 0, callback)
  end

  Timer.every = function(self, ms, callback)
    return self:start(ms, ms, callback)
  end

  Timer.stop = function(self)
    clock:_disarm(self)

    return self
  end

  Timer.close = Timer.stop

  Timer.is_active = function(self)
    return clock:_find(self) ~= nil
  end

  return clock
end

function VirtualClock:uninstall()
  for name, original in pairs(self.saved) do
    Timer[name] = original
  end

  self.timers = {}
end

function VirtualClock:_find(owner)
  for _, timer in ipairs(self.timers) do
    if timer.owner == owner then return timer end
  end
end

function VirtualClock:_disarm(owner)
  for index = #self.timers, 1, -1 do
    if self.timers[index].owner == owner then table.remove(self.timers, index) end
  end
end

function VirtualClock:_arm(owner, ms, repeat_ms, callback)
  self:_disarm(owner)
  self.serial = self.serial + 1
  self.timers[#self.timers + 1] =
    { owner = owner, due = self.time + ms, every = repeat_ms, callback = callback, order = self.serial }
end

function VirtualClock:pending()
  return #self.timers
end

function VirtualClock:_next(limit)
  local first

  for _, timer in ipairs(self.timers) do
    if
      timer.due <= limit
      and (not first or timer.due < first.due or (timer.due == first.due and timer.order < first.order))
    then
      first = timer
    end
  end

  return first
end

function VirtualClock:advance(ms)
  local target = self.time + ms
  local fired = 0

  while true do
    local timer = self:_next(target)

    if not timer then break end

    self.time = timer.due

    if timer.every > 0 then
      timer.due = timer.due + timer.every
      self.serial = self.serial + 1
      timer.order = self.serial
    else
      self:_disarm(timer.owner)
    end

    fired = fired + 1
    assert(pcall(timer.callback))
  end

  self.time = target

  return fired
end

return VirtualClock
