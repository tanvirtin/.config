local motion = require('ui.motion')
local tokens = require('ui.design.motion')
local Tile = require('ui.pixel.Tile')
local roles = require('ui.pixel.roles')
local static = require('ui.pixel.static')
local Animation = require('ui.pixel.Animation')
local glyph = require('ui.design.glyph')

local indicators = {}

indicators.KINDS = { 'busy', 'thinking', 'waiting', 'loading', 'idle', 'rail' }
indicators.ROLES =
  { busy = 'UiToolDone', thinking = 'UiThought', waiting = 'warn', loading = 'accent', idle = 'muted', rail = 'warn' }
indicators.FINISH = { done = 'added', failed = 'error' }
indicators.LINGER_MS = tokens.DURATION.deliberate
indicators.FINISH_MS = tokens.DURATION.slow
indicators.GRID = 6
indicators.INSET = 1

indicators.GLYPHS = {
  busy = { '⠋', '⠙', '⠸', '⠴', '⠦', '⠇' },
  thinking = { '⠢', '⠔', '⠑', '⠊' },
  waiting = { glyph.STATUS.attention },
  loading = { '⡇', '⢸' },
  idle = { glyph.DOT },
  rail = { glyph.LINE.rail },
}

local GRID = indicators.GRID

local animations, statics, bursts = {}, {}, {}

local function put(bitmap, x, y, rgb, alpha)
  static.block(bitmap, x + indicators.INSET, y + indicators.INSET, rgb, alpha)
end

indicators.SPIN_GRID = 12
indicators.BUSY_REACH = 4.2
indicators.SPIN_TAIL = 0.45
indicators.FINISH_FRAMES = math.ceil(indicators.FINISH_MS / tokens.STEP_MS)

local function radius(x, y)
  local c = (indicators.SPIN_GRID - 1) / 2

  return math.sqrt((x - c) ^ 2 + (y - c) ^ 2)
end

local function ring(x, y)
  local d = radius(x, y)
  local c = (indicators.SPIN_GRID - 1) / 2

  return d >= c - 2 and d <= c + 0.3
end

local function disc(x, y, reach)
  return radius(x, y) <= (reach or (indicators.SPIN_GRID - 1) / 2 + 0.3)
end

indicators.on_ring = ring

local function cycle(index, frames)
  return ((index - 1) % frames) / frames
end

local function spin(bitmap, turn, rgb)
  local n = indicators.SPIN_GRID
  local c = (n - 1) / 2
  local head = turn * 2 * math.pi
  local tail = indicators.SPIN_TAIL * 2 * math.pi

  for y = 0, n - 1 do
    for x = 0, n - 1 do
      if ring(x, y) then
        local behind = (head - math.atan2(y - c, x - c)) % (2 * math.pi)
        local alpha = behind < tail and (1 - 0.85 * behind / tail) or 0.12

        static.block(bitmap, x + 2 * indicators.INSET, y + 2 * indicators.INSET, rgb, alpha, static.BLOCK / 2)
      end
    end
  end
end

local function whole_disc(bitmap, rgb, alpha, reach)
  for y = 0, indicators.SPIN_GRID - 1 do
    for x = 0, indicators.SPIN_GRID - 1 do
      if disc(x, y, reach) then
        static.block(bitmap, x + 2 * indicators.INSET, y + 2 * indicators.INSET, rgb, alpha, static.BLOCK / 2)
      end
    end
  end
end

local function breath(index, frames)
  return 0.35 + 0.65 * motion.breath(frames, (index - 1) % frames + 1)
end

indicators.FRAMES = { busy = 8, loading = 12, thinking = 8, rail = 8 }
indicators.PERIOD = {
  busy = tokens.PERIOD.breath,
  loading = tokens.PERIOD.load,
  thinking = tokens.PERIOD.breath,
  rail = tokens.PERIOD.breath,
}

function indicators.busy(bitmap, index, rgb, fixed_color)
  whole_disc(bitmap, rgb, fixed_color and 1 or breath(index, indicators.FRAMES.busy), indicators.BUSY_REACH)
end

function indicators.thinking(bitmap, index, rgb)
  whole_disc(bitmap, rgb, breath(index, indicators.FRAMES.thinking))
end

function indicators.waiting(bitmap, _, rgb)
  local col = math.floor(GRID / 2)

  for y = 1, GRID - 3 do
    put(bitmap, col, y, rgb, 1)
  end

  put(bitmap, col, GRID - 1, rgb, 1)
end

function indicators.loading(bitmap, index, rgb)
  spin(bitmap, cycle(index, indicators.FRAMES.loading), rgb)
end

function indicators.idle(bitmap, _, rgb)
  for y = 1, GRID - 2 do
    for x = 1, GRID - 2 do
      put(bitmap, x, y, rgb, 0.5)
    end
  end
end

function indicators.rail(bitmap, index, rgb)
  local tall = math.floor(bitmap.height / static.BLOCK)
  local alpha = breath(index, indicators.FRAMES.rail)

  for y = 0, tall - 1 do
    for x = 1, 2 do
      static.block(bitmap, x, y, rgb, alpha)
    end
  end
end

function indicators.dissolve(bitmap, progress, rgb)
  whole_disc(bitmap, rgb, 1 - progress)
end

local SPEC = {
  busy = { cols = 2, draw = indicators.busy },
  thinking = { cols = 2, draw = indicators.thinking },
  waiting = { cols = 2, draw = indicators.waiting, still = true },
  loading = { cols = 2, draw = indicators.loading },
  idle = { cols = 2, draw = indicators.idle, still = true },
  rail = { cols = 1, draw = indicators.rail },
}

local function refuse(kind)
  error(string.format('unknown indicator %s (%s)', tostring(kind), table.concat(indicators.KINDS, ', ')), 0)
end

local function frame(spec, role, running)
  return function(bitmap, index)
    index = index or 1
    local color = running and 'UiBreathRunning' .. index or role

    spec.draw(bitmap, index, roles.rgb(color), running)
  end
end

local function draw_finish(bitmap, index, burst)
  local progress = (index - 1) / math.max(1, burst.frames - 1)

  indicators.dissolve(bitmap, progress, roles.rgb(indicators.FINISH[burst.tone]))
end

function indicators.frame(kind, now)
  local frames = indicators.FRAMES[kind]

  if not frames then return 1 end

  return math.floor((now or 0) / (indicators.PERIOD[kind] / frames)) % frames + 1
end

local function prune()
  for key, burst in pairs(bursts) do
    if not burst:active() then bursts[key] = nil end
  end
end

function indicators.chunk(kind, role, row, rows)
  local spec = SPEC[kind]

  if not spec then refuse(kind) end
  if not Tile.available() then return nil end

  role = role or indicators.ROLES[kind]

  local height = kind == 'rail' and math.max(1, rows or 1) or 1
  local key = kind .. '|' .. tostring(role) .. '|' .. height
  local index = row or 1
  local running = kind == 'busy' and role == indicators.ROLES.busy

  if spec.still then
    local tile = statics[key]

    if not tile then
      tile = Tile.acquire(spec.cols, height)
      tile:paint(frame(spec, role))
      statics[key] = tile
    end

    return tile:chunks(index)[1]
  end

  local animation = animations[key]

  if not animation then
    animation = Animation({
      cols = spec.cols,
      rows = height,
      frames = indicators.FRAMES[kind],
      period_ms = indicators.PERIOD[kind],
      linger_ms = indicators.LINGER_MS,
      draw = frame(spec, role, running),
    })
    animations[key] = animation
  end

  local colors = running and (roles.resolve('UiBreathRunning1') .. '|' .. roles.resolve('UiBreathRunning5'))
    or tostring(roles.resolve(role))

  if animation.colors ~= colors then
    animation:invalidate()
    animation.colors = colors
  end

  return animation:chunks(index)[1]
end

function indicators.finish(key, finished, now, failed)
  if not key or not finished or not now or now - finished >= indicators.FINISH_MS then return nil end
  if not Tile.available() then return nil end

  prune()

  local burst = bursts[key]

  if not burst then
    burst = Animation({
      cols = 2,
      started = finished,
      frames = indicators.FINISH_FRAMES,
      duration_ms = indicators.FINISH_MS,
      linger_ms = indicators.LINGER_MS,
      draw = draw_finish,
    })
    bursts[key] = burst
  end

  local tone = failed and 'failed' or 'done'

  if burst.tone ~= tone then burst:invalidate() end

  burst.started, burst.tone = finished, tone

  local chunks = burst:chunks(nil, now)

  return chunks and chunks[1]
end

function indicators.glyph(kind, now)
  if not SPEC[kind] then refuse(kind) end

  local frames = indicators.GLYPHS[kind]

  return frames[motion.step(now) % #frames + 1]
end

function indicators.count()
  prune()

  local total = 0

  for _, animation in pairs(animations) do
    if animation:active() then total = total + 1 end
  end

  for _ in pairs(statics) do
    total = total + 1
  end

  for _ in pairs(bursts) do
    total = total + 1
  end

  return total
end

function indicators.stop()
  for _, animation in pairs(animations) do
    animation:stop()
  end

  for _, tile in pairs(statics) do
    tile:release()
  end

  for _, burst in pairs(bursts) do
    burst:stop()
  end

  animations, statics, bursts = {}, {}, {}
end

return indicators
