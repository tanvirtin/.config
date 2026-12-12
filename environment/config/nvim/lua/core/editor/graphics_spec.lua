local graphics = require('core.editor.graphics')

local eq = assert.are.same

describe('core.editor.graphics:', function()
  before_each(function()
    graphics.reset()
  end)

  it('is unsupported where no terminal answers, such as a headless editor', function()
    eq(false, graphics.supported())
  end)

  it('hands out a fresh image id each time', function()
    local first = graphics.id()

    eq(first + 1, graphics.id())
    assert.is_true(first > graphics.BASE)
  end)

  it('sends pixels through a temporary file, placed at a cell, without moving the cursor', function()
    local sequence = graphics.sequence(7, 'abcdefgh', 2, 1, { row = 3, col = 5, cols = 4, rows = 2, z = -1 })
    local control, payload = sequence:match('\27_G([^;]*);([^\27]*)\27\\')
    local path = vim.base64.decode(payload)

    eq('a=T,i=7,p=1,f=32,s=2,v=1,t=t,c=4,r=2,z=-1,C=1,q=2', control)
    assert.is_truthy(path:find('tty-graphics-protocol', 1, true))
    eq({ 'abcdefgh' }, vim.fn.readfile(path))
    assert.is_truthy(sequence:find('\27[3;5H', 1, true))
    eq('\0277', sequence:sub(1, 2))
    eq('\0278', sequence:sub(-2))
  end)

  it('places without its own synchronized update, which would end the editor frame it lands in', function()
    eq(nil, graphics.sequence(7, 'ab', 1, 1, { row = 1, col = 1, cols = 1, rows = 1 }):find('2026', 1, true))
  end)

  it('frees the image it replaces in the same update', function()
    local sequence = graphics.sequence(8, 'abcd', 1, 1, { row = 1, col = 1, cols = 1, rows = 1 }, 7)

    assert.is_truthy(sequence:find('\27_Ga=d,d=I,i=7,q=2\27\\', 1, true))
  end)

  it('places an uploaded image on a virtual placement', function()
    local control = graphics.upload_sequence(7, 'abcdefgh', 2, 1, 4, 2):match('\27_G([^;]*);')

    eq('a=T,U=1,i=7,f=32,s=2,v=1,t=t,c=4,r=2,q=2', control)
  end)

  it('uploads without its own synchronized update, which would end the editor frame it lands in', function()
    local sequence = graphics.upload_sequence(7, 'abcdefgh', 2, 1, 4, 2)

    eq('\27_G', sequence:sub(1, 3))
    eq(nil, sequence:find('2026', 1, true))
  end)

  it('loads and replaces rendered images in libghostty-vt', function()
    local ffi = require('ffi')
    local ghostty = require('core.system.vt.ghostty')
    local lib = ghostty.load()

    if not lib then return pending('libghostty-vt is unavailable') end

    ffi.cdef([[
    typedef struct { const uint8_t* ptr; size_t len; } GraphicsTestString;
    int ghostty_terminal_get(GhosttyTerminal terminal, int option, void* value);
    int ghostty_terminal_resize(GhosttyTerminal terminal, uint16_t cols, uint16_t rows,
                                uint32_t cell_width_px, uint32_t cell_height_px);
    const void* ghostty_kitty_graphics_image(void* graphics, uint32_t image_id);
    int ghostty_kitty_graphics_image_get(const void* image, int kind, void* out);
    ]])

    local terminal = assert(ghostty.terminal(20, 10))
    local first, second = graphics.id(), graphics.id()
    local place = { row = 3, col = 5, cols = 1, rows = 1, z = -1 }
    local pixels = '\255\0\0\255'
    local frame = graphics.sequence(first, pixels, 1, 1, place)
    local path = vim.base64.decode(frame:match('\27_G[^;]*;([^\27]*)\27\\'))
    local directory = assert(vim.uv.fs_realpath(vim.fs.dirname(path)))
    local medium = ffi.new('GraphicsTestString[1]', { { ffi.cast('const uint8_t*', directory), #directory } })
    local kitty = ffi.new('void*[1]')
    local data = ffi.new('GraphicsTestString[1]')

    local function storage()
      eq(0, lib.ghostty_terminal_get(terminal, 30, kitty))

      return kitty[0]
    end

    eq(0, lib.ghostty_terminal_resize(terminal, 20, 10, 8, 16))
    eq(0, lib.ghostty_terminal_set(terminal, 18, medium))

    ghostty.write(terminal, frame)

    local image = lib.ghostty_kitty_graphics_image(storage(), first)

    assert.is_true(image ~= nil)
    eq(0, lib.ghostty_kitty_graphics_image_get(image, 7, data))
    eq(pixels, ffi.string(data[0].ptr, data[0].len))

    ghostty.write(terminal, graphics.sequence(second, pixels, 1, 1, place, first))

    assert.is_true(lib.ghostty_kitty_graphics_image(storage(), first) == nil)
    assert.is_true(lib.ghostty_kitty_graphics_image(storage(), second) ~= nil)
    ghostty.free(terminal)
  end)

  it('places every upload again, so an animated image keeps resolving its placeholder', function()
    local first = graphics.upload_sequence(7, 'abcdefgh', 2, 1, 4, 2):match('\27_G([^;]*);')
    local second = graphics.upload_sequence(7, 'abcdefgh', 2, 1, 4, 2):match('\27_G([^;]*);')

    eq(first, second)
    eq('a=T,U=1,i=7,f=32,s=2,v=1,t=t,c=4,r=2,q=2', second)
  end)
end)
