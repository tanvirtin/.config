local Timer = require('core.Timer')
local console = require('core.console')
local motion = require('ui.design.motion')

local clock = {}

clock.FRAME_MS = motion.FRAME_MS
clock.STEP_MS = motion.STEP_MS
clock.RATE = { frame = 'frame', step = 'step' }

local subscribers, order, timer, interval, last_step = {}, {}, nil, nil, nil
local beats = 0

local function close()
  if timer then timer:close() end

  timer, interval, last_step = nil, nil, nil
end

local function wanted()
  for _, subscriber in pairs(subscribers) do
    if subscriber.rate == clock.RATE.frame then return clock.FRAME_MS end
  end

  return clock.STEP_MS
end

local function pace()
  if #order == 0 then return close() end

  local ms = wanted()

  if timer and ms == interval then return end
  if timer then timer:close() end

  timer, interval = Timer(), ms
  timer:every(ms, function()
    clock.step(Timer.now())
  end)
end

local function shown(subscriber)
  if not subscriber.visible then return true end

  local ok, visible = pcall(subscriber.visible)

  return ok and visible == true
end

function clock.add(key, step, opts)
  opts = opts or {}

  if not subscribers[key] then order[#order + 1] = key end

  subscribers[key] = {
    step = step,
    rate = opts.rate or clock.RATE.frame,
    visible = opts.visible,
    on_error = opts.on_error,
  }

  pace()
end

function clock.has(key)
  return subscribers[key] ~= nil
end

function clock.remove(key)
  if not subscribers[key] then return end

  subscribers[key] = nil

  for index, existing in ipairs(order) do
    if existing == key then
      table.remove(order, index)
      break
    end
  end

  pace()
end

function clock.count()
  return #order
end

function clock.running()
  return timer ~= nil
end

function clock.interval()
  return interval
end

function clock.beats()
  return beats
end

function clock.step(now)
  beats = beats + 1

  local step = math.floor(now / clock.STEP_MS)
  local stepped = step ~= last_step
  local keys = {}

  last_step = step

  for index, key in ipairs(order) do
    keys[index] = key
  end

  for _, key in ipairs(keys) do
    local subscriber = subscribers[key]

    if subscriber and (stepped or subscriber.rate == clock.RATE.frame) and shown(subscriber) then
      local ok, keep = pcall(subscriber.step, now)

      if subscribers[key] == subscriber and (not ok or not keep) then
        clock.remove(key)

        if not ok then
          if subscriber.on_error then
            subscriber.on_error(keep)
          else
            console.notify_now('animation stopped: ' .. tostring(keep), 'warn')
          end
        end
      end
    end
  end
end

function clock.stop()
  subscribers, order = {}, {}

  close()
end

return clock
