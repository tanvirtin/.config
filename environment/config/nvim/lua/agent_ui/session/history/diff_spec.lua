local Diff = require('agent_ui.session.history.diff')
local EditLog = require('agent_ui.edits.EditLog')

local eq = assert.are.same

local dir = '/w'

local function edit(id, path, old, new)
  return {
    kind = 'tool_call',
    id = id,
    name = 'Edit',
    category = 'edit',
    status = 'completed',
    diffs = { { path = path, old = old, new = new } },
  }
end

local function log(files)
  return EditLog(function(path)
    return files[path]
  end)
end

describe('agent_ui.session.Diff:', function()
  it('renders the net change of several edits to one file', function()
    local files = { ['/w/a.lua'] = { 'a3' } }
    local history = {
      edit('1', '/w/a.lua', 'a1', 'a2'),
      edit('2', '/w/a.lua', 'a2', 'a3'),
    }
    local text = Diff.render(Diff.files(history, log(files), dir).files, { dir = dir })

    eq(Diff.NOTE, text:match('^[^\n]+'))
    assert.is_truthy(text:find('--- a/a.lua', 1, true))
    assert.is_truthy(text:find('+++ b/a.lua', 1, true))
    assert.is_truthy(text:find('@@ -1 +1 @@', 1, true))
    assert.is_truthy(text:find('-a1', 1, true))
    assert.is_truthy(text:find('+a3', 1, true))
    assert.is_falsy(text:find('a2', 1, true))
  end)

  it('lists two files in the order they were first edited', function()
    local files = { ['/w/a.lua'] = { 'a2' }, ['/w/b.lua'] = { 'b2' } }
    local history = {
      edit('1', '/w/a.lua', 'a1', 'a2'),
      edit('2', '/w/b.lua', 'b1', 'b2'),
      edit('3', '/w/a.lua', 'a2', 'a3'),
    }

    files['/w/a.lua'] = { 'a3' }

    local text = Diff.render(Diff.files(history, log(files), dir).files, { dir = dir })
    local a, b = text:find('--- a/a.lua', 1, true), text:find('--- a/b.lua', 1, true)

    assert.is_true(a < b)
    assert.is_truthy(text:find('-a1', 1, true))
    assert.is_truthy(text:find('+a3', 1, true))
    assert.is_truthy(text:find('-b1', 1, true))
    assert.is_truthy(text:find('+b2', 1, true))
  end)

  it('leaves a file back where it started out, and counts it', function()
    local files = { ['/w/a.lua'] = { 'a1' } }
    local history = {
      edit('1', '/w/a.lua', 'a1', 'a2'),
      edit('2', '/w/a.lua', 'a2', 'a1'),
    }
    local resolved_changes = Diff.files(history, log(files), dir)
    local changes, reverted = resolved_changes.files, resolved_changes.reverted

    eq({}, changes)
    eq(1, #reverted)

    local text = Diff.render(changes, { dir = dir, reverted = reverted })

    assert.is_truthy(text:find('1 file with no net change omitted', 1, true))
    assert.is_falsy(text:find('--- a/', 1, true))
  end)

  it('names a file whose edit cannot be found in it, instead of leaving it out', function()
    local files = { ['/w/a.lua'] = { 'changed since' }, ['/w/b.lua'] = { 'b2' } }
    local history = {
      edit('1', '/w/a.lua', 'a1', 'a2'),
      edit('2', '/w/b.lua', 'b1', 'b2'),
    }
    local resolved_changes = Diff.files(history, log(files), dir)
    local changes, reverted, unresolved = resolved_changes.files, resolved_changes.reverted, resolved_changes.unresolved

    eq(1, #changes)
    eq(1, #unresolved)

    local text = Diff.render(changes, { dir = dir, reverted = reverted, unresolved = unresolved })

    assert.is_truthy(text:find('--- a/b.lua', 1, true))
    assert.is_falsy(text:find('--- a/a.lua', 1, true))
    assert.is_truthy(text:find('no net diff available (edit not found in the file): /w/a.lua', 1, true))
  end)

  it('filters one file by an absolute path or a path relative to the session', function()
    local files = { ['/w/a.lua'] = { 'a2' }, ['/w/b.lua'] = { 'b2' } }
    local history = {
      edit('1', '/w/a.lua', 'a1', 'a2'),
      edit('2', '/w/b.lua', 'b1', 'b2'),
    }
    local changes = Diff.files(history, log(files), dir).files

    for _, wanted in ipairs({ 'b.lua', '/w/b.lua' }) do
      local text = Diff.render(changes, { dir = dir, path = wanted })

      assert.is_truthy(text:find('--- a/b.lua', 1, true))
      assert.is_falsy(text:find('--- a/a.lua', 1, true))
    end

    eq('no reported edits', Diff.render(changes, { dir = dir, path = 'c.lua' }))
  end)

  it('caps one file at 200 lines and says how many it left out', function()
    local lines = {}

    for i = 1, 250 do
      lines[i] = 'line ' .. i
    end

    local files = { ['/w/big.lua'] = lines }
    local text =
      Diff.render(Diff.files({ edit('1', '/w/big.lua', '', table.concat(lines, '\n')) }, log(files), dir).files, {
        dir = dir,
      })

    assert.is_truthy(text:find('+line 199', 1, true))
    assert.is_falsy(text:find('+line 200', 1, true))
    assert.is_truthy(text:find('... 51 more lines', 1, true))
  end)

  it('caps the whole result at 20000 characters and names the files it left out', function()
    local files, history = {}, {}

    for i = 1, 60 do
      local path, lines = '/w/f' .. i .. '.lua', {}

      for line = 1, 120 do
        lines[line] = string.rep('x', 90) .. line
      end

      files[path] = lines
      history[#history + 1] = edit(tostring(i), path, '', table.concat(lines, '\n'))
    end

    local text = Diff.render(Diff.files(history, log(files), dir).files, { dir = dir })

    assert.is_true(#text <= Diff.BUDGET)
    assert.is_truthy(text:find('more file', 1, true))
    assert.is_falsy(text:find('f60.lua', 1, true))
  end)

  it('says when nothing was reported', function()
    eq('no reported edits', Diff.render({}, { dir = dir }))
  end)
end)
