local Look = require('ui.sim.Look')

local eq = assert.are.same

local function cell(char, fg, bg, group)
  return { char = char, fg = fg, bg = bg, group = group, groups = { group or 'Normal' } }
end

local function row(bgs, char, fg)
  local cells = {}

  for index, bg in ipairs(bgs) do
    cells[index] = cell(char or 'x', fg or '#ffffff', bg)
  end

  return cells
end

describe('ui.sim.Look:', function()
  it('measures contrast from black to white as 21', function()
    assert.is_true(math.abs(Look.ratio('#000000', '#ffffff') - 21) < 0.01)
    eq(1, Look.ratio('#336699', '#336699'))
  end)

  it('flags text it cannot read, and leaves blanks and decoration alone', function()
    local grid =
      { { cell('a', '#777777', '#808080'), cell(' ', '#777777', '#808080'), cell('─', '#777777', '#808080') } }
    local found = Look.contrast(grid)

    eq(1, #found)
    eq('a', found[1].char)
  end)

  it('accepts text that clears the minimum', function()
    eq({}, Look.contrast({ row({ '#000000' }, 'a', '#ffffff') }))
  end)

  it('flags a short patch of another background inside a band', function()
    local found = Look.holes({ row({ '#111111', '#111111', '#222222', '#111111', '#111111' }) })

    eq(1, #found)
    eq(3, found[1].col)
  end)

  it('does not flag an edge, a wide change, or a band that simply ends', function()
    eq({}, Look.holes({ row({ '#222222', '#111111', '#111111' }) }))
    eq({}, Look.holes({ row({ '#111111', '#222222', '#222222', '#222222', '#222222', '#111111' }) }))
    eq({}, Look.holes({ row({ '#111111', '#111111', '#222222' }) }))
  end)

  it('names a finding by its rule and groups, whichever breath frame it was on', function()
    local grid = { { cell('a', '#777777', '#808080', 'UiBreathWarn3') } }

    grid[1][1].groups = { 'UiBreathWarn3', 'UiSurfaceWarn' }

    eq('contrast:UiBreathWarn+UiSurfaceWarn', Look.audit(grid)[1].signature)
  end)

  it('flags a band whose rows do not end together', function()
    local grid = {
      row({ '#222222', '#222222', '#222222', '#222222', '#000000' }),
      row({ '#222222', '#222222', '#222222', '#222222', '#000000' }),
      row({ '#222222', '#222222', '#222222', '#000000', '#000000' }),
    }
    local found = Look.ragged(grid, '#000000')

    eq(1, #found)
    eq(3, found[1].row)
  end)

  it('leaves a band that ends together, and the plain background, alone', function()
    eq(
      {},
      Look.ragged({ row({ '#222222', '#222222', '#000000' }), row({ '#222222', '#222222', '#000000' }) }, '#000000')
    )
    eq({}, Look.ragged({ row({ '#000000', '#000000' }), row({ '#000000' }) }, '#000000'))
  end)

  it('can skip a rule', function()
    eq({}, Look.audit({ { cell('a', '#777777', '#808080') } }, { skip = { contrast = true } }))
  end)
end)
