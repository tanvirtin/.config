local Screen = require('ui.sim.Screen')
local Tile = require('ui.pixel.Tile')
local VirtualClock = require('core.testing.VirtualClock')
local clock = require('ui.clock')
local indicators = require('ui.pixel.indicators')

local eq = assert.are.same

local function shown(chunk)
  return tonumber(chunk[2]:sub(#Tile.GROUP + 1))
end

describe('ui.sim pixels:', function()
  local time, screen

  local function play(kind, role, steps)
    local seen = {}

    for _ = 1, steps do
      seen[#seen + 1] = shown(indicators.chunk(kind, role))
      time:advance(clock.STEP_MS)
    end

    return seen
  end

  local function hashes(ids)
    return vim.tbl_map(function(id)
      return screen:hash(id)
    end, ids)
  end

  local function reset()
    indicators.stop()
    clock.stop()
    Tile.drain()
  end

  before_each(function()
    time = VirtualClock.install()
    screen = Screen.install()
    reset()
  end)

  after_each(function()
    reset()
    screen:uninstall()
    time:uninstall()
  end)

  it('shows more than one picture in a period, and uploads each picture once', function()
    local steps = math.ceil(indicators.PERIOD.thinking / clock.STEP_MS)
    local seen = hashes(play('thinking', 'accent', steps))
    local distinct, uploaded = {}, {}

    for _, hash in ipairs(seen) do
      distinct[hash] = true
    end

    for _, image in ipairs(screen.uploads) do
      local hash = Screen.digest(image.bytes)

      assert.is_nil(uploaded[hash])
      uploaded[hash] = true
    end

    assert.is_true(vim.tbl_count(distinct) > 1)
    assert.is_true(vim.tbl_count(distinct) <= indicators.FRAMES.thinking)
  end)

  it('repeats the same pictures every period', function()
    local steps = math.ceil(indicators.PERIOD.thinking / clock.STEP_MS)
    local first = hashes(play('thinking', 'accent', steps))
    local second = hashes(play('thinking', 'accent', steps))

    eq(first, second)
  end)

  it('lights pixels in every frame it shows', function()
    for _, id in ipairs(play('busy', nil, 24)) do
      assert.is_true(screen:lit(id) > 0)
    end
  end)

  it('draws the same pixels on every run', function()
    local steps = math.ceil(indicators.PERIOD.loading / clock.STEP_MS)
    local first = hashes(play('loading', 'accent', steps))

    reset()
    screen.uploads, screen.by_id = {}, {}

    eq(first, hashes(play('loading', 'accent', steps)))
  end)

  it('lets the clock go quiet once nobody asks for the animation', function()
    play('thinking', 'accent', 4)
    assert.is_true(clock.running())

    time:advance(indicators.LINGER_MS + 4 * clock.STEP_MS)

    eq(0, clock.count())
    assert.is_false(clock.running())
    eq(0, time:pending())
  end)

  it('keeps every image still on the terminal one the tile cache knows about', function()
    play('thinking', 'accent', 12)
    play('busy', nil, 12)
    play('loading', 'accent', 12)

    eq(Tile.frames(), #screen:live())
  end)

  it('dissolves a finish burst from full to empty', function()
    local finished = time.time
    local first, last

    for _ = 1, indicators.FINISH_FRAMES + 1 do
      local chunk = indicators.finish('turn', finished, time.time, false)

      if chunk then
        first = first or shown(chunk)
        last = shown(chunk)
      end

      time:advance(clock.STEP_MS)
    end

    assert.is_true(screen:lit(first) > screen:lit(last))
  end)
end)
