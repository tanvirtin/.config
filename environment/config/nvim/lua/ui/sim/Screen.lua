local bit = require('bit')
local graphics = require('core.editor.graphics')
local Tile = require('ui.pixel.Tile')

local Screen = {}

Screen.__index = Screen

local PATCHED = { 'supported', 'upload', 'delete' }

function Screen.install()
  local screen =
    setmetatable({ uploads = {}, deletes = {}, by_id = {}, saved = {}, available = Tile.available }, Screen)

  for _, name in ipairs(PATCHED) do
    screen.saved[name] = graphics[name]
  end

  graphics.supported = function()
    return true
  end

  graphics.upload = function(id, bytes, width, height, cols, rows)
    local image = { id = id, bytes = bytes, width = width, height = height, cols = cols, rows = rows }

    screen.uploads[#screen.uploads + 1] = image
    screen.by_id[id] = image
  end

  graphics.delete = function(id)
    screen.deletes[#screen.deletes + 1] = id
    screen.by_id[id] = nil
  end

  return screen
end

function Screen:uninstall()
  for name, original in pairs(self.saved) do
    graphics[name] = original
  end

  Tile.drain()
end

function Screen:live()
  local ids = {}

  for id in pairs(self.by_id) do
    ids[#ids + 1] = id
  end

  table.sort(ids)

  return ids
end

function Screen:image(id)
  return self.by_id[id]
end

function Screen:pixel(id, x, y)
  local image = self.by_id[id]
  local at = (y * image.width + x) * 4

  return image.bytes:byte(at + 1, at + 4)
end

function Screen:lit(id)
  local image = self.by_id[id]
  local count = 0

  for at = 4, #image.bytes, 4 do
    if image.bytes:byte(at) > 0 then count = count + 1 end
  end

  return count
end

function Screen.digest(bytes)
  local hash = 2166136261

  for at = 1, #bytes do
    hash = bit.band(bit.bxor(hash, bytes:byte(at)) * 16777619, 0xFFFFFFFF)
  end

  return string.format('%08x', hash)
end

function Screen:hash(id)
  return Screen.digest(self.by_id[id].bytes)
end

function Screen:ppm(id)
  local image = self.by_id[id]
  local out = { string.format('P3\n%d %d\n255\n', image.width, image.height) }

  for at = 0, #image.bytes - 4, 4 do
    local r, g, b, a = image.bytes:byte(at + 1, at + 4)
    local shade = a / 255

    out[#out + 1] = string.format('%d %d %d\n', r * shade, g * shade, b * shade)
  end

  return table.concat(out)
end

return Screen
