local text = require('core.text')
local glyph = require('ui.design.glyph')
local Tile = require('ui.pixel.Tile')
local graphics = require('core.editor.graphics')
local clock = require('ui.clock')
local indicators = require('ui.pixel.indicators')
local theme = require('harness.transcript.theme')

local eq = assert.are.same

describe('harness.transcript.theme:', function()
  it('formats durations from a second up, in minutes past one', function()
    assert.is_nil(theme.duration(nil))
    assert.is_nil(theme.duration(999))
    eq('4s', theme.duration(4200))
    eq('2m 5s', theme.duration(125000))
  end)

  it('keeps the working words on one beat: twelve pulse steps', function()
    eq(require('ui.design.motion').DURATION.deliberate, theme.beat())
  end)

  describe('without pixels', function()
    local available

    before_each(function()
      available = Tile.available
      Tile.available = function()
        return false
      end
    end)

    after_each(function()
      Tile.available = available
    end)

    it('breathes the running mark between success and muted', function()
      eq({ glyph.STATUS.current .. ' ', 'UiBreathRunning1' }, theme.loader('busy', 0))
      eq({ glyph.STATUS.current .. ' ', 'UiBreathRunning1' }, theme.loader('busy', 100))
      eq({ glyph.STATUS.current .. ' ', 'UiBreathRunning2' }, theme.loader('busy', 300))
    end)

    it('gives each kind of loader its own group', function()
      eq({ glyph.STATUS.current .. ' ', 'UiBreathThought1' }, theme.loader('thinking', 0))
      eq({ glyph.STATUS.attention .. ' ', 'UiWarn' }, theme.loader('waiting', 0))
      eq({ '⡇ ', 'UiAccent' }, theme.loader('loading', 0))
      eq({ '· ', 'UiMuted' }, theme.loader('idle', 0))
    end)

    it('shows the running mark on the working line and in the working text', function()
      eq({ { glyph.STATUS.current, 'UiBreathRunning1' } }, theme.working(0))
      eq({ { glyph.STATUS.current, 'UiBreathRunning2' } }, theme.working(300))
      eq({ { glyph.STATUS.current, 'UiBreathError1' } }, theme.working(0, nil, 'fail'))
      eq({ { glyph.STATUS.attention, 'UiWarn' } }, theme.working(0, nil, 'wait'))
      eq(glyph.STATUS.current, theme.working_text())
      eq('UiBreathRunning2', theme.working_group(300))
    end)
  end)

  describe('with pixels', function()
    local original

    before_each(function()
      original = { available = Tile.available, upload = graphics.upload, delete = graphics.delete }
      Tile.available = function()
        return true
      end
      graphics.upload = function() end
      graphics.delete = function() end
    end)

    after_each(function()
      indicators.stop()
      clock.stop()
      Tile.drain()
      Tile.available, graphics.upload, graphics.delete = original.available, original.upload, original.delete
    end)

    it('draws each loader as the pixel chunk of its kind', function()
      eq(indicators.chunk('busy'), theme.loader('busy', 0))
      eq(indicators.chunk('loading'), theme.loader('loading', 900))
      eq(indicators.chunk('waiting'), theme.loader('waiting', 0))
    end)

    it('shows the clean busy indicator on the working line', function()
      eq({ indicators.chunk('busy') }, theme.working(0))
    end)
  end)

  describe('reduced motion', function()
    local settings = require('harness.settings.theme')

    before_each(function()
      settings:assign({ motion = vim.tbl_extend('force', settings:get('motion'), { reduced = true }) })
    end)

    after_each(function()
      settings:assign({ motion = vim.tbl_extend('force', settings:get('motion'), { reduced = false }) })
    end)

    it('holds the loaders and the working line still, whatever the time', function()
      eq({ { glyph.STATUS.current, 'UiToolDone' } }, theme.working(0))
      eq({ glyph.STATUS.current .. ' ', 'UiToolDone' }, theme.loader('busy', 500))
      eq({ glyph.STATUS.current .. ' ', 'UiToolDone' }, theme.loader('busy', 9000))
      eq({ glyph.STATUS.current .. ' ', 'UiThought' }, theme.loader('thinking', 500))
      eq({ '⡇ ', 'UiAccent' }, theme.loader('loading', 900))
    end)

    it('holds shimmering and breathing text on its rest colour, whatever the time', function()
      for _, now in ipairs({ 0, 450, 1300 }) do
        eq({ { 'working', 'UiMuted' } }, theme.shimmer('working', 'Accent', now, 'UiMuted'))
        eq('UiWarn', theme.breath('Warn', now, 'UiWarn'))
      end
    end)

    it('never flashes a finished tool', function()
      local Flashes = require('harness.transcript.effects.Flashes')
      local flashes = Flashes(require('core.editor.Buffer')():create(false, true))

      eq(false, flashes:scan({ { kind = 'tool', id = 't', start = 0, finished = 1000, status = 'completed' } }, 1000))
    end)

    it('shows a toast at full strength at once, with no timer left running once it is gone', function()
      local Toast = require('harness.ui.Toast')
      local window = Toast.show('hi')

      eq(12, window:get_option('winblend'))
      Toast.dismiss()
    end)
  end)

  it('pluralises counts', function()
    eq('1 tool', theme.plural(1, 'tool'))
    eq('3 tools', theme.plural(3, 'tool'))
  end)
end)
