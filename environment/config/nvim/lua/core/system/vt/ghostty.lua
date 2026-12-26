local ffi = require('ffi')

local ghostty = {}

ghostty.LIBRARY = 'libghostty-vt'
ghostty.PREFIX = '/.local/share/tin/libghostty-vt/lib/'
ghostty.ENV = 'TIN_LIBGHOSTTY_VT'

local OPT_SCROLLBACK_MAX_BYTES = 28
local OPT_SCROLLBACK_MAX_LINES = 29
local FORMATTER_OPT_EMIT = 1
local FORMATTER_OPT_UNWRAP = 2
local FORMATTER_OPT_EXTRAS = 5
local FORMAT_VT = 1
local EXTRA_STYLE = 0x80

ffi.cdef([[
typedef struct GhosttyTerminalImpl* GhosttyTerminal;
typedef struct GhosttyFormatterImpl* GhosttyFormatter;
typedef struct { uint8_t r, g, b; } GhosttyColorRgb;
int ghostty_terminal_new(const void* allocator, GhosttyTerminal* terminal, uint16_t cols, uint16_t rows);
void ghostty_terminal_free(GhosttyTerminal terminal);
int ghostty_terminal_set(GhosttyTerminal terminal, int option, const void* value);
void ghostty_terminal_vt_write(GhosttyTerminal terminal, const uint8_t* data, size_t len);
int ghostty_formatter_terminal_new(const void* allocator, GhosttyFormatter* formatter, GhosttyTerminal terminal);
int ghostty_formatter_set(GhosttyFormatter formatter, int option, const void* value);
int ghostty_formatter_format_alloc(GhosttyFormatter formatter, const void* allocator, uint8_t** out_ptr, size_t* out_len);
void ghostty_formatter_free(GhosttyFormatter formatter);
void ghostty_free(const void* allocator, uint8_t* ptr, size_t len);
void ghostty_color_palette_default(GhosttyColorRgb* out);
]])

local lib
local loaded = false
local palette

local function candidates()
  local listed = os.getenv(ghostty.ENV)
  local extension = ffi.os == 'OSX' and '.dylib' or '.so'
  local out = {}

  if listed and listed ~= '' then out[#out + 1] = listed end

  out[#out + 1] = (os.getenv('HOME') or '') .. ghostty.PREFIX .. ghostty.LIBRARY .. extension
  out[#out + 1] = ghostty.LIBRARY

  return out
end

function ghostty.load()
  if loaded then return lib end

  loaded = true

  for _, path in ipairs(candidates()) do
    local ok, found = pcall(ffi.load, path)

    if ok then
      lib = found
      break
    end
  end

  return lib
end

function ghostty.reset(library)
  lib, loaded, palette = library or nil, library ~= nil, nil
end

function ghostty.palette(n)
  if not palette then
    palette = ffi.new('GhosttyColorRgb[256]')
    lib.ghostty_color_palette_default(palette)
  end

  local rgb = palette[n]

  return { red = rgb.r, green = rgb.g, blue = rgb.b }
end

function ghostty.terminal(cols, rows)
  local handle = ffi.new('GhosttyTerminal[1]')

  if lib.ghostty_terminal_new(nil, handle, cols, rows) ~= 0 then return nil end

  local unlimited = ffi.new('size_t[1]', ffi.cast('size_t', -1))

  lib.ghostty_terminal_set(handle[0], OPT_SCROLLBACK_MAX_LINES, unlimited)
  lib.ghostty_terminal_set(handle[0], OPT_SCROLLBACK_MAX_BYTES, unlimited)

  return ffi.gc(handle[0], lib.ghostty_terminal_free)
end

function ghostty.free(handle)
  lib.ghostty_terminal_free(ffi.gc(handle, nil))
end

function ghostty.write(handle, bytes)
  lib.ghostty_terminal_vt_write(handle, bytes, #bytes)
end

function ghostty.format(handle)
  local formatter = ffi.new('GhosttyFormatter[1]')

  if lib.ghostty_formatter_terminal_new(nil, formatter, handle) ~= 0 then return nil end

  lib.ghostty_formatter_set(formatter[0], FORMATTER_OPT_EMIT, ffi.new('int[1]', FORMAT_VT))
  lib.ghostty_formatter_set(formatter[0], FORMATTER_OPT_UNWRAP, ffi.new('bool[1]', true))
  lib.ghostty_formatter_set(formatter[0], FORMATTER_OPT_EXTRAS, ffi.new('uint32_t[1]', EXTRA_STYLE))

  local ptr, len = ffi.new('uint8_t*[1]'), ffi.new('size_t[1]')
  local text

  if lib.ghostty_formatter_format_alloc(formatter[0], nil, ptr, len) == 0 then
    text = len[0] > 0 and ffi.string(ptr[0], len[0]) or ''
    if ptr[0] ~= nil then lib.ghostty_free(nil, ptr[0], len[0]) end
  end

  lib.ghostty_formatter_free(formatter[0])

  return text
end

return ghostty
