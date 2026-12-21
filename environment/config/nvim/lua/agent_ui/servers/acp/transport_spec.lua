local process = require('core.system.process')
local transport = require('agent_ui.servers.acp.transport')

local eq = assert.are.same

describe('agent_ui.servers.acp.transport:', function()
  local system, stdout, stderr

  before_each(function()
    system = process.system
    process.system = function(_, opts)
      stdout = opts.stdout
      stderr = opts.stderr
      return { write = function() end, kill = function() end, wait = function() end }
    end
  end)

  after_each(function()
    process.system = system
  end)

  local function received(chunks)
    local messages = {}
    local proc = transport.process({ 'agent' })

    proc:on_message(function(message)
      messages[#messages + 1] = message.id
    end)

    for _, chunk in ipairs(chunks) do
      stdout(nil, chunk)
    end

    vim.wait(100, function()
      return false
    end)

    return messages
  end

  it('decodes several messages from one chunk, in order, skipping blank lines and junk', function()
    eq({ 1, 2, 3 }, received({ '{"id":1}\n\n{"id":2}\nnot json\n{"id":3}\n' }))
  end)

  it('coalesces a stream burst without moving text across tool updates or the prompt reply', function()
    local messages = {}
    local proc = transport.process({ 'agent' })
    proc:on_message(function(message)
      messages[#messages + 1] = message
    end)

    local function frame(method, params, id)
      return vim.json.encode({ jsonrpc = '2.0', method = method, params = params, id = id }) .. '\n'
    end

    local function chunk(session, id, text, kind, meta)
      return frame('session/update', {
        sessionId = session,
        update = {
          sessionUpdate = kind or 'agent_message_chunk',
          messageId = id,
          content = { type = 'text', text = text },
          _meta = meta,
        },
      })
    end

    local parts = {}
    for i = 1, 1000 do
      local piece = tostring(i) .. ' '
      parts[i] = piece
      stdout(nil, chunk('s1', 'm1', piece))
    end
    assert.is_true(vim.wait(500, function()
      return #messages > 0
    end, 5))
    eq(1, #messages)
    eq(table.concat(parts), messages[1].params.update.content.text)

    stdout(nil, chunk('s1', 'm1', 'a') .. chunk('s1', 'm1', 'b'))
    stdout(nil, frame('session/update', { sessionId = 's1', update = { sessionUpdate = 'tool_call' } }))
    stdout(nil, chunk('s1', 'm1', 'c') .. chunk('s1', 'm2', 'd'))
    stdout(nil, chunk('s2', 'm2', 'e') .. chunk('s2', 'm2', 'thought', 'agent_thought_chunk'))
    stdout(nil, chunk('s2', 'm2', 'other thought', 'agent_thought_chunk', { source = 'subagent' }))
    stdout(nil, '{"jsonrpc":"2.0","id":7,"result":{"stopReason":"end_turn"}}\n')

    assert.is_true(vim.wait(500, function()
      return messages[#messages].id == 7
    end, 5))
    local order = {}
    for i = 2, #messages do
      local message = messages[i]
      local update = message.params and message.params.update
      order[#order + 1] = update and (update.content and update.content.text or update.sessionUpdate) or message.id
    end
    eq({ 'ab', 'tool_call', 'c', 'd', 'e', 'thought', 'other thought', 7 }, order)
    eq({ source = 'subagent' }, messages[#messages - 1].params.update._meta)
  end)

  it('joins a message split across chunks and keeps a partial line for the next', function()
    eq({ 1, 2 }, received({ '{"i', 'd":1}\n{"id"', ':2}', '\n{"id":3' }))
  end)

  it('drops an unterminated frame that grows past the cap, and keeps reading after', function()
    local cap = transport.MAX_FRAME_BYTES
    transport.MAX_FRAME_BYTES = 64

    local messages = {}
    local proc = transport.process({ 'agent' })

    proc:on_message(function(message)
      messages[#messages + 1] = message.id
    end)

    stdout(nil, string.rep('x', 100))
    stdout(nil, '{"id":1}\n{"id":2}\n')

    vim.wait(100, function()
      return false
    end)

    transport.MAX_FRAME_BYTES = cap

    eq({ 2 }, messages)
  end)

  it('drops a complete oversized frame and keeps the following frame in the same chunk', function()
    local cap = transport.MAX_FRAME_BYTES
    transport.MAX_FRAME_BYTES = 64
    local oversized = '{"id":1,"data":"' .. string.rep('x', 100) .. '"}'
    local messages = received({ oversized .. '\n{"id":2}\n' })
    transport.MAX_FRAME_BYTES = cap

    eq({ 2 }, messages)
  end)

  it('keeps only the tail of a chatty agent\'s stderr', function()
    local proc = transport.process({ 'agent' })

    for _ = 1, 26 do
      stderr(nil, string.rep('x', 1024))
    end

    eq(string.rep('x', transport.STDERR_KEEP_BYTES), table.concat(proc.stderr))
  end)

  local function closed_with(wait_result, broken_pipe)
    local calls = {}

    process.system = function()
      return {
        write = function(_, data)
          if broken_pipe then error('broken pipe') end
          calls[#calls + 1] = data == nil and 'eof' or 'write'
        end,
        kill = function(_, signal)
          calls[#calls + 1] = 'kill' .. signal
        end,
        wait = function(_, timeout)
          calls[#calls + 1] = 'wait' .. timeout
          return wait_result
        end,
      }
    end

    local proc = transport.process({ 'agent' })
    proc:close()
    proc:close()

    return calls
  end

  it('terminates the child on close and waits for it to exit so it is reaped', function()
    eq({ 'eof', 'kill15', 'wait' .. transport.CLOSE_TIMEOUT_MS }, closed_with({ code = 0 }))
  end)

  it('forces the child down when it will not exit', function()
    local wait = 'wait' .. transport.CLOSE_TIMEOUT_MS
    eq({ 'eof', 'kill15', wait, 'kill9', wait }, closed_with(nil))
  end)

  it('still terminates and reaps the agent when stdin is already closed', function()
    eq({ 'kill15', 'wait' .. transport.CLOSE_TIMEOUT_MS }, closed_with({ code = 0 }, true))
  end)
end)
