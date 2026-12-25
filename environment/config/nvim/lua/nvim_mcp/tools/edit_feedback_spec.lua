local Buffer = require('core.editor.Buffer')
local edit_feedback = require('nvim_mcp.tools.edit_feedback')

local eq = assert.are.same

describe('nvim_mcp.tools.edit_feedback:', function()
  it('lists exact match line numbers for ambiguous old_string matches', function()
    local text = 'alpha\nbeta\nalpha\ngamma\nalpha'
    local matches = { { 1, 5 }, { 12, 16 }, { 24, 28 } }

    eq(
      'old_string matches 3 times (lines 1, 3, 5); add surrounding context or set replace_all',
      edit_feedback.format_ambiguous(text, matches)
    )
  end)

  it('shows actual lines when old_string only differs in indentation', function()
    local lines = { 'local function run()', '    local x = 1', '    return x', 'end' }
    local message = edit_feedback.format_not_found(lines, '  local x = 1\n  return x', 'demo.lua')

    assert.is_truthy(message:find('old_string not found in demo.lua', 1, true))
    assert.is_truthy(message:find('whitespace/indentation differs at lines 2-3', 1, true))
    assert.is_truthy(message:find('2\t    local x = 1', 1, true))
  end)

  it('points to anchor line numbers when the first line exists but later lines changed', function()
    local lines = { 'local a = 1', 'local b = 2', 'return a + b' }
    local message = edit_feedback.format_not_found(lines, 'local b = 2\nreturn a - b', 'demo.lua')

    assert.is_truthy(message:find('first line appears at lines 2', 1, true))
  end)

  it('reports tree-sitter syntax errors on broken Lua buffers and returns nil when valid', function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_option_value('filetype', 'lua', { buf = buf })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local function ok()', '  return 1', 'end' })

    eq(nil, edit_feedback.format_syntax_errors(Buffer(buf)))

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local function broken(', '  return 1', 'end' })
    local note = edit_feedback.format_syntax_errors(Buffer(buf))

    assert.is_string(note)
    assert.is_truthy(note:find('syntax errors:', 1, true))
    assert.is_truthy(note:find('line 1:', 1, true))

    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
