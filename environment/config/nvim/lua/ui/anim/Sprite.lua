local Object = require('core.Object')
local Float = require('ui.anim.Float')
local markup = require('ui.markup')

local Sprite = Object:extend()

Sprite.FRAME_MS = 100

function Sprite:left(x)
  return self.anchor == 'center' and x - self.width / 2 or x
end

function Sprite:top(y)
  return self.anchor == 'center' and y - self.height / 2 or y
end

function Sprite:duration()
  local longest = 0

  for _, track in pairs(self.tracks) do
    longest = math.max(longest, track:duration())
  end

  return longest
end

function Sprite:update(ms)
  local tick = math.floor(ms / self.frame_ms)
  local x, y = self.tracks.x, self.tracks.y

  self.float:set_content(self.frames[tick % #self.frames + 1], tick)
  self.float:move(Sprite.left(self, x and x:at(ms) or self.at[1]), Sprite.top(self, y and y:at(ms) or self.at[2]))

  if self.tracks.blend then self.float:set_blend(self.tracks.blend:at(ms)) end
end

function Sprite:destroy()
  self.float:close()
end

function Sprite:constructor(spec, tracks)
  local frames = spec.frames or { spec.lines or {} }
  local frame_ms = spec.frame_ms or Sprite.FRAME_MS
  if type(frame_ms) ~= 'number' or frame_ms <= 0 then error('frame_ms must be a positive number', 0) end
  if #frames == 0 then error('a sprite needs at least one frame', 0) end
  local width, height = 1, 1

  for _, frame in ipairs(frames) do
    width, height = math.max(width, markup.width(frame)), math.max(height, #frame)
  end

  local instance = {
    frames = frames,
    frame_ms = frame_ms,
    tracks = tracks,
    anchor = spec.anchor,
    width = width,
    height = height,
    at = spec.at,
  }

  instance.float = Float({
    width = width,
    height = height,
    x = Sprite.left(instance, spec.at[1]),
    y = Sprite.top(instance, spec.at[2]),
    z = spec.z,
    border = spec.border,
    blend = spec.blend,
    normal = spec.bg,
  })

  local ok, err = pcall(Sprite.update, instance, 0)
  if not ok then
    Sprite.destroy(instance)
    error(err, 0)
  end

  return instance
end

return Sprite
