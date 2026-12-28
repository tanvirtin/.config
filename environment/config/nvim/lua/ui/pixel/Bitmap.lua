local ffi = require('ffi')

local Bitmap = {}

Bitmap.__index = Bitmap
Bitmap.FAST = true

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

ffi.cdef([[
void tin_raster_clear(uint8_t* pixels, uint32_t width, uint32_t height, int32_t* clip_ptr, int32_t* bounds_ptr);
void tin_raster_disc(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double cx, double cy, double radius, uint8_t r, uint8_t g, uint8_t b, double alpha);
void tin_raster_glow(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double cx, double cy, double radius, uint8_t r, uint8_t g, uint8_t b, double alpha);
void tin_raster_ring(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double cx, double cy, double radius, double thickness, uint8_t r, uint8_t g, uint8_t b, double alpha);
void tin_raster_arc(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double cx, double cy, double radius, double thickness, double from, double to, uint8_t r, uint8_t g, uint8_t b, double alpha);
void tin_raster_rect(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double x, double y, double w, double h, uint8_t r, uint8_t g, uint8_t b, double alpha, double radius, uint8_t fast);
void tin_raster_border(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double x, double y, double w, double h, double thickness, uint8_t r, uint8_t g, uint8_t b, double alpha, double radius, uint8_t fast);
void tin_raster_line(uint8_t* pixels, uint32_t width, uint32_t height, const int32_t* clip_ptr, int32_t* bounds_ptr, double x0, double y0, double x1, double y1, double thickness, uint8_t r, uint8_t g, uint8_t b, double alpha);
void tin_raster_erase(uint8_t* pixels, uint32_t width, uint32_t height, double x, double y, double w, double h);
]])

Bitmap._lib = nil

function Bitmap._resolve_lib_paths()
  local ext = ffi.os == 'OSX' and '.dylib' or '.so'
  local filename = 'libtin_raster' .. ext
  local paths = {}
  local env = os.getenv('TIN_LIBRASTER')
  if env and env ~= '' then paths[#paths + 1] = env end

  local source = debug.getinfo(1, 'S').source:sub(2)
  local repo_root = source:match('^(.*)/environment/config/nvim/lua/ui/pixel/Bitmap%.lua$')
  if repo_root then paths[#paths + 1] = repo_root .. '/engine/zig-out/lib/' .. filename end

  local home = os.getenv('HOME') or ''
  if home ~= '' then
    paths[#paths + 1] = home .. '/.tin/engine/zig-out/lib/' .. filename
    paths[#paths + 1] = home .. '/.local/share/tin/lib/' .. filename
  end
  paths[#paths + 1] = 'tin_raster'
  return paths
end

function Bitmap._load_lib()
  if Bitmap._lib then return Bitmap._lib end

  for _, path in ipairs(Bitmap._resolve_lib_paths()) do
    local ok, found = pcall(ffi.load, path)
    if ok then
      Bitmap._lib = found
      return found
    end
  end

  error('libtin_raster not found (run zig build in engine/)', 0)
end

function Bitmap.new(width, height)
  return setmetatable({
    width = width,
    height = height,
    data = ffi.new('uint8_t[?]', width * height * 4),
    _bounds = ffi.new('int32_t[4]', { width, height, -1, -1 }),
    _clip = ffi.new('int32_t[4]', { 0, 0, width, height }),
  }, Bitmap)
end

function Bitmap.rgb(color)
  return { floor(color / 65536) % 256, floor(color / 256) % 256, color % 256 }
end

function Bitmap:dirty()
  return self._bounds[2] >= self._bounds[0] and self._bounds[3] >= self._bounds[1]
end

function Bitmap:bounds()
  return {
    left = self._bounds[0],
    top = self._bounds[1],
    right = self._bounds[2],
    bottom = self._bounds[3],
  }
end

function Bitmap:unclip()
  self._clip[0] = 0
  self._clip[1] = 0
  self._clip[2] = self.width
  self._clip[3] = self.height
  return self
end

function Bitmap:clear()
  Bitmap._load_lib().tin_raster_clear(self.data, self.width, self.height, self._clip, self._bounds)
  return self
end

function Bitmap:clip(x, y, width, height)
  self._clip[0] = max(0, floor(x))
  self._clip[1] = max(0, floor(y))
  self._clip[2] = min(self.width, ceil(x + width))
  self._clip[3] = min(self.height, ceil(y + height))
  return self
end

function Bitmap:pixel(x, y)
  local at = (y * self.width + x) * 4
  local data = self.data
  return { red = data[at], green = data[at + 1], blue = data[at + 2], alpha = data[at + 3] }
end

function Bitmap:disc(cx, cy, radius, rgb, alpha)
  Bitmap._load_lib()
    .tin_raster_disc(self.data, self.width, self.height, self._clip, self._bounds, cx, cy, radius, rgb[1], rgb[2], rgb[3], alpha)
  return self
end

function Bitmap:glow(cx, cy, radius, rgb, alpha)
  Bitmap._load_lib()
    .tin_raster_glow(self.data, self.width, self.height, self._clip, self._bounds, cx, cy, radius, rgb[1], rgb[2], rgb[3], alpha)
  return self
end

function Bitmap:ring(cx, cy, radius, thickness, rgb, alpha)
  Bitmap._load_lib().tin_raster_ring(
    self.data,
    self.width,
    self.height,
    self._clip,
    self._bounds,
    cx,
    cy,
    radius,
    thickness,
    rgb[1],
    rgb[2],
    rgb[3],
    alpha
  )
  return self
end

function Bitmap:arc(cx, cy, radius, thickness, from, to, rgb, alpha)
  Bitmap._load_lib().tin_raster_arc(
    self.data,
    self.width,
    self.height,
    self._clip,
    self._bounds,
    cx,
    cy,
    radius,
    thickness,
    from,
    to,
    rgb[1],
    rgb[2],
    rgb[3],
    alpha
  )
  return self
end

function Bitmap:rect(x, y, width, height, rgb, alpha, radius)
  Bitmap._load_lib().tin_raster_rect(
    self.data,
    self.width,
    self.height,
    self._clip,
    self._bounds,
    x,
    y,
    width,
    height,
    rgb[1],
    rgb[2],
    rgb[3],
    alpha,
    radius or 0,
    Bitmap.FAST and 1 or 0
  )
  return self
end

function Bitmap:border(x, y, width, height, thickness, rgb, alpha, radius)
  Bitmap._load_lib().tin_raster_border(
    self.data,
    self.width,
    self.height,
    self._clip,
    self._bounds,
    x,
    y,
    width,
    height,
    thickness,
    rgb[1],
    rgb[2],
    rgb[3],
    alpha,
    radius or 0,
    Bitmap.FAST and 1 or 0
  )
  return self
end

function Bitmap:line(x0, y0, x1, y1, thickness, rgb, alpha)
  Bitmap._load_lib().tin_raster_line(
    self.data,
    self.width,
    self.height,
    self._clip,
    self._bounds,
    x0,
    y0,
    x1,
    y1,
    thickness,
    rgb[1],
    rgb[2],
    rgb[3],
    alpha
  )
  return self
end

function Bitmap:erase(x, y, width, height)
  Bitmap._load_lib().tin_raster_erase(self.data, self.width, self.height, x, y, width, height)
  return self
end

function Bitmap:crop(left, top, right, bottom)
  left, top = max(0, left), max(0, top)
  right, bottom = min(self.width - 1, right), min(self.height - 1, bottom)

  local width, height = right - left + 1, bottom - top + 1
  local out = ffi.new('uint8_t[?]', width * height * 4)

  for row = 0, height - 1 do
    ffi.copy(out + row * width * 4, self.data + ((top + row) * self.width + left) * 4, width * 4)
  end

  return { data = ffi.string(out, width * height * 4), width = width, height = height }
end

return Bitmap
