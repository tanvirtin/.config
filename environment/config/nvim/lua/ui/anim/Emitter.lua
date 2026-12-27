local Object = require('core.Object')
local object = require('core.utils.object')

local Emitter = Object:extend()

Emitter.MAX = 48
Emitter.ASPECT = 2

function Emitter._normalize_range(value, fallback)
  if type(value) == 'number' then return { first = value, last = value } end
  if type(value) == 'table' and #value >= 2 then return { first = value[1], last = value[2] } end

  return { first = fallback, last = fallback }
end

function Emitter._normalize_list(value, fallback)
  if type(value) == 'string' then return { value } end
  if type(value) == 'table' and #value > 0 then return value end

  return fallback
end

function Emitter:constructor(spec)
  local instance = {
    x = spec.at[1],
    y = spec.at[2],
    rate = spec.rate or 0,
    burst = spec.burst or 0,
    start_ms = spec.start_ms or 0,
    stop_ms = spec.stop_ms,
    gravity = spec.gravity or 0,
    drag = spec.drag or 0,
    glyphs = Emitter._normalize_list(spec.glyphs, { '•' }),
    hls = Emitter._normalize_list(spec.hl, { 'accent' }),
    mixed = spec.mixed == true,
    max = spec.max or Emitter.MAX,
    life = Emitter._normalize_range(spec.life_ms, 800),
    speed = Emitter._normalize_range(spec.speed, 10),
    angle = Emitter._normalize_range(spec.angle, 0),
    spread = Emitter._normalize_range(spec.spread, 0),
    live = {},
    owed = 0,
    clock = nil,
    fired = false,
  }

  if spec.seed then math.randomseed(spec.seed) end

  return instance
end

function Emitter._pick_between(low, high)
  if low == high then return low end

  return low + math.random() * (high - low)
end

function Emitter:_spawn()
  if #self.live >= self.max then return end

  local speed = Emitter._pick_between(self.speed.first, self.speed.last)
  local angle = math.rad(Emitter._pick_between(self.angle.first, self.angle.last))
  local jitter = Emitter._pick_between(self.spread.first, self.spread.last)

  self.live[#self.live + 1] = {
    x = self.x + (jitter ~= 0 and (math.random() - 0.5) * jitter or 0),
    y = self.y,
    vx = math.cos(angle) * speed * Emitter.ASPECT,
    vy = -math.sin(angle) * speed,
    age = 0,
    life = Emitter._pick_between(self.life.first, self.life.last),
    tint = math.random(),
  }
end

function Emitter:step(now)
  local dt = self.clock and math.max(0, now - self.clock) or 0

  self.clock = now

  local seconds = dt / 1000
  local active = now >= self.start_ms and (not self.stop_ms or now <= self.stop_ms)

  if active and not self.fired then
    self.fired = true

    for _ = 1, self.burst do
      self:_spawn()
    end
  end

  if active and self.rate > 0 then
    self.owed = self.owed + self.rate * seconds

    while self.owed >= 1 do
      self.owed = self.owed - 1
      self:_spawn()
    end
  end

  local keep = {}

  for _, p in ipairs(self.live) do
    p.age = p.age + dt
    p.vy = p.vy + self.gravity * seconds
    p.vx = p.vx * (1 - math.min(1, self.drag * seconds))
    p.vy = p.vy * (1 - math.min(1, self.drag * seconds))
    p.x = p.x + p.vx * seconds
    p.y = p.y + p.vy * seconds

    if p.age < p.life then keep[#keep + 1] = p end
  end

  self.live = keep
end

function Emitter:done(now)
  return #self.live == 0 and (self.rate == 0 or (self.stop_ms ~= nil and now > self.stop_ms)) and self.fired
end

function Emitter._pick_item(items, fraction)
  return items[math.min(#items, math.floor(fraction * #items) + 1)]
end

function Emitter:particles()
  return object.map(function(p)
    local fraction = p.life > 0 and p.age / p.life or 1

    return {
      x = math.floor(p.x + 0.5),
      y = math.floor(p.y + 0.5),
      glyph = Emitter._pick_item(self.glyphs, fraction),
      hl = Emitter._pick_item(self.hls, self.mixed and p.tint or fraction),
    }
  end, self.live)
end

function Emitter:motes()
  return object.map(function(p)
    local fraction = p.life > 0 and p.age / p.life or 1

    return {
      x = p.x,
      y = p.y,
      vx = p.vx,
      vy = p.vy,
      fraction = fraction,
      hl = Emitter._pick_item(self.hls, self.mixed and p.tint or fraction),
    }
  end, self.live)
end

return Emitter
