local StoredSession = require('agent_ui.picker.StoredSession')

local eq = assert.are.same

describe('agent_ui.picker.StoredSession:', function()
  it('keeps the id, agent, title and last update of a stored session', function()
    local entry =
      StoredSession({ id = 'old', agent = 'claude', title = 'Yesterday', updated_at = '2026-10-17T09:30:00Z' })

    eq(
      { 'old', 'claude', 'Yesterday', '2026-10-17T09:30:00Z' },
      { entry.id, entry.agent, entry.title, entry.updated_at }
    )
  end)

  it('lets a session have no title or update time yet', function()
    local entry = StoredSession({ id = 'old', agent = 'claude' })

    eq({ nil, nil }, { entry.title, entry.updated_at })
  end)

  it('refuses a session without an id or an agent', function()
    assert.has_error(function()
      StoredSession({ agent = 'claude' })
    end)
    assert.has_error(function()
      StoredSession({ id = 'old' })
    end)
  end)
end)
