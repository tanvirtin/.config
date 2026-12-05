local wire = require('acp.terminal.wire')

local eq = assert.are.same

describe('acp.terminal.wire:', function()
  describe('from_update', function()
    it('decodes a terminal_update patch, with null as a clear', function()
      eq(
        { id = 't1', command = 'make', cwd = false, cols = 80, output = 'hi', exit = { code = 1 } },
        wire.from_update({
          sessionUpdate = 'terminal_update',
          terminalId = 't1',
          command = 'make',
          cwd = vim.NIL,
          size = { cols = 80, rows = 24 },
          output = { data = vim.base64.encode('hi') },
          exitStatus = { exitCode = 1, signal = vim.NIL },
        })
      )
    end)

    it('decodes a chunk on its own', function()
      eq(
        { id = 't1', chunk = 'ab' },
        wire.from_update({ sessionUpdate = 'terminal_output_chunk', terminalId = 't1', data = 'YWI=' })
      )
    end)

    it('ignores other updates and updates without a terminal', function()
      eq(nil, wire.from_update({ sessionUpdate = 'plan' }))
      eq(nil, wire.from_update({ sessionUpdate = 'terminal_update' }))
    end)
  end)

  describe('from_meta', function()
    it('reads info, snapshot, delta and exit, in that order', function()
      eq(
        {
          { id = 't1', cwd = '/a' },
          { id = 't1', output = 'all' },
          { id = 't1', chunk = 'more' },
          { id = 't1', exit = { code = 0 } },
        },
        wire.from_meta({
          terminal_info = { terminal_id = 't1', cwd = '/a' },
          terminal_output = { terminal_id = 't1', data = 'all' },
          terminal_output_delta = { terminal_id = 't1', data = 'more' },
          terminal_exit = { terminal_id = 't1', exit_code = 0, signal = vim.NIL },
        })
      )
    end)

    it('reads nothing from other meta', function()
      eq({}, wire.from_meta({ claudeCode = { toolName = 'Bash' } }))
      eq({}, wire.from_meta(nil))
    end)
  end)

  it('finds the terminals a tool call refers to', function()
    eq({ 't1' }, wire.references({ { type = 'content' }, { type = 'terminal', terminalId = 't1' } }))
  end)
end)
