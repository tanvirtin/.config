local graphics = require('core.editor.graphics')
local highlight = require('core.editor.highlight')
local Bitmap = require('ui.pixel.Bitmap')

local Tile = {}

Tile.__index = Tile

Tile.CELL = { 16, 32 }
Tile.GROUP = 'UiPixelTile'
Tile.MAX_CELLS = graphics.MAX_CELLS
Tile.FRAMES = 1024
Tile.POOL_CAP = 16

local free = {}
local free_ids = {}
local frames, count, clock, showing = {}, 0, 0, {}

function Tile.group(id)
  return Tile.GROUP .. id
end

local function define(id)
  highlight.set(Tile.group(id), { fg = id, blend = 0 })
end

highlight.on_colorscheme('ui.pixel.Tile', function()
  for _, frame in pairs(frames) do
    define(frame.id)
  end
end)

local function forget(key)
  local frame = frames[key]

  frames[key] = nil
  count = count - 1
  graphics.delete(frame.id)
  free_ids[#free_ids + 1] = frame.id
end

local function evict()
  local spare, spare_key, oldest, oldest_key

  for k, frame in pairs(frames) do
    if not showing[frame.id] then
      if frame.hits < 2 then
        if not spare or frame.used < spare.used then
          spare, spare_key = frame, k
        end
      elseif not oldest or frame.used < oldest.used then
        oldest, oldest_key = frame, k
      end
    end
  end

  local key = spare_key or oldest_key

  if key then forget(key) end
end

local function image(key, bytes, width, height, cols, rows)
  local frame = frames[key]

  if not frame then
    if count >= Tile.FRAMES then evict() end

    local id = table.remove(free_ids) or graphics.id()
    frame = { id = id, hits = 0 }
    frames[key] = frame
    count = count + 1
    graphics.upload(frame.id, bytes, width, height, cols, rows)
    define(frame.id)
  end

  frame.hits = frame.hits + 1
  clock = clock + 1
  frame.used = clock

  return frame.id
end

local function hold(id)
  showing[id] = (showing[id] or 0) + 1
end

local function drop(id)
  local held = showing[id]

  if held then showing[id] = held > 1 and held - 1 or nil end
end

function Tile.available()
  return graphics.supported()
end

function Tile.frames()
  return count
end

function Tile.new(cols, rows)
  return setmetatable({
    cols = cols,
    rows = rows,
    bitmap = Bitmap.new(cols * Tile.CELL[1], rows * Tile.CELL[2]),
    lines = graphics.cells(cols, rows),
    sent = nil,
    sent_id = nil,
    baked = nil,
  }, Tile)
end

function Tile:show(id)
  if self.shown == id then return self end
  if self.shown then drop(self.shown) end
  if id then hold(id) end

  self.shown = id

  return self
end

function Tile:chunks(row, cols, id)
  local line = self.lines[row or 1]

  if cols and cols < self.cols then line = line:sub(1, #line / self.cols * cols) end

  id = id or self.shown

  return { { line, id and Tile.group(id) or Tile.GROUP } }
end

local function render(tile, draw)
  local bitmap = tile.bitmap

  bitmap:clear()
  draw(bitmap)

  local bytes = bitmap:crop(0, 0, bitmap.width - 1, bitmap.height - 1)

  if bytes ~= tile.sent then
    tile.sent = bytes
    tile.sent_id =
      image(tile.cols .. 'x' .. tile.rows .. ':' .. bytes, bytes, bitmap.width, bitmap.height, tile.cols, tile.rows)
  end

  return tile.sent_id
end

function Tile:paint(draw)
  return self:show(render(self, draw))
end

function Tile:bake(n, draw)
  self:unbake()

  local ids = {}
  local ok, err = pcall(function()
    for index = 1, n do
      ids[index] = render(self, function(bitmap)
        draw(bitmap, index)
      end)
      hold(ids[index])
    end
  end)

  if not ok then
    for _, id in ipairs(ids) do
      drop(id)
    end
    error(err, 0)
  end

  self.baked = ids

  return ids
end

function Tile:unbake()
  for _, id in ipairs(self.baked or {}) do
    drop(id)
  end

  self.baked = nil
end

function Tile:destroy()
  self:show(nil)
  self:unbake()
  self.sent, self.sent_id = nil, nil
end

function Tile.acquire(cols, rows)
  local list = free[cols .. 'x' .. rows]
  local tile = list and table.remove(list)

  if tile then
    tile.pooled = nil

    return tile
  end

  return Tile.new(cols, rows)
end

function Tile:release()
  if self.pooled then return self end

  self:destroy()
  self.pooled = true

  local key = self.cols .. 'x' .. self.rows

  free[key] = free[key] or {}
  if #free[key] < Tile.POOL_CAP then table.insert(free[key], self) end

  return self
end

function Tile.drain()
  free = {}
  free_ids = {}
  frames, count, clock, showing = {}, 0, 0, {}
end

return Tile
