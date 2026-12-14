local Timer = require('core.Timer')
local async = require('core.async')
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

function Scheduler:await_with_timeout(timeout, fn, ...)
  local args = { ... }
  local argc = select('#', ...)
  local expired = false
  local await = async.wrap(function(done)
    local task
    local cancel = self:schedule_after(timeout, function()
      expired = true
      task:close()
    end)

    task = async.task(function()
      return fn(unpack(args, 1, argc))
    end)
    task:on_complete(function(err, ...)
      cancel()
      done(expired, err, ...)
    end)

    return {
      close = function(_, closed)
        cancel()
        task:close(closed)
      end,
    }
  end, 1)

  return await()
end

function Scheduler:await_scheduled_timeout(timeout, timeout_value, fn, ...)
  local args = { ... }
  local argc = select('#', ...)
  local await = async.wrap(function(done)
    local settled, cancel_timer, task = false, nil, nil

    local function finish(outcome)
      if settled then return end

      settled = true
      done(outcome)
    end

    local cancel_start = self:schedule_after(0, function()
      task = async.task(function()
        return fn(unpack(args, 1, argc))
      end)
      task:on_complete(function(err, outcome)
        task = nil
        if not err then finish(outcome) end
      end)

      if not settled then
        cancel_timer = self:schedule_after(timeout, function()
          finish(timeout_value)
        end)
      end
    end)

    return {
      close = function(_, closed)
        settled = true
        cancel_start()
        if cancel_timer then cancel_timer() end
        if task then return task:close(closed) end
        closed()
      end,
    }
  end, 1)

  return await()
end

function Scheduler:start_group(indexes, stop, fn)
  local pending, tasks = {}, {}
  local outcomes, order, waiter = {}, {}, nil

  local function close(closed)
    stop.stopped = true
    for _, cancel in pairs(pending) do
      cancel()
    end

    local remaining = #tasks
    if remaining == 0 then return closed() end

    for _, task in ipairs(tasks) do
      task:close(function()
        remaining = remaining - 1
        if remaining == 0 then closed() end
      end)
    end
  end

  local function wake()
    local resume = waiter
    waiter = nil
    if resume then resume() end
  end

  local await = async.wrap(function(done)
    waiter = done
    return {
      close = function(_, closed)
        if waiter ~= done then return closed() end

        waiter = nil
        close(closed)
      end,
    }
  end, 1)

  for _, index in ipairs(indexes) do
    pending[index] = self:schedule_after(0, function()
      pending[index] = nil
      tasks[#tasks + 1] = async.task(function()
        local outcome = fn(index)
        if stop.stopped then return end

        outcomes[index] = outcome
        order[#order + 1] = index
        self:schedule_after(0, wake)
      end)
    end)
  end

  return {
    outcomes = outcomes,
    order = order,
    wait_for = function(count)
      while #order < count do
        await()
      end
    end,
    cancel = function()
      close(function() end)
    end,
  }
end

return Scheduler
