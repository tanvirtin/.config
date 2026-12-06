local text_renderer = require('agent_ui.transcript.model.text_renderer')
local events = require('agent_ui.types.events')

local eq = assert.are.same

describe('agent_ui.transcript.model.text_renderer:', function()
  it('renders a compact transcript for agents, without tool output', function()
    local lines = text_renderer.render({
      events.prompt('list it'),
      { kind = events.KIND.tool_call, id = 't1', name = 'Bash', category = 'execute', input = { command = 'ls' } },
      { kind = events.KIND.tool_update, id = 't1', status = 'completed', output = 'a\nb' },
      { kind = events.KIND.message, text = 'two files' },
    }, 'Listing')

    eq({ '# Listing', '', '> list it', '', '-> Bash ls', '', 'two files' }, lines)
  end)

  it('shows the last lines of what a command printed, as plain text, when asked to', function()
    local output = 'one\ntwo\nthree\n\27[32mpassed\27[0m 10%\r\27[32mpassed\27[0m all\n\n'
    local lines = text_renderer.render({
      { kind = events.KIND.tool_call, id = 't1', name = 'Bash', category = 'execute', input = { command = 'make' } },
      { kind = events.KIND.tool_update, id = 't1', status = 'completed', output = output },
    }, 'Testing', { output_tail = 2 })

    eq(
      { '# Testing', '', '-> Bash make', '```terminal', '─ 2 earlier lines', 'three', 'passed all', '```', '' },
      lines
    )
  end)
end)
