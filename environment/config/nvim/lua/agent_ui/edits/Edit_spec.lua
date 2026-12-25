local Edit = require('agent_ui.edits.Edit')

local eq = assert.are.same

describe('agent_ui.edits.Edit resolve:', function()
  local file = { 'local a = 1', 'local b = 2', 'return a + b' }

  it('rebuilds the file before an edit that has landed, even from part of a line', function()
    local resolved = Edit.resolve({ old = 'b = 2', new = 'b = 3' }, { 'local a = 1', 'local b = 3', 'return a + b' })

    eq('applied', resolved.kind)
    eq(file, resolved.old_lines)
    eq({ 'local a = 1', 'local b = 3', 'return a + b' }, resolved.new_lines)
    assert.is_true(resolved.kind ~= Edit.KIND.snippet)
  end)

  it('builds the file after an edit that is still waiting to land', function()
    local resolved = Edit.resolve({ old = 'local b = 2\n', new = 'local c = 2\n' }, file)

    eq('pending', resolved.kind)
    eq(file, resolved.old_lines)
    eq({ 'local a = 1', 'local c = 2', 'return a + b' }, resolved.new_lines)
  end)

  it('treats a write of the whole file as a new file', function()
    local resolved = Edit.resolve({ old = '', new = 'one\ntwo\n' }, { 'one', 'two' })

    eq({ 'created', {}, { 'one', 'two' } }, { resolved.kind, resolved.old_lines, resolved.new_lines })
  end)

  it('prefers a match that covers whole lines over one inside a longer line', function()
    local resolved = Edit.resolve({ old = '  return 10', new = '  return 11' }, { '  return 110', '  return 11' })

    eq({ '  return 110', '  return 10' }, resolved.old_lines)
  end)

  it('shows a failed edit as just what was attempted, since it never landed anywhere in the file', function()
    local resolved = Edit.resolve({ old = 'a', new = 'b' }, { 'a', 'b' }, { failed = true })

    eq({ 'snippet', { 'a' }, { 'b' } }, { resolved.kind, resolved.old_lines, resolved.new_lines })
  end)

  it('falls back to the snippets when the file has neither side', function()
    local resolved = Edit.resolve({ old = 'x\ny\n', new = 'z\n' }, file)

    eq({ 'snippet', { 'x', 'y' }, { 'z' } }, { resolved.kind, resolved.old_lines, resolved.new_lines })
    assert.is_false(resolved.kind ~= Edit.KIND.snippet)
  end)

  it('prefers captured before/after snapshots over substring heuristics', function()
    local resolved = Edit.resolve({
      old = 'x',
      new = '',
      before = { 'keep', 'x', 'tail' },
      after = { 'keep', 'tail' },
      op = Edit.OP.write,
    }, { 'completely different' })

    eq(Edit.KIND.applied, resolved.kind)
    eq({ 'keep', 'x', 'tail' }, resolved.old_lines)
    eq({ 'keep', 'tail' }, resolved.new_lines)
  end)

  it('invalidates cached patches and text when diff_context changes', function()
    local settings = require('agent_ui.settings.transcript')
    local saved = settings:get('diff_context')
    local lines = {}
    for i = 1, 10 do
      lines[i] = 'line ' .. i
    end
    local after = require('core.utils.object').deep_copy(lines)
    after[5] = 'changed 5'

    local edit = Edit({ path = '/a.lua', old = 'line 5', new = 'changed 5', before = lines, after = after }, after)
    settings:assign({ diff_context = 1 })
    local narrow_patch = edit:patch()
    local narrow_text = edit:text()

    settings:assign({ diff_context = 3 })
    local wide_patch = edit:patch()
    local wide_text = edit:text()
    settings:assign({ diff_context = saved })

    assert.is_true(#wide_patch.lines > #narrow_patch.lines)
    assert.is_true(#wide_text > #narrow_text)
  end)
end)
