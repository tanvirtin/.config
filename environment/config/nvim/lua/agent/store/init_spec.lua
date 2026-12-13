local fs = require('core.system.fs')
local store = require('agent.store')
local messages = require('agent.messages')

local eq = assert.are.same

local function build_conversation(prompt, answer)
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
    assert.is_true(store.create('a', { cwd = '/w', updated_at = 5 }))
    eq({ cwd = '/w', updated_at = 5 }, store.read_meta('a'))
    assert.is_true(store.has_conversation('a'))
    assert.is_nil((store.create('a', {})))
  end)

  it('touches meta without losing the other fields', function()
    store.create('a', { cwd = '/w', updated_at = 5 })
    assert.is_true(store.touch('a', { updated_at = 9, title = 'hello' }))
    eq({ cwd = '/w', updated_at = 9, title = 'hello' }, store.read_meta('a'))
    assert.is_nil((store.touch('missing', {})))
  end)

  it('appends only the new messages and reads them all back in order', function()
    local first = build_conversation('hello', 'hi')
    local second = build_conversation('more', 'sure')

    store.create('a', { cwd = '/w' })
    assert.is_true(store.append('a', first, 0))

    local full = { first[1], first[2], second[1], second[2] }

    assert.is_true(store.append('a', full, 2))

    local history = store.read_history('a')

    eq(4, #history)
    eq('hello', history[1].blocks[1].content)
    eq('sure', history[4].blocks[1].content)
    assert.is_true(store.append('a', full, 4))
    eq(4, #store.read_history('a'))
  end)

  it('skips a corrupt line and keeps the rest', function()
    store.create('a', { cwd = '/w' })
    store.append('a', build_conversation('hello', 'hi'), 0)

    local file = io.open(fs.joinpath(root, 'a', 'history.jsonl'), 'ab')

    file:write('not json\n')
    file:close()
    store.append('a', build_conversation('again', 'ok'), 0)
    eq(4, #store.read_history('a'))
  end)

  it('refuses a history that is missing or unreadable', function()
    store.create('a', { cwd = '/w' })
    assert.is_nil((store.read_history('a')))
    assert.is_nil((store.read_history('nope')))
  end)

  it('loads a session only from its own directory', function()
    store.create('a', { cwd = '/w', title = 't' })
    store.append('a', build_conversation('hello', 'hi'), 0)

    local meta, history = store.load('a', '/w')

    eq('t', meta.title)
    eq(2, #history)
    eq('the session belongs to another directory', select(2, store.load('a', '/other')))
    eq('no stored session x', select(2, store.load('x', '/w')))
  end)

  it('lists newest first for one directory and pages with a cursor', function()
    store.create('old', { cwd = '/w', updated_at = 1 })
    store.create('new', { cwd = '/w', updated_at = 3 })
    store.create('mid', { cwd = '/w', updated_at = 2 })
    store.create('far', { cwd = '/elsewhere', updated_at = 9 })

    local entries = store.find_conversations('/w')

    eq(
      { 'new', 'mid', 'old' },
      vim.tbl_map(function(entry)
        return entry.id
      end, entries)
    )

    local page, cursor = store.find_conversations('/w', 0, 2)

    eq(2, #page)
    eq(2, cursor)

    local rest, last = store.find_conversations('/w', cursor, 2)

    eq(
      { 'old' },
      vim.tbl_map(function(entry)
        return entry.id
      end, rest)
    )
    eq(nil, last)
  end)

  it('deletes a session and says so when it is missing', function()
    store.create('a', { cwd = '/w' })
    assert.is_true(store.delete('a'))
    assert.is_false(store.has_conversation('a'))
    eq('no stored session a', select(2, store.delete('a')))
  end)

  it('titles a session from its first prompt, shortened', function()
    eq('hello there', store.make_title('  hello\n there '))
    assert.is_nil(store.make_title('   '))
    assert.is_true(#store.make_title(string.rep('word ', 40)) <= store.TITLE_LONG + 3)
    eq('hello', store.find_title(build_conversation('hello', 'hi')))
  end)
end)
