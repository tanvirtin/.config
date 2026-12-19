local target = require('agent_ui.composer.target')

local eq = assert.are.same

describe('composer target', function()
  local one = { key = 'one' }
  local two = { key = 'two' }
  local child = { key = 'child', parent = 'one' }
  local closed = { key = 'closed', state = 'closed' }

  it('honors the explicitly selected session, including a child', function()
    eq(child, target.resolve(child, { one, two }))
  end)

  it('falls back to the only live root session', function()
    eq(one, target.resolve(closed, { child, closed, one }))
  end)

  it('offers only eligible sessions when a choice is needed', function()
    local selected, choices = target.resolve(nil, { child, one, closed, two })

    assert.is_nil(selected)
    eq({ one, two }, choices)
  end)

  it('returns no choices when a new session is needed', function()
    local selected, choices = target.resolve(nil, { child, closed })

    assert.is_nil(selected)
    eq({}, choices)
  end)
end)
