local events = require('agent_ui.servers.acp.updates')

local eq = assert.are.same

describe('agent_ui.servers.acp.updates:', function()
  describe('from_update', function()
    it('preserves structured values without treating them as prose', function()
      for _, value in ipairs({ false, 0, 'ok', { items = { 1, 2 } } }) do
        eq(
          { kind = 'structured_output', data = value },
          events.from_update({ sessionUpdate = 'structured_output', data = value })
        )
      end
      eq(nil, events.from_update({ sessionUpdate = 'structured_output' }))
    end)

    it('turns text chunks into message, thought and user events', function()
      local content = { type = 'text', text = 'hi' }

      eq(
        { kind = 'message', text = 'hi' },
        events.from_update({ sessionUpdate = 'agent_message_chunk', content = content })
      )
      eq(
        { kind = 'thought', text = 'hi' },
        events.from_update({ sessionUpdate = 'agent_thought_chunk', content = content })
      )
      eq(
        { kind = 'user', text = 'hi' },
        events.from_update({ sessionUpdate = 'user_message_chunk', content = content })
      )
    end)

    it('carries the terminal of a tool call, and takes its output when there is no text', function()
      local update = {
        sessionUpdate = 'tool_call_update',
        toolCallId = 't1',
        status = 'completed',
        content = { { type = 'terminal', terminalId = 'term' } },
        rawOutput = { stdout = 'ignored' },
        _meta = {
          terminal_output_delta = { terminal_id = 'term', data = 'out\n' },
          terminal_exit = { terminal_id = 'term', exit_code = 0, signal = vim.NIL },
        },
      }
      local event = events.from_update(update)

      eq({ { id = 'term', chunk = 'out\n' }, { id = 'term', exit = { code = 0 } } }, event.terminals)
      eq('out\n', event.output)
      eq({ term = 't1' }, events.collect_terminal_links(update))
    end)

    it('routes a v2 terminal update to the tool call it belongs to', function()
      local event = events.from_update(
        { sessionUpdate = 'terminal_output_chunk', terminalId = 'term', data = vim.base64.encode('x') },
        { term = 't1' }
      )

      eq('tool_update', event.kind)
      eq('t1', event.id)
      eq({ { id = 'term', chunk = 'x' } }, event.terminals)
    end)

    it('builds a terminal event for a terminal a standard client runs, routed by its tool link', function()
      eq(
        { kind = 'tool_update', id = 'term-1', terminals = { { id = 'term-1', chunk = 'x' } }, diffs = {} },
        events.terminal_event({ id = 'term-1', chunk = 'x' }, {})
      )
      eq(
        { kind = 'tool_update', id = 't1', terminals = { { id = 'term-1', exit = { code = 0 } } }, diffs = {} },
        events.terminal_event({ id = 'term-1', exit = { code = 0 } }, { ['term-1'] = 't1' })
      )
      eq(nil, events.terminal_event(nil, {}))
    end)

    it('names tool calls from _meta and keeps their diffs', function()
      local event = events.from_update({
        sessionUpdate = 'tool_call',
        toolCallId = 't1',
        title = 'Edit a.lua',
        status = 'pending',
        _meta = { claudeCode = { toolName = 'Edit' } },
        content = {
          { type = 'diff', path = '/a.lua', oldText = 'a', newText = 'b' },
          { type = 'content', content = { type = 'text', text = 'x' } },
        },
      })

      eq('tool_call', event.kind)
      eq('t1', event.id)
      eq('Edit', event.name)
      eq({ { path = '/a.lua', old = 'a', new = 'b' } }, event.diffs)
    end)

    it('treats JSON nulls as missing: a new file has no old text', function()
      local event = events.from_update({
        sessionUpdate = 'tool_call',
        toolCallId = 't1',
        title = vim.NIL,
        status = vim.NIL,
        rawInput = vim.NIL,
        content = { { type = 'diff', path = '/new.lua', oldText = vim.NIL, newText = 'x = 1' } },
      })

      eq({ { path = '/new.lua', old = '', new = 'x = 1' } }, event.diffs)
      eq(nil, event.title)
      eq(nil, event.status)
      eq(nil, event.input)
    end)

    it('reads tool updates, plans, titles and usage', function()
      eq(
        'completed',
        events.from_update({ sessionUpdate = 'tool_call_update', toolCallId = 't1', status = 'completed' }).status
      )
      eq(
        { kind = 'plan', entries = { { content = 'a', status = 'completed' } } },
        events.from_update({
          sessionUpdate = 'plan',
          entries = { { content = 'a', status = 'completed', priority = 'high' } },
        })
      )
      eq(
        { kind = 'title', title = 'Fix it' },
        events.from_update({ sessionUpdate = 'session_info_update', title = 'Fix it' })
      )
      eq(
        { kind = 'usage', used = 5, size = 10 },
        events.from_update({ sessionUpdate = 'usage_update', used = 5, size = 10 })
      )
    end)

    it('keeps a tool\'s category, input, locations, and the output of a finished call', function()
      local running = events.from_update({
        sessionUpdate = 'tool_call_update',
        toolCallId = 't1',
        kind = 'execute',
        rawInput = { command = 'ls' },
        content = { { type = 'content', content = { type = 'text', text = 'List files' } } },
      })
      local done = events.from_update({
        sessionUpdate = 'tool_call_update',
        toolCallId = 't1',
        status = 'completed',
        locations = { { path = '/a.lua', line = 3 } },
        content = { { type = 'content', content = { type = 'text', text = '```console\na\nb\n```' } } },
      })

      eq('execute', running.category)
      eq({ command = 'ls' }, running.input)
      eq(nil, running.output)
      eq('a\nb', done.output)
      eq({ { path = '/a.lua', line = 3 } }, done.locations)
      eq(
        'raw',
        events.from_update({
          sessionUpdate = 'tool_call_update',
          toolCallId = 't1',
          status = 'failed',
          rawOutput = 'raw',
        }).output
      )
    end)

    it('takes an edit from its input when the agent sends no diff, as some agents do when replaying', function()
      local function edit(input, content)
        return events.from_update({
          sessionUpdate = 'tool_call',
          toolCallId = 't1',
          kind = 'edit',
          rawInput = input,
          content = content,
        }).diffs
      end

      eq(
        { { path = '/a.lua', old = 'x = 1', new = 'x = 2' } },
        edit({ filePath = '/a.lua', oldString = 'x = 1', newString = 'x = 2' })
      )
      eq(
        { { path = '/a.lua', old = 'x = 1', new = 'x = 2' } },
        edit({ file_path = '/a.lua', old_string = 'x = 1', new_string = 'x = 2' })
      )
      eq(
        { { path = '/b.lua', old = 'a', new = 'b' } },
        edit(
          { path = '/a.lua', oldString = 'x = 1', newString = 'x = 2' },
          { { type = 'diff', path = '/b.lua', oldText = 'a', newText = 'b' } }
        )
      )
      eq({}, edit({ path = '/a.lua', content = 'x' }))
    end)

    it('reads the cost from usage', function()
      eq(
        { kind = 'usage', used = 5, size = 10, cost = 0.25 },
        events.from_update({ sessionUpdate = 'usage_update', used = 5, size = 10, cost = { amount = 0.25 } })
      )
    end)

    it('reads a tool name from any agent\'s _meta, and none when there is none', function()
      eq('shell', events.tool_name({ _meta = { codex = { toolName = 'shell' } } }))
      eq('Edit', events.tool_name({ _meta = { claudeCode = { toolName = 'Edit' } } }))
      eq(nil, events.tool_name({ title = 'Run ls' }))
      eq(nil, events.tool_name(nil))
    end)

    it('unwraps call_mcp_tool updates into mcp__<server>__<tool> with its inner arguments', function()
      local event = events.from_update({
        sessionUpdate = 'tool_call',
        toolCallId = 't1',
        title = 'MCP Tool buffer_read',
        status = 'in_progress',
        rawInput = { ServerName = 'nvim_h2', ToolName = 'buffer_read', Arguments = { path = 'a.lua' } },
      })

      eq('mcp__nvim_h2__buffer_read', event.name)
      eq({ path = 'a.lua' }, event.input)

      local renamed = events.from_update({
        sessionUpdate = 'tool_call',
        toolCallId = 't2',
        title = 'Read a.lua',
        status = 'in_progress',
        rawInput = { ServerName = 'nvim_h2', ToolName = 'buffer_read', Arguments = { path = 'a.lua' } },
      })

      eq('mcp__nvim_h2__buffer_read', renamed.name)
      eq({ path = 'a.lua' }, renamed.input)
    end)

    it('reads config options, the current mode and the agent\'s slash commands', function()
      eq(
        { kind = 'config', options = { { id = 'mode', current = 'plan', choices = {} } } },
        events.from_update({
          sessionUpdate = 'config_option_update',
          configOptions = { { id = 'mode', currentValue = 'plan' } },
        })
      )
      eq(
        { kind = 'mode', id = 'plan' },
        events.from_update({ sessionUpdate = 'current_mode_update', currentModeId = 'plan' })
      )
      eq(
        { kind = 'commands', commands = { { name = 'review', description = 'review changes', hint = 'branch' } } },
        events.from_update({
          sessionUpdate = 'available_commands_update',
          availableCommands = { { name = 'review', description = 'review changes', input = { hint = 'branch' } } },
        })
      )
    end)

    it('reads which tool call an update belongs to, from any agent\'s _meta', function()
      eq('task1', events.parent_of({ _meta = { claudeCode = { parentToolUseId = 'task1' } } }))
      eq('task2', events.parent_of({ _meta = { other = { parentToolUseId = 'task2' } } }))
      eq(nil, events.parent_of({}))

      local chunk = events.from_update({
        sessionUpdate = 'agent_message_chunk',
        content = { type = 'text', text = 'found it' },
        _meta = { claudeCode = { parentToolUseId = 'task1' } },
      })

      eq({ kind = 'message', text = 'found it', parent = 'task1' }, chunk)
    end)

    it('reads sub-agent state and the delegation that started one', function()
      eq(
        { kind = 'subagent', child = 'c1', title = 'Explore', state = 'idle', stop = 'end_turn' },
        events.from_update({
          sessionUpdate = 'subagent_update',
          sessionId = 'c1',
          title = 'Explore',
          state = { state = 'idle', stopReason = 'end_turn' },
        })
      )
      eq(
        { kind = 'delegation', message = 'task1' },
        events.from_update({ sessionUpdate = 'session_message', messageId = 'task1' })
      )
    end)

    it('skips updates no view needs', function()
      eq(nil, events.from_update({ sessionUpdate = 'session_info_update', _meta = {} }))
      eq(nil, events.from_update({ sessionUpdate = 'agent_message_chunk', content = { type = 'hologram' } }))
      eq(nil, events.from_update(nil))
    end)
  end)

  describe('append', function()
    it('joins consecutive text of the same kind', function()
      local history = {}

      events.append(history, { kind = 'message', text = 'a' })
      events.append(history, { kind = 'message', text = 'b' })
      events.append(history, { kind = 'thought', text = 'c' })
      events.append(history, { kind = 'message', text = 'd' })

      eq({
        { kind = 'message', text = 'ab' },
        { kind = 'thought', text = 'c' },
        { kind = 'message', text = 'd' },
      }, history)
    end)

    it('never joins text from different tool calls', function()
      local history = {}

      events.append(history, { kind = 'message', text = 'a' })
      events.append(history, { kind = 'message', text = 'b', parent = 'task1' })
      events.append(history, { kind = 'message', text = 'c', parent = 'task1' })

      eq({ { kind = 'message', text = 'a' }, { kind = 'message', text = 'bc', parent = 'task1' } }, history)
    end)

    it('keeps prompts apart and stores copies', function()
      local history = {}
      local prompt = events.prompt('one')

      events.append(history, prompt)
      events.append(history, events.prompt('two'))
      prompt.text = 'changed'

      eq({ events.prompt('one'), events.prompt('two') }, history)
    end)
  end)

  describe('content blocks', function()
    it('turns links, embedded resources, images and audio into text the transcript can show', function()
      eq('[a.lua](file:///a.lua)', events.block_text({ type = 'resource_link', uri = 'file:///a.lua', name = 'a.lua' }))
      eq(
        '\n```lua\nlocal x = 1\n```\n',
        events.block_text({ type = 'resource', resource = { uri = 'file:///a.lua', text = 'local x = 1\n' } })
      )
      eq(
        '⟨binary resource: file:///a.bin⟩',
        events.block_text({ type = 'resource', resource = { uri = 'file:///a.bin', blob = 'AA' } })
      )
      eq('⟨image: image/png⟩', events.block_text({ type = 'image', mimeType = 'image/png', data = '' }))
      eq('⟨audio: audio/wav⟩', events.block_text({ type = 'audio', mimeType = 'audio/wav', data = '' }))
    end)

    it('shows a reply link, and the output of a tool call that arrives already finished', function()
      local message = events.from_update({
        sessionUpdate = 'agent_message_chunk',
        content = { type = 'resource_link', uri = 'https://x.dev', name = 'docs' },
      })
      local call = events.from_update({
        sessionUpdate = 'tool_call',
        toolCallId = 't',
        status = 'completed',
        rawOutput = { files = 2 },
      })

      eq('[docs](https://x.dev)', message.text)
      eq('{"files":2}', call.output)
    end)
  end)

  describe('message ids', function()
    it('keeps the id of the message a reply belongs to, the latest one when chunks join', function()
      local history = {}

      events.append(
        history,
        events.from_update({
          sessionUpdate = 'agent_message_chunk',
          messageId = 'm1',
          content = { type = 'text', text = 'a' },
        })
      )
      events.append(
        history,
        events.from_update({
          sessionUpdate = 'agent_message_chunk',
          messageId = 'm1',
          content = { type = 'text', text = 'b' },
        })
      )

      eq({ { kind = 'message', text = 'ab', message_id = 'm1' } }, history)
    end)
  end)
end)
