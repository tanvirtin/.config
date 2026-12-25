local OutputBuffer = require('nvim_mcp.OutputBuffer')

local eq = assert.are.same

describe('nvim_mcp.OutputBuffer:', function()
  it('marks empty output explicitly', function()
    eq('(no output)', OutputBuffer():finish())
  end)

  it('returns small output verbatim and sanitizes invalid UTF-8', function()
    local buf = OutputBuffer()
    buf:append('hello '):append('world\0')
    eq('hello world\239\191\189', buf:finish())
  end)

  it('keeps head and tail bounded when output exceeds the limit', function()
    local buf = OutputBuffer({ limit = 100, head_limit = 30, tail_limit = 50 })
    buf:append('HEAD_MARKER_' .. string.rep('a', 40))
    buf:append(string.rep('m', 200))
    buf:append(string.rep('z', 40) .. '_TAIL_ERROR')

    local out = buf:finish()
    assert.is_truthy(out:find('HEAD_MARKER_', 1, true))
    assert.is_truthy(out:find('bytes omitted', 1, true))
    assert.is_truthy(out:find('_TAIL_ERROR', 1, true))
  end)
end)
