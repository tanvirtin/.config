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

function Tile._define_group(id)
  highlight.set(Tile.group(id), { fg = id, blend = 0 })
end

highlight.on_colorscheme('ui.pixel.Tile', function()
  for _, frame in pairs(frames) do
    Tile._define_group(frame.id)
  end
end)

function Tile._forget_frame(key)
  local frame = frames[key]

  frames[key] = nil
  count = count - 1
  graphics.delete(frame.id)
  free_ids[#free_ids + 1] = frame.id
end

function Tile._remove_frame()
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

  if key then Tile._forget_frame(key) end
end

function Tile._store_image(key, bytes, width, height, cols, rows)
  local frame = frames[key]

  if not frame then
    if count >= Tile.FRAMES then Tile._remove_frame() end

    local id = table.remove(free_ids) or graphics.id()
    frame = { id = id, hits = 0 }
    frames[key] = frame
    count = count + 1
    graphics.upload(frame.id, bytes, width, height, cols, rows)
    Tile._define_group(frame.id)
  end

  frame.hits = frame.hits + 1
  clock = clock + 1
  frame.used = clock

  return frame.id
end

function Tile._keep_frame(id)
  showing[id] = (showing[id] or 0) + 1
end

function Tile._drop_frame(id)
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
  if self.shown then Tile._drop_frame(self.shown) end
  if id then Tile._keep_frame(id) end

  self.shown = id

  return self
end

function Tile:chunks(row, cols, id)
  local line = self.lines[row or 1]

  if cols and cols < self.cols then line = line:sub(1, #line / self.cols * cols) end

  id = id or self.shown

  return { { line, id and Tile.group(id) or Tile.GROUP } }
end

function Tile:_render(draw)
  local bitmap = self.bitmap

  bitmap:clear()
  draw(bitmap)

  local bytes = bitmap:crop(0, 0, bitmap.width - 1, bitmap.height - 1).data

  if bytes ~= self.sent then
    self.sent = bytes
    self.sent_id = Tile._store_image(
      self.cols .. 'x' .. self.rows .. ':' .. bytes,
      bytes,
      bitmap.width,
      bitmap.height,
      self.cols,
      self.rows
    )
  end

  return self.sent_id
end

function Tile:paint(draw)
  return self:show(self:_render(draw))
end

function Tile:unbake()
  for _, id in ipairs(self.baked or {}) do
    Tile._drop_frame(id)
  end

  self.baked = nil
end

function Tile:bake(n, draw)
  self:unbake()

  local ids = {}
  local ok, err = pcall(function()
    for index = 1, n do
      ids[index] = self:_render(function(bitmap)
        draw(bitmap, index)
      end)
      Tile._keep_frame(ids[index])
    end
  end)

  if not ok then
    for _, id in ipairs(ids) do
      Tile._drop_frame(id)
    end
    error(err, 0)
  end

  self.baked = ids

  return ids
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
