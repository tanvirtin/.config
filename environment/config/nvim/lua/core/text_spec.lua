local text = require('core.text')

local eq = assert.are.same

describe('core.text:', function()
  it('clips to a byte budget without splitting or dropping complete characters', function()
    eq('a🙂...', text.clip_bytes('a🙂more', 8))
    eq('a...', text.clip_bytes('a🙂more', 7))
    eq('é...', text.clip_bytes('éabcd', 5))
    eq('éabc', text.clip_bytes('éabc', 5))
    eq('ab...', text.clip_bytes('abcdef', 5))
    eq('..', text.clip_bytes('abc', 2))
    eq('', text.clip_bytes('abc', 0))
  end)

  it('splits a string into its characters, whole even when they are many bytes', function()
    eq({ 'a', '▓', 'b' }, text.chars('a▓b'))
    eq({}, text.chars(''))
  end)

  it('sums the width of highlighted chunks', function()
    eq(4, text.width_of({ { 'ab' }, { 'cd' } }))
    eq(1, text.width_of({ { '▓' } }))
    eq(0, text.width_of({}))
  end)

  it('keeps the last display rows of a wrapped value, oldest first', function()
    eq({ 'abcd', 'efgh' }, text.wrap_tail('abcdefgh', 4, 2))
    eq({ 'bcde', 'fghi' }, text.wrap_tail('abcdefghi', 4, 2))
    eq({ 'a▓', 'bc' }, text.wrap_tail('a▓bc', 2, 2))
    eq({}, text.wrap_tail('', 4, 2))
    eq(
      { 'lazy dog and keeps', 'running through the', 'meadow until sunset' },
      text.wrap_tail('the lazy dog and keeps running through the meadow until sunset', 20, 3)
    )
    eq({ 'tail' }, text.wrap_tail('tail   ', 10, 3))
  end)

  it('formats ages coarsely', function()
    eq('just now', text.ago(4999))
    eq('5s ago', text.ago(5000))
    eq('2m ago', text.ago(120000))
    eq('2h ago', text.ago(7200000))
    eq('2d ago', text.ago(172800000))
  end)

  describe('fuzzy', function()
    it('keeps only the items whose key matches the query', function()
      local items = { { name = 'buffer_edit' }, { name = 'git_diff' }, { name = 'buffer_read' } }

      local found = text.fuzzy(items, 'gitdif', function(item)
        return item.name
      end)

      eq(
        { 'git_diff' },
        vim.tbl_map(function(item)
          return item.name
        end, found)
      )
    end)
  end)
end)
