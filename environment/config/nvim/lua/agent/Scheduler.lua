local Timer = require('core.Timer')
local Object = require('core.Object')
local suspend = require('agent.suspend')

local MILLISECONDS = 1000

---@class agent.Scheduler : core.Object
local Scheduler = Object:extend()

function Scheduler:constructor()
  return {}
end

function Scheduler:get_time()
  return Timer.hrtime() / 1e9
end

function Scheduler:schedule_after(seconds, fn)
  local timer = Timer()

  timer:after(seconds * MILLISECONDS, function()
    timer:close()
    fn()
  end)

  return function()
    timer:close()
  end
end

function Scheduler:sleep(seconds)
  if seconds <= 0 then return end

  suspend.wait(function(done)
    local cancel = self:schedule_after(seconds, done)
    return {
      close = function(_, closed)
        cancel()
        closed()
      end,
    }
  end)
end

return Scheduler
