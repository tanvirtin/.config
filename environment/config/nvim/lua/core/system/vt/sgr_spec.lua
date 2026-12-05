local sgr = require('core.system.vt.sgr')

local eq = assert.are.same

describe('core.system.vt.sgr:', function()
  it('splits the formatted screen into lines and style runs', function()
    local lines, runs = sgr.parse('\27[0m\27[1m\27[38;5;1merror\27[0m: x\r\nnext\27[0m')

    eq({ 'error: x', 'next' }, lines)
    eq({ { 1, 0, 5, { bold = true, fg = 1 } } }, runs)
  end)

  it('reads truecolour and background codes', function()
    local _, runs = sgr.parse('\27[38;2;255;128;0ma\27[0m\27[48;5;2mb\27[0m')

    eq({ fg = '#ff8000' }, runs[1][4])
    eq({ bg = 2 }, runs[2][4])
  end)

  it('resolves palette colours above 15 through the palette it is given', function()
    local _, runs = sgr.parse('\27[38;5;196mx', function()
      return 255, 0, 0
    end)

    eq({ fg = '#ff0000' }, runs[1][4])
  end)

  it('turns a cursor-forward gap into spaces without a style', function()
    local lines, runs = sgr.parse('\27[4mu\27[3Cv')

    eq({ 'u   v' }, lines)
    eq({ { 1, 0, 1, { underline = true } }, { 1, 4, 5, { underline = true } } }, runs)
  end)

  it('clears one attribute without the others', function()
    local _, runs = sgr.parse('\27[1;3ma\27[23mb')

    eq({ bold = true, italic = true }, runs[1][4])
    eq({ bold = true }, runs[2][4])
  end)

  it('carries a style onto the next line until it is reset', function()
    local _, runs = sgr.parse('\27[33mstart\r\nmiddle\27[0m end')

    eq({ { 1, 0, 5, { fg = 3 } }, { 2, 0, 6, { fg = 3 } } }, runs)
  end)

  it('strips escapes and keeps the last frame of each line when there is no terminal', function()
    eq('build done\nnext', sgr.strip('build 10%\r\27[32mbuild done\27[0m\r\n\27]8;;x\7next\n'))
  end)

  it('measures columns in bytes for wide text', function()
    local _, runs = sgr.parse('日本\27[3mx')

    eq({ { 1, 6, 7, { italic = true } } }, runs)
  end)
end)
