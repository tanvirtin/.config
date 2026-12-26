local vt = require('core.system.vt')

local eq = assert.are.same

local native = vt.available() and it or pending

describe('core.system.vt:', function()
  describe('screen', function()
    native('keeps only the final frame of a redrawn line', function()
      local lines = (vt.screen('progress [=   ] 10%\rprogress [====] 100%\nspin |\b/\b-\bdone\nred plain\rXY') or {}).lines

      eq({ 'progress [====] 100%', 'spin done', 'XYd plain' }, lines)
    end)

    native('gives the screen as plain text, and plain text back as it was', function()
      eq('XYd plain\nok', vt.plain('red plain\rXY\n\27[32mok\27[0m\n'))
      eq('as is\n', vt.plain('as is\n'))
    end)

    native('erases what an erase-line code clears', function()
      eq({ 'D' }, (vt.screen('ABC\27[2K\27[1GD') or {}).lines)
    end)

    native('keeps blank lines between output and drops the trailing ones', function()
      eq({ '', 'a', '', 'b' }, (vt.screen('\na\n\nb\n\n') or {}).lines)
    end)

    native('expands tabs to the tab stops', function()
      eq({ '        x' }, (vt.screen('\tx') or {}).lines)
    end)

    native('resolves palette colours above 15 to hex', function()
      local screen = vt.screen('\27[38;5;196mx')
      local runs = screen and screen.runs

      eq('#ff0000', runs[1][4].fg)
    end)

    native('writes into an open screen chunk by chunk', function()
      local screen = vt.open()

      screen:write('a 10%')
      eq({ 'a 10%' }, screen:read().lines)
      screen:write('\ra 99%')
      eq({ 'a 99%' }, screen:read().lines)
      screen:close()
    end)

    native('joins a line longer than the terminal back together', function()
      local long = string.rep('x', vt.COLS + 10)

      eq({ long }, (vt.screen(long) or {}).lines)
    end)
  end)

  describe('available', function()
    after_each(function()
      vt._reset()
    end)

    it('reports a missing library, and screen returns nothing', function()
      vt._reset(false)

      eq(false, vt.available())
      eq(nil, (vt.screen('x') or {}).lines)
      eq(nil, vt.open())
      eq('b', vt.plain('a\rb'))
    end)
  end)
end)
