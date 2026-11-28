local Timer = require('core.Timer')
local Object = require('core.Object')
local motion = require('ui.motion')
local clock = require('ui.clock')
local Tile = require('ui.pixel.Tile')

local Animation = Object:extend()

Animation.LINGER_MS = 500

local serial = 0

function Animation:constructor(options)
  serial = serial + 1

  return {
    key = 'ui.pixel.Animation:' .. serial,
    cols = options.cols,
    rows = options.rows or 1,
    draw = options.draw,
    frames = math.max(1, options.frames or 1),
    period_ms = options.period_ms,
    linger_ms = options.linger_ms or Animation.LINGER_MS,
    duration_ms = options.duration_ms,
    started = options.started,
    seeded = false,
    last_wanted = nil,
    tile = nil,
    ids = nil,
  }
end

function Animation:frame_ms()
  if self.duration_ms then return self.duration_ms / self.frames end

  return math.max(1, (self.period_ms or self.frames * clock.STEP_MS) / self.frames)
end

function Animation:index(now)
  local n = self.frames

  if n <= 1 then return 1 end
  if self.duration_ms then return motion.steps(n, self:elapsed(now) / self.duration_ms) end

  return math.floor(now / self:frame_ms()) % n + 1
end

function Animation:at(index)
  if self.duration_ms then
    local share = self.frames > 1 and (index - 1) / (self.frames - 1) or 1

    return (self.started or 0) + share * self.duration_ms
  end

  return (index - 1) * self:frame_ms()
end

local function done(animation, now)
  if animation.duration_ms then return animation:elapsed(now) >= animation.duration_ms + animation.linger_ms end

  return now - animation.last_wanted > animation.linger_ms
end

local function bake(animation)
  animation.ids = animation.tile:bake(animation.frames, function(bitmap, index)
    animation.draw(bitmap, index, animation)
  end)
end

function Animation:chunks(row, at)
  if not Tile.available() then return nil end

  local now = Timer.now()

  self.last_wanted = now

  if not self.tile then
    self.tile = Tile.acquire(self.cols, self.rows)

    if self.started == nil then
      self.started = now
      self.seeded = true
    end

    clock.add(self.key, function(time)
      if not done(self, time) then return true end

      self:stop()

      return false
    end, { rate = clock.RATE.step })
  end

  if not self.ids then bake(self) end

  return self.tile:chunks(row, nil, self.ids[self:index(at or now)])
end

function Animation:invalidate()
  if self.tile then self.tile:unbake() end

  self.ids = nil
end

function Animation:active()
  return self.tile ~= nil
end

function Animation:elapsed(now)
  if self.started == nil then return 0 end

  return now - self.started
end

function Animation:stop()
  clock.remove(self.key)

  if self.tile then self.tile:release() end

  self.tile, self.ids = nil, nil

  if self.seeded then
    self.started = nil
    self.seeded = false
  end
end

return Animation
