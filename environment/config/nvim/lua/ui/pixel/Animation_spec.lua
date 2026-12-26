local Timer = require('core.Timer')
local Tile = require('ui.pixel.Tile')
local graphics = require('core.editor.graphics')
local highlight = require('core.editor.highlight')
local clock = require('ui.clock')
local Animation = require('ui.pixel.Animation')

local eq = assert.are.same

describe('ui.pixel.Animation:', function()
  local now_ms, uploads, deleted, animations, original

  local function animate(options)
    local animation = Animation(options)

    animations[#animations + 1] = animation

    return animation
  end

  local function painter()
    local calls = {}

    return {
      calls = calls,
      paint = function(bitmap, index, animation)
        calls[#calls + 1] = { index = index, animation = animation, bitmap = bitmap }
        bitmap:rect(0, 0, 4, 4, { index * 10, 0, 0 }, 1)
      end,
    }
  end

  before_each(function()
    now_ms, uploads, deleted, animations = 0, 0, {}, {}
    original = {
      available = Tile.available,
      now = Timer.now,
      upload = graphics.upload,
      delete = graphics.delete,
      set = highlight.set,
    }
    Tile.available = function()
      return true
    end
    Timer.now = function()
      return now_ms
    end
    graphics.upload = function()
      uploads = uploads + 1
    end
    graphics.delete = function(id)
      deleted[#deleted + 1] = id
    end
  end)

  after_each(function()
    for _, animation in ipairs(animations) do
      animation:stop()
    end
    clock.stop()
    Tile.drain()
    Tile.available, Timer.now = original.available, original.now
    graphics.upload, graphics.delete = original.upload, original.delete
    highlight.set = original.set
  end)

  it('is nothing where there are no pixels', function()
    Tile.available = function()
      return false
    end
    local animation = animate({ cols = 2, draw = function() end })

    eq(nil, animation:chunks())
    eq(false, animation:active())
    eq(0, clock.count())
  end)

  it('bakes every frame on the first chunks call, and holds one step on the clock', function()
    local calls_result = painter()
    local calls, draw = calls_result.calls, calls_result.paint
    local animation = animate({ cols = 2, frames = 4, draw = draw })

    local chunks = animation:chunks(1)

    eq(2, vim.fn.strdisplaywidth(chunks[1][1]))
    eq(true, animation:active())
    eq(1, clock.count())
    eq(
      { 1, 2, 3, 4 },
      vim.tbl_map(function(call)
        return call.index
      end, calls)
    )
    eq(animation, calls[1].animation)
    eq(4, uploads)
  end)

  it('shows the frame of the clock, a step a frame by default, and never paints again', function()
    local calls_result = painter()
    local calls, draw = calls_result.calls, calls_result.paint
    local animation = animate({ cols = 1, frames = 3, draw = draw })
    local groups = {}

    for step = 0, 3 do
      now_ms = step * clock.STEP_MS
      groups[step + 1] = animation:chunks()[1][2]
    end

    eq(3, #calls)
    eq(3, uploads)
    assert.is_true(groups[1] ~= groups[2] and groups[2] ~= groups[3])
    eq(groups[1], groups[4])
  end)

  it('spreads its frames over period_ms', function()
    local animation = animate({ cols = 1, frames = 4, period_ms = 800, draw = function() end })

    eq({ 1, 1, 2, 4, 1 }, {
      animation:index(0),
      animation:index(199),
      animation:index(200),
      animation:index(799),
      animation:index(800),
    })
  end)

  it('steps a duration animation from its first frame to its last', function()
    local animation = animate({ cols = 1, frames = 5, duration_ms = 500, started = 1000, draw = function() end })

    eq({ 1, 3, 5, 5 }, {
      animation:index(1000),
      animation:index(1250),
      animation:index(1499),
      animation:index(2000),
    })
    eq({ 1000, 1500 }, { animation:at(1), animation:at(5) })
  end)

  it('defines no highlight once its frames are baked', function()
    local sets = 0
    local animation = animate({ cols = 1, frames = 3, draw = painter().paint })

    animation:chunks()
    highlight.set = function()
      sets = sets + 1
    end

    for step = 1, 30 do
      now_ms = step * clock.FRAME_MS
      animation:chunks()
      clock.step(now_ms)
    end

    eq(0, sets)
  end)

  it('stops once nobody has asked for it for longer than linger_ms', function()
    local animation = animate({ cols = 1, linger_ms = 500, draw = function() end })

    animation:chunks()
    clock.step(500)
    eq(true, animation:active())

    clock.step(600)
    eq(false, animation:active())
    eq(0, clock.count())
  end)

  it('keeps going while chunks keeps being asked for', function()
    local animation = animate({ cols = 1, linger_ms = 500, draw = function() end })

    animation:chunks()
    now_ms = 400
    animation:chunks()
    clock.step(800)
    eq(true, animation:active())

    clock.step(1000)
    eq(false, animation:active())
  end)

  it('keeps the picture it last showed when it stops, instead of blanking its cells', function()
    local animation = animate({ cols = 1, frames = 2, draw = painter().paint })
    local group = animation:chunks()[1][2]

    animation:stop()

    eq({}, deleted)
    assert.is_true(vim.api.nvim_get_hl(0, { name = group }).fg ~= nil)
  end)

  it('rebakes from the image cache after a stop, uploading nothing new', function()
    local animation = animate({ cols = 1, frames = 3, draw = painter().paint })

    animation:chunks()
    animation:stop()
    animation:chunks()

    eq(3, uploads)
  end)

  it('bakes again after invalidate', function()
    local calls_result = painter()
    local calls, draw = calls_result.calls, calls_result.paint
    local animation = animate({ cols = 1, frames = 2, draw = draw })

    animation:chunks()
    animation:invalidate()
    animation:chunks()

    eq(4, #calls)
  end)

  it('measures elapsed time from the first chunks call of a run', function()
    now_ms = 300
    local animation = animate({ cols = 1, draw = function() end })

    eq(0, animation:elapsed(300))
    animation:chunks()
    eq(250, animation:elapsed(550))
  end)

  it('measures elapsed time from a started time given in the constructor', function()
    local animation = animate({ cols = 1, started = 100, draw = function() end })

    now_ms = 300
    animation:chunks()

    eq(100, animation.started)
    eq(250, animation:elapsed(350))
  end)

  it('starts a new run from the next chunks call after it stopped', function()
    local animation = animate({ cols = 1, draw = function() end })

    animation:chunks()
    animation:stop()
    now_ms = 1000
    animation:chunks()

    eq(1000, animation.started)
  end)

  it('runs for its duration without chunks calls, then lingers and stops', function()
    local animation = animate({ cols = 1, linger_ms = 100, duration_ms = 200, draw = function() end })

    animation:chunks()
    clock.step(250)
    eq(true, animation:active())

    clock.step(300)
    eq(false, animation:active())
    eq(0, clock.count())
  end)

  it('keeps each animation on its own clock subscription', function()
    local first = animate({ cols = 1, draw = function() end })
    local second = animate({ cols = 1, draw = function() end })

    first:chunks()
    second:chunks()
    eq(2, clock.count())

    first:stop()
    eq(1, clock.count())
    eq(true, second:active())
  end)

  it('runs on the real timer and stops when nobody asks for it', function()
    Timer.now = function()
      return vim.uv.now()
    end
    local animation = animate({ cols = 1, linger_ms = 0, draw = function() end })

    animation:chunks()
    vim.wait(500, function()
      return not animation:active()
    end, 10)

    eq(false, animation:active())
  end)
end)
