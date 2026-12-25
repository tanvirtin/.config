local Summary = require('agent_ui.session.history.summary')

local eq = assert.are.same

describe('agent_ui.session.Summary:', function()
  it('summarises the session, its turn, tools, changes and kin', function()
    local history = {
      { kind = 'prompt', text = 'go' },
      { kind = 'tool_call', id = 't1', name = 'Bash', category = 'execute' },
      { kind = 'tool_update', id = 't1', status = 'completed' },
      { kind = 'tool_call', id = 't2', name = 'Edit', category = 'edit' },
      { kind = 'tool_update', id = 't2', status = 'failed' },
      { kind = 'message', text = 'fixed it' },
      { kind = 'stop', reason = 'end_turn' },
    }

    local text = Summary.build({
      key = 'h3',
      agent = 'claude',
      model = 'Haiku',
      state = 'done',
      title = 'Fix parser',
      history = history,
      times = { 1000, 2000, 3000, 4000, 5000, 6000, 7000 },
      now = 9000,
      changed = { { path = 'lua/a.lua', added = 2, removed = 1 } },
      waiting = { { kind = 'permission', tool = 'Edit', title = 'Allow Edit' } },
      queued = 2,
      parent = 'h1',
      children = { h5 = true, h4 = true },
      cost = 0.25,
    })

    assert.is_truthy(text:find('h3 · claude/Haiku · done · 6s · $0.25', 1, true))
    assert.is_truthy(text:find('\ntitle: Fix parser\n', 1, true))
    assert.is_truthy(text:find('turns: 1 · tools: 2 (execute 1, edit 1) · failed: 1 · stop: end_turn', 1, true))
    assert.is_truthy(text:find('changed: lua/a.lua (+2 -1)', 1, true))
    assert.is_truthy(text:find('waiting: Allow Edit · queued prompts: 2', 1, true))
    assert.is_truthy(text:find('parent: h1 · children: h4, h5', 1, true))
    assert.is_truthy(text:find('last reply: fixed it', 1, true))
    assert.is_truthy(text:find('error: none', 1, true))
  end)

  it('says none for missing changes, waiting, kin and reply, and reports the error', function()
    local text = Summary.build({
      key = 'h1',
      agent = 'claude',
      state = 'failed',
      history = {
        { kind = 'prompt', text = 'go' },
        { kind = 'error', message = 'usage limit reached' },
        { kind = 'stop', reason = 'error' },
      },
      times = { 0, 1000, 2000 },
      now = 3000,
    })

    assert.is_truthy(text:find('changed: none reported', 1, true))
    assert.is_truthy(text:find('waiting: none · queued prompts: 0', 1, true))
    assert.is_truthy(text:find('parent: none · children: none', 1, true))
    assert.is_truthy(text:find('last reply: none', 1, true))
    assert.is_truthy(text:find('error: usage limit reached', 1, true))
    assert.is_truthy(text:find('stop: error', 1, true))
  end)

  it('counts no turns or tools for an untouched session', function()
    local text = Summary.build({ key = 'h1', history = {}, times = {}, state = 'idle' })

    assert.is_truthy(text:find('turns: 0 · tools: 0 · failed: 0 · stop: none', 1, true))
  end)

  it('shows 15 changed files and says how many more there are', function()
    local changed = {}

    for i = 1, 20 do
      changed[i] = { path = 'f' .. i .. '.lua', added = i, removed = 0 }
    end

    local text = Summary.build({ key = 'h1', history = {}, times = {}, changed = changed })

    assert.is_truthy(text:find('f15.lua (+15 -0)', 1, true))
    assert.is_falsy(text:find('f16.lua', 1, true))
    assert.is_truthy(text:find('and 5 more', 1, true))
  end)

  it('trims the last reply to 800 characters and says so', function()
    local text = Summary.build({
      key = 'h1',
      history = {
        { kind = 'prompt', text = 'go' },
        { kind = 'message', text = string.rep('a', 1200) },
        { kind = 'stop', reason = 'end_turn' },
      },
      times = { 0, 1000, 2000 },
    })

    assert.is_truthy(text:find('(truncated)', 1, true))
    assert.is_falsy(text:find(string.rep('a', 801), 1, true))
  end)

  it('keeps the whole summary at 3000 characters', function()
    local changed, children = {}, {}

    for i = 1, 20 do
      changed[i] = { path = string.rep('p', 200) .. i, added = 1, removed = 1 }
    end

    for i = 1, 200 do
      children['h' .. i] = true
    end

    local text = Summary.build({
      key = 'h1',
      title = string.rep('t', 500),
      history = {
        { kind = 'prompt', text = 'go' },
        { kind = 'message', text = string.rep('r', 1200) },
        { kind = 'stop', reason = 'end_turn' },
      },
      times = { 0, 1000, 2000 },
      changed = changed,
      children = children,
    })

    assert.is_true(#text <= Summary.LIMIT)
  end)
end)
