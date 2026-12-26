local fs = require('core.system.fs')
local store = require('agent.store')
local messages = require('agent.messages')

local eq = assert.are.same

local function build_history(prompt, answer)
  return assert(messages.load_json(vim.json.encode({
    { kind = 'request', blocks = { { block_kind = 'prompt', content = prompt } } },
    { kind = 'response', blocks = { { block_kind = 'text', content = answer } } },
  })))
end

describe('agent.store:', function()
  local root
  local original = store.get_root

  before_each(function()
    root = fs.tmpname()
    os.remove(root)
    fs.make_dir(root)
    store.get_root = function()
      return root
    end
  end)

  after_each(function()
    fs.remove_dir(root)
    store.get_root = original
  end)

  it('creates a session once and reads its meta back', function()
    assert.is_true(store.create_session('a', { cwd = '/w', updated_at = 5 }))
    eq({ cwd = '/w', updated_at = 5 }, store.read_session_meta('a'))
    assert.is_true(store.has_session('a'))
    assert.is_nil((store.create_session('a', {})))
  end)

  it('rejects IDs containing path syntax before accessing storage', function()
    for _, id in ipairs({ '', '.', '..', '../outside', '/outside', 'a/b', 'a\\b' }) do
      eq(false, store.has_session(id))
      eq(nil, (store.create_session(id, {})))
      eq(nil, (store.write_session_meta(id, {})))
      eq(nil, (store.append_history(id, {})))
      eq(nil, (store.read_session_meta(id)))
      eq(nil, (store.read_history(id) or {}).history)
      eq(nil, (store.delete_session(id)))
    end
  end)

  it('touches meta without losing the other fields', function()
    store.create_session('a', { cwd = '/w', updated_at = 5 })
    assert.is_true(store.update_session_meta('a', { updated_at = 9, title = 'hello' }))
    eq({ cwd = '/w', updated_at = 9, title = 'hello' }, store.read_session_meta('a'))
    assert.is_nil((store.update_session_meta('missing', {})))
  end)

  it('appends only the new messages and reads them all back in order', function()
    local first = build_history('hello', 'hi')
    local second = build_history('more', 'sure')

    store.create_session('a', { cwd = '/w' })
    assert.is_true(store.append_history('a', first, 0))

    local full = { first[1], first[2], second[1], second[2] }

    assert.is_true(store.append_history('a', full, 2))

    local history = (store.read_history('a') or {}).history

    eq(4, #history)
    eq('hello', history[1].blocks[1].content)
    eq('sure', history[4].blocks[1].content)
    assert.is_true(store.append_history('a', full, 4))
    eq(4, #(store.read_history('a') or {}).history)

    local records = assert(fs.read_file(fs.joinpath(root, 'a', 'history.jsonl')))
    eq(2, #records)
    eq('messages_appended', vim.json.decode(records[1]).record_kind)
    eq({ nil, 'history has changed' }, { store.append_history('a', second, 0) })
  end)

  it('rejects a history with a corrupt record between valid turns', function()
    store.create_session('a', { cwd = '/w' })
    store.append_history('a', build_history('hello', 'hi'), 0)

    local file = io.open(fs.joinpath(root, 'a', 'history.jsonl'), 'ab')

    file:write('not json\n')
    file:close()
    store.append_history('a', build_history('again', 'ok'), 0)

    local snapshot, err = store.read_history('a')
    local history = snapshot and snapshot.history
    eq(nil, history)
    eq('invalid history record 2 for a', err)
  end)

  it('rejects a persisted tool result without a matching call ID', function()
    assert.is_true(store.create_session('a', { cwd = '/w' }))
    local path = fs.joinpath(root, 'a', 'history.jsonl')
    local batch = {
      { kind = 'response', blocks = { { block_kind = 'tool-call', tool_name = 'probe', tool_call_id = 'known' } } },
      { kind = 'request', blocks = { { block_kind = 'tool-return', tool_name = 'probe', content = 'done' } } },
    }
    local file = assert(io.open(path, 'wb'))
    file:write(vim.json.encode(batch), '\n')
    file:close()
    local snapshot, err = store.read_history('a')
    local history = snapshot and snapshot.history
    eq(nil, history)
    eq('invalid history record 1 for a', err)

    batch[2].blocks[1].tool_call_id = 'unknown'
    file = assert(io.open(path, 'wb'))
    file:write(vim.json.encode(batch), '\n')
    file:close()
    local recovered, snapshot_err = store.read_history('a')
    history, err = recovered and recovered.history, snapshot_err
    eq(nil, history)
    eq('unmatched tool return unknown for a', err)
  end)

  it('does not treat an unanswered call in interrupted history as a pause', function()
    assert.is_true(store.create_session('a', { cwd = '/w' }))
    local path = fs.joinpath(root, 'a', 'history.jsonl')
    local interrupted = {
      kind = 'response',
      state = 'interrupted',
      blocks = { { block_kind = 'tool-call', tool_name = 'probe', tool_call_id = 'unfinished' } },
    }
    assert.is_true(store._put(path, vim.json.encode({ interrupted }) .. '\n'))

    local saved = store.load_session('a', '/w')
    local history, paused = saved and saved.history, saved and saved.paused
    eq('interrupted', history[1].state)
    assert.is_nil(paused)
  end)

  it('refuses a history that is missing or unreadable', function()
    store.create_session('a', { cwd = '/w' })
    assert.is_nil((store.read_history('a') or {}).history)
    assert.is_nil((store.read_history('nope') or {}).history)
  end)

  it('loads a session only from its own directory', function()
    store.create_session('a', { cwd = '/w', title = 't' })
    store.append_history('a', build_history('hello', 'hi'), 0)

    local saved = store.load_session('a', '/w')
    local meta, history = saved and saved.meta, saved and saved.history

    eq('t', meta.title)
    eq(2, #history)
    eq('the session belongs to another directory', select(2, store.load_session('a', '/other')))
    eq('no stored session x', select(2, store.load_session('x', '/w')))
  end)

  it('lists newest first for one directory and pages with a cursor', function()
    store.create_session('old', { cwd = '/w', updated_at = 1 })
    store.create_session('new', { cwd = '/w', updated_at = 3 })
    store.create_session('mid', { cwd = '/w', updated_at = 2 })
    store.create_session('far', { cwd = '/elsewhere', updated_at = 9 })

    local entries = store.find_sessions('/w').entries

    eq(
      { 'new', 'mid', 'old' },
      vim.tbl_map(function(entry)
        return entry.id
      end, entries)
    )

    local first_page = store.find_sessions('/w', 0, 2)
    local page, cursor = first_page.entries, first_page.cursor

    eq(2, #page)
    eq(2, cursor)

    local last_page = store.find_sessions('/w', cursor, 2)
    local rest, last = last_page.entries, last_page.cursor

    eq(
      { 'old' },
      vim.tbl_map(function(entry)
        return entry.id
      end, rest)
    )
    eq(nil, last)
  end)

  it('deletes a session and says so when it is missing', function()
    store.create_session('a', { cwd = '/w' })
    assert.is_true(store.delete_session('a'))
    assert.is_false(store.has_session('a'))
    eq('no stored session a', select(2, store.delete_session('a')))
  end)

  it('titles a session from its first prompt, shortened', function()
    eq('hello there', store.make_title('  hello\n there '))
    eq(
      'fix the bug',
      store.make_title(
        '<agent-instructions>rules</agent-instructions><editor-context>line 1</editor-context>fix the bug'
      )
    )
    assert.is_nil(store.make_title('<editor-context>only context</editor-context>'))
    assert.is_nil(store.make_title('   '))
    assert.is_true(#store.make_title(string.rep('word ', 40)) <= store.TITLE_LONG + 3)
    eq('hello', store.find_title(build_history('hello', 'hi')))
  end)

  it('repairs legacy context-wrapped titles from history when listing or loading', function()
    local wrapped = '<editor-context>The user is in the transcript</editor-context>Fix the picker'
    assert(store.create_session('legacy-list', { cwd = '/w', updated_at = 10, title = '<editor-context>The user...' }))
    assert(store.append_history('legacy-list', build_history(wrapped, 'done'), 0))

    local listed = store.collect_sessions('/w')
    eq('Fix the picker', listed[1].title)
    eq('Fix the picker', store.read_session_meta('legacy-list').title)

    assert(store.create_session('legacy-load', { cwd = '/w', updated_at = 11, title = '<agent-instructions>rules...' }))
    assert(store.append_history('legacy-load', build_history(wrapped, 'done'), 0))

    local meta = assert((store.load_session('legacy-load', '/w') or {}).meta)
    eq('Fix the picker', meta.title)
    eq('Fix the picker', store.read_session_meta('legacy-load').title)
  end)

  it('preserves embedded UTF-8 BOM bytes across pause and history round-trips', function()
    local bom_output = 'prefix\t\239\187\1912026-12-24T21:18:10Z ##[group]Run'
    local first_history = assert(messages.load_json(vim.json.encode({
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'check logs' } } },
      {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c1', args = '{"command":"gh"}' },
        },
      },
      {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'shell', tool_call_id = 'c1', content = bom_output },
        },
      },
      {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c2', args = '{"command":"grep"}' },
        },
      },
    })))
    local first_pause = {
      status = 'paused',
      history = first_history,
      pending_tool_calls = {
        { tool_call_id = 'c2', arguments = { command = 'grep' }, requirement = { kind = 'approval' } },
      },
      resume_state = {
        version = 1,
        pause_id = 'p1',
        conversation_id = 'a',
        limits = {},
        tool_retries_used = {},
        tools_failed_this_round = {},
        tools_succeeded_this_round = {},
        output_retries_used = 0,
      },
      usage = { requests = 1, tool_calls = 1, input_tokens = 10, output_tokens = 5 },
    }

    assert.is_true(store.create_session('a', { cwd = '/w' }))
    assert.is_true(store.save_pause('a', first_pause, 0))
    assert.is_truthy(store.take_pause('a', 'p1'))

    local second_history = assert(messages.load_json(vim.json.encode({
      {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'shell', tool_call_id = 'c2', content = 'ok' },
        },
      },
      {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c3', args = '{"command":"lock"}' },
        },
      },
    })))
    local full_history = {}
    for _, message in ipairs(first_history) do
      full_history[#full_history + 1] = message
    end
    for _, message in ipairs(second_history) do
      full_history[#full_history + 1] = message
    end
    local second_pause = {
      status = 'paused',
      history = full_history,
      pending_tool_calls = {
        { tool_call_id = 'c3', arguments = { command = 'lock' }, requirement = { kind = 'approval' } },
      },
      resume_state = {
        version = 1,
        pause_id = 'p2',
        conversation_id = 'a',
        limits = {},
        tool_retries_used = {},
        tools_failed_this_round = {},
        tools_succeeded_this_round = {},
        output_retries_used = 0,
      },
      usage = { requests = 2, tool_calls = 2, input_tokens = 20, output_tokens = 10 },
    }

    assert.is_true(store.save_pause('a', second_pause, #first_history))

    local loaded = assert((store.read_history('a') or {}).history)
    eq(6, #loaded)
    eq(bom_output, loaded[3].blocks[1].content)
  end)
end)
