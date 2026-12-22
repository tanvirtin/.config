local Tile = require('ui.pixel.Tile')
local paint = require('ui.pixel.paint')
local Bitmap = require('ui.pixel.Bitmap')
local catalog = require('ui.pixel.catalog')
local indicators = require('ui.pixel.indicators')
local highlight = require('core.editor.highlight')

local floor, min, max = math.floor, math.min, math.max

local meter = {}

meter.SQUARES = 5
meter.DIFFSTAT_COLS = 3
meter.MAX_CACHE = 256

local SQUARE, GAP, RADIUS = 8, 2, 2
local RING_INSET = 4
local ADDED, REMOVED = 'UiAdded', 'UiRemoved'

local cache = {}
local cache_count = 0
local cache_clock = 0

local function fg_of(group)
  return highlight.get_hl_by_name(group).fg
end

local function chunk_of(key, cols, build)
  local entry = cache[key]

  if not entry then
    if cache_count >= meter.MAX_CACHE then
      local oldest_key, oldest_used
      for existing_key, existing in pairs(cache) do
        if not oldest_used or existing.used < oldest_used then
          oldest_key, oldest_used = existing_key, existing.used
        end
      end
      if oldest_key then
        cache[oldest_key].tile:release()
        cache[oldest_key] = nil
        cache_count = cache_count - 1
      end
    end

    local tile = Tile.acquire(cols, 1)
    tile:paint(function(bitmap)
      paint.run(bitmap, build())
    end)
    entry = { tile = tile, used = 0 }
    cache[key] = entry
    cache_count = cache_count + 1
  end

  cache_clock = cache_clock + 1
  entry.used = cache_clock

  return { entry.tile:chunks(1)[1] }
end

function meter.bar(value, cols, group)
  if not Tile.available() then return nil end

  local fg = fg_of(group)

  if not fg then return nil end

  value = max(0, min(1, value))

  local key = 'bar:' .. cols .. ':' .. floor(value * cols * Tile.CELL[1] + 0.5) .. ':' .. fg

  return chunk_of(key, cols, function()
    local props = catalog.resolve('bar', { value = value, cols = cols, color = string.format('#%06x', fg) })

    return catalog.get('bar').commands(props, cols * Tile.CELL[1], Tile.CELL[2], 0)
  end)
end

local function draw_ring(bitmap, command)
  local n = indicators.SPIN_GRID
  local c = (n - 1) / 2

  for y = 0, n - 1 do
    for x = 0, n - 1 do
      if indicators.on_ring(x, y) then
        local angle = math.atan2(x - c, c - y) % (2 * math.pi)
        local alpha = angle / (2 * math.pi) < command.value and 1 or 0.2

        bitmap:rect(RING_INSET + x * 2, RING_INSET + y * 2, 2, 2, command.color, alpha)
      end
    end
  end
end

function meter.ring(value, group)
  if not Tile.available() then return nil end

  local fg = fg_of(group)

  if not fg then return nil end

  value = max(0, min(1, value))

  local key = 'ring:' .. floor(value * 100 + 0.5) .. ':' .. fg

  return chunk_of(key, 2, function()
    return { { kind = 'custom', draw = draw_ring, value = value, color = Bitmap.rgb(fg) } }
  end)
end

function meter.greens(added, removed)
  local total = added + removed

  if total == 0 then return 0 end

  local greens = floor(added / total * meter.SQUARES + 0.5)

  if added > 0 then greens = max(greens, 1) end
  if removed > 0 then greens = min(greens, meter.SQUARES - 1) end

  return greens
end

function meter.diffstat(added, removed)
  if added + removed == 0 or not Tile.available() then return nil end

  local added_fg, removed_fg = fg_of(ADDED), fg_of(REMOVED)

  if not added_fg or not removed_fg then return nil end

  local greens = meter.greens(added, removed)
  local key = 'diff:' .. greens .. ':' .. added_fg .. ':' .. removed_fg

  return chunk_of(key, meter.DIFFSTAT_COLS, function()
    local commands = {}
    local y = (Tile.CELL[2] - SQUARE) / 2

    for index = 1, meter.SQUARES do
      commands[index] = {
        kind = 'rectangle',
        x = (index - 1) * (SQUARE + GAP),
        y = y,
        w = SQUARE,
        h = SQUARE,
        radius = RADIUS,
        color = Bitmap.rgb(index <= greens and added_fg or removed_fg),
      }
    end

    return commands
  end)
end

function meter.count()
  local total = 0

  for _ in pairs(cache) do
    total = total + 1
  end

  return total
end

function meter.stop()
  for _, entry in pairs(cache) do
    entry.tile:release()
  end

  cache = {}
  cache_count = 0
  cache_clock = 0
end

highlight.on_colorscheme('agent_ui.transcript.meter', meter.stop)

return meter
