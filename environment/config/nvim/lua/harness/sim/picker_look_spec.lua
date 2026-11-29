local Look = require('ui.sim.Look')
local Scene = require('harness.sim.picker_scene')

local eq = assert.are.same

-- The ratchet: findings that were here before this spec existed. Key them by
-- "<look>/<state>:<signature>" and delete an entry once the defect is fixed. Empty means the picker
-- is clean in every look; anything new fails the spec.
local KNOWN = {}

local function unknown(look, state, found)
  local out = {}

  for _, item in ipairs(found) do
    local key = look.name .. '/' .. state.name .. ':' .. item.signature

    if not KNOWN[key] then out[#out + 1] = item end
  end

  return out
end

local function check_footer(terminal, where)
  local footer = Scene.footer(terminal)
  local row = Scene.footer_row(terminal)

  assert.is_truthy(row, 'no hint line on screen at ' .. where)
  assert.is_true(
    #footer.line <= footer.width,
    string.format('%d-cell footer in %d cells at %s', #footer.line, footer.width, where)
  )
  assert.is_truthy(footer.line:match('close$'), 'the hint line is cut short at ' .. where .. ': ' .. footer.line)

  local screen = terminal:lines()[row]

  for _, hint in ipairs({ '<CR> open', '<Tab> new', '<Esc> close' }) do
    assert.is_truthy(screen:find(hint, 1, true), hint .. ' missing at ' .. where .. ': ' .. screen)
  end
end

describe('harness.sim picker:', function()
  local terminal

  after_each(function()
    if terminal then terminal:close() end

    terminal = nil
  end)

  for _, look in ipairs(Scene.LOOKS) do
    for _, state in ipairs(Scene.STATES) do
      it('paints ' .. state.name .. ' cleanly in ' .. look.name, function()
        terminal = Scene.boot(look)
        Scene.state(terminal, state.name)

        eq('', Look.report(unknown(look, state, Scene.audit(terminal)), 6))
        eq({}, Scene.undefined(terminal))

        if state.name == 'sessions' then check_footer(terminal, look.name .. ' 100x28') end
      end)
    end
  end

  for _, look in ipairs({ Scene.LOOKS[1], Scene.LOOKS[4] }) do
    for _, size in ipairs({ Scene.SIZES[1], Scene.SIZES[3] }) do
      it(string.format('keeps the hints whole at %dx%d in %s', size.width, size.height, look.name), function()
        terminal = Scene.boot(look, size)

        check_footer(terminal, string.format('%s %dx%d', look.name, size.width, size.height))
      end)
    end
  end
end)
