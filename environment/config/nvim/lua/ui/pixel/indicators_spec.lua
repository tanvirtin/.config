local Tile = require('ui.pixel.Tile')
local graphics = require('core.editor.graphics')
local Bitmap = require('ui.pixel.Bitmap')
local clock = require('ui.clock')
local indicators = require('ui.pixel.indicators')

local eq = assert.are.same

local RGB = { 255, 200, 100 }
local ROLE = 'accent'

local function fresh(cols, rows)
  return Bitmap.new(cols * Tile.CELL[1], rows * Tile.CELL[2])
end

local function alpha(bitmap, x, y)
  return bitmap:pixel(x, y).alpha
end

local function lit(bitmap)
  local count = 0

  for y = 0, bitmap.height - 1 do
    for x = 0, bitmap.width - 1 do
      if alpha(bitmap, x, y) > 0 then count = count + 1 end
    end
  end

  return count
end

local function snapshot(bitmap)
  local out = {}

  for y = 0, bitmap.height - 1 do
    for x = 0, bitmap.width - 1 do
      local pixel = bitmap:pixel(x, y)
      out[#out + 1] = table.concat({ pixel.red, pixel.green, pixel.blue, pixel.alpha }, ',')
    end
  end

  return table.concat(out, ';')
end

local function bounds(bitmap)
  local minx, miny, maxx, maxy = bitmap.width, bitmap.height, -1, -1

  for y = 0, bitmap.height - 1 do
    for x = 0, bitmap.width - 1 do
      if alpha(bitmap, x, y) > 0 then
        minx, miny = math.min(minx, x), math.min(miny, y)
        maxx, maxy = math.max(maxx, x), math.max(maxy, y)
      end
    end
  end

  return { min_x = minx, min_y = miny, max_x = maxx, max_y = maxy }
end

describe('ui.pixel.indicators:', function()
  local original, uploads

  before_each(function()
    uploads = 0
    original = { available = Tile.available, upload = graphics.upload, delete = graphics.delete }
    graphics.upload = function()
      uploads = uploads + 1
    end
    graphics.delete = function() end
    Tile.available = function()
      return true
    end
  end)

  after_each(function()
    indicators.stop()
    clock.stop()
    Tile.drain()
    Tile.available, graphics.upload, graphics.delete = original.available, original.upload, original.delete
  end)

  it('is nothing where there are no pixels', function()
    Tile.available = function()
      return false
    end

    eq(nil, indicators.chunk('busy', ROLE))
    eq(nil, indicators.chunk('rail', ROLE, 1, 3))
    eq(nil, indicators.finish('turn', 1000, 1100, false))
  end)

  it('refuses a kind it does not know', function()
    assert.has_error(function()
      indicators.chunk('bounce', ROLE)
    end, 'unknown indicator bounce (busy, thinking, waiting, loading, idle, rail)')

    assert.has_error(function()
      indicators.glyph('bounce', 0)
    end, 'unknown indicator bounce (busy, thinking, waiting, loading, idle, rail)')
  end)

  it('draws each kind two cells wide, and the rail one cell wide', function()
    for _, kind in ipairs({ 'thinking', 'waiting', 'loading', 'idle' }) do
      eq(2, vim.fn.strdisplaywidth(indicators.chunk(kind, ROLE)[1]))
    end

    eq(1, vim.fn.strdisplaywidth(indicators.chunk('rail', ROLE, 1, 3)[1]))
  end)

  it('shares one image between callers asking for the same indicator', function()
    local first = indicators.chunk('thinking', ROLE)
    local second = indicators.chunk('thinking', ROLE)

    eq(first, second)
    assert.is_true(uploads > 1 and uploads <= indicators.FRAMES.thinking)
    eq(1, indicators.count())
  end)

  it('keeps a different role or rail height as its own image', function()
    indicators.chunk('thinking', 'warn')
    indicators.chunk('thinking', 'accent')
    indicators.chunk('rail', 'warn', 1, 1)
    indicators.chunk('rail', 'warn', 1, 3)

    eq(4, indicators.count())
  end)

  it('uses the kind role when no role is given', function()
    eq(indicators.chunk('loading', 'accent'), indicators.chunk('loading'))
  end)

  it('gives each row of a rail its own line of the same image', function()
    assert.is_true(indicators.chunk('rail', ROLE, 1, 3)[1] ~= indicators.chunk('rail', ROLE, 3, 3)[1])
    eq(1, indicators.count())
  end)

  it('lights something in every animated drawing', function()
    for _, kind in ipairs({ 'busy', 'thinking', 'waiting', 'loading' }) do
      local bitmap = fresh(2, 1)

      indicators[kind](bitmap, 3, RGB)

      assert.is_true(lit(bitmap) > 0, kind)
    end

    local rail = fresh(1, 1)

    indicators.rail(rail, 3, RGB)

    assert.is_true(lit(rail) > 0)
  end)

  it('breathes busy as a full disc, all of it at once', function()
    assert.is_truthy(indicators.chunk('busy', ROLE))
    eq(1, indicators.count())

    local start, later, whole = fresh(2, 1), fresh(2, 1), fresh(2, 1)

    indicators.busy(start, 1, RGB)
    indicators.busy(later, 1 + indicators.FRAMES.busy / 2, RGB)
    indicators.dissolve(whole, 0, RGB)

    assert.is_true(lit(start) > 0)
    assert.is_true(alpha(start, start.width / 2, start.height / 2) > 0)
    assert.is_true(lit(start) < lit(whole))
    eq(0, alpha(start, 4, 16))
    assert.is_true(alpha(whole, 4, 16) > 0)
    assert.is_true(snapshot(start) ~= snapshot(later))

    local min_x_result = bounds(start)
    local minx, miny, maxx, maxy = min_x_result.min_x, min_x_result.min_y, min_x_result.max_x, min_x_result.max_y

    eq(start.width - 1 - maxx, minx)
    eq(start.height - 1 - maxy, miny)
  end)

  it('bakes the running disc in the themed success and muted colors and refreshes when they change', function()
    local hl = require('ui.hl')
    local frames = {}

    graphics.upload = function(_, bytes)
      frames[#frames + 1] = { bytes:byte((16 * 32 + 16) * 4 + 1, (16 * 32 + 16) * 4 + 4) }
    end
    hl.override({ UiToolDone = { fg = 0x00ff00 }, UiMuted = { fg = 0x808080 } })
    indicators.chunk('busy')

    eq({ 0, 255, 0, 255 }, frames[1])
    eq({ 128, 128, 128, 255 }, frames[5])

    frames = {}
    hl.override({ UiToolDone = { fg = 0x123456 } })
    indicators.chunk('busy')
    eq({ 0x12, 0x34, 0x56, 255 }, frames[1])
    hl.clear_overrides()
  end)

  it('draws waiting as the same attention mark at any time', function()
    local start, later = fresh(2, 1), fresh(2, 1)

    indicators.waiting(start, 0, RGB)
    indicators.waiting(later, 99, RGB)

    assert.is_true(lit(start) > 0)
    eq(snapshot(start), snapshot(later))
  end)

  it('spins loading as a clean ring, with no random noise between frames of one instant', function()
    local start, same, later = fresh(2, 1), fresh(2, 1), fresh(2, 1)

    indicators.loading(start, 0, RGB)
    indicators.loading(same, 0, RGB)
    indicators.loading(later, 100, RGB)

    assert.is_true(lit(start) > 0)
    eq(snapshot(start), snapshot(same))
    assert.is_true(snapshot(start) ~= snapshot(later))
  end)

  it('draws idle the same at any step', function()
    local early, late = fresh(2, 1), fresh(2, 1)

    indicators.idle(early, 0, RGB)
    indicators.idle(late, 9, RGB)

    eq(snapshot(early), snapshot(late))
  end)

  it('pulses thinking as a clean disc, with no random noise between frames of one instant', function()
    local start, same, later = fresh(2, 1), fresh(2, 1), fresh(2, 1)

    indicators.thinking(start, 0, RGB)
    indicators.thinking(same, 0, RGB)
    indicators.thinking(later, 300, RGB)

    assert.is_true(lit(start) > 0)
    assert.is_true(alpha(start, start.width / 2, start.height / 2) > 0)
    eq(snapshot(start), snapshot(same))
    assert.is_true(snapshot(start) ~= snapshot(later))
  end)

  it('is the whole disc at the start of a dissolve, and empty at the end', function()
    local start, done = fresh(2, 1), fresh(2, 1)

    indicators.dissolve(start, 0, RGB)
    indicators.dissolve(done, 1, RGB)

    assert.is_true(alpha(start, 16, 16) > 0)
    eq(0, alpha(start, 0, 0))
    eq(0, lit(done))
  end)

  it('gives a finish one two-cell chunk while it is fresh', function()
    local chunk = indicators.finish('turn', 1000, 1100, false)

    eq(2, vim.fn.strdisplaywidth(chunk[1]))
  end)

  it('ends a finish once FINISH_MS has passed', function()
    eq(nil, indicators.finish('turn', 1000, 1000 + indicators.FINISH_MS, false))
  end)

  it('keeps each finish key as its own burst, sharing an image only when the picture is the same', function()
    local first = indicators.finish('turn', 1000, 1100, false)
    local again = indicators.finish('turn', 1000, 1100, false)

    indicators.finish('tool', 1000, 1100, true)

    eq(first, again)
    eq(2, indicators.count())
  end)

  it('cycles the glyph frames with the step clock', function()
    eq(indicators.GLYPHS.busy[1], indicators.glyph('busy', 0))
    eq(indicators.GLYPHS.busy[2], indicators.glyph('busy', 100))
    eq(indicators.GLYPHS.busy[1], indicators.glyph('busy', 100 * #indicators.GLYPHS.busy))
    eq('⠋', indicators.GLYPHS.busy[1])
    eq(indicators.GLYPHS.busy[1], indicators.glyph('busy', nil))
  end)

  it('frees every image on stop', function()
    indicators.chunk('thinking', ROLE)
    indicators.chunk('rail', ROLE, 1, 2)
    indicators.chunk('idle', ROLE)

    eq(3, indicators.count())

    indicators.stop()

    eq(0, indicators.count())
  end)

  it('draws each animated kind from its frame index alone, the same every time, looping after its last', function()
    for _, kind in ipairs({ 'busy', 'loading', 'thinking', 'rail' }) do
      local frames = indicators.FRAMES[kind]
      local cols = kind == 'rail' and 1 or 2

      for index = 1, frames do
        local once, again = fresh(cols, 1), fresh(cols, 1)

        indicators[kind](once, index, RGB)
        indicators[kind](again, index, RGB)

        eq(snapshot(once), snapshot(again), kind .. ' ' .. index)
      end

      local first, wrapped = fresh(cols, 1), fresh(cols, 1)

      indicators[kind](first, 1, RGB)
      indicators[kind](wrapped, frames + 1, RGB)

      eq(snapshot(first), snapshot(wrapped), kind)
    end
  end)

  it('steps the rail by its frame index, not by the time', function()
    local rest, dim = fresh(1, 1), fresh(1, 1)

    indicators.rail(rest, 1, RGB)
    indicators.rail(dim, 1 + indicators.FRAMES.rail / 2, RGB)

    assert.is_true(snapshot(rest) ~= snapshot(dim))
  end)

  it('picks the frame of a kind from the clock, a fixed share of its period each', function()
    local each = indicators.PERIOD.busy / indicators.FRAMES.busy

    eq(1, indicators.frame('busy', 0))
    eq(2, indicators.frame('busy', each))
    eq(1, indicators.frame('busy', indicators.PERIOD.busy))
    eq(1, indicators.frame('waiting', 12345))
  end)

  it('uploads an animated indicator once, however long it is shown', function()
    for _ = 1, 50 do
      indicators.chunk('busy', ROLE)
      clock.step(require('core.Timer').now())
    end

    assert.is_true(uploads <= indicators.FRAMES.busy)
  end)

  it('steps every animated period on the step clock, so a frame never falls between two steps', function()
    for kind, frames in pairs(indicators.FRAMES) do
      eq(0, (indicators.PERIOD[kind] / frames) % require('ui.design.motion').STEP_MS, kind)
    end
  end)
end)
