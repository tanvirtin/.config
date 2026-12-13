local Scheduler = require('agent.Scheduler')

---@class agent.testing.VirtualScheduler : agent.Scheduler
---@field now number
---@field sequence integer
---@field queue table[]
local VirtualScheduler = Scheduler:extend()

function VirtualScheduler:constructor()
  return { now = 0, sequence = 0, queue = {} }
end

function VirtualScheduler:get_time()
  return self.now
end

function VirtualScheduler:schedule_after(seconds, fn)
  self.sequence = self.sequence + 1

  local entry = { at = self.now + seconds, order = self.sequence, fn = fn }

  self.queue[#self.queue + 1] = entry

  return function()
    entry.cancelled = true
  end
end

function VirtualScheduler:advance()
  local best, position

  for index, entry in ipairs(self.queue) do
    if
      not entry.cancelled and (not best or entry.at < best.at or (entry.at == best.at and entry.order < best.order))
    then
      best, position = entry, index
    end
  end

  if not best then
    self.queue = {}

    return false
  end

  table.remove(self.queue, position)
  self.now = best.at
  best.fn()

  return true
end

function VirtualScheduler:drive(task)
  while not task:completed() do
    if not self:advance() then error('the run is waiting on something no timer will resolve', 0) end
  end
end

return VirtualScheduler
