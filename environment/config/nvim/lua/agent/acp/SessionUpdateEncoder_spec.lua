local messages = require('agent.messages')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local eq = assert.are.same

local function load_history(doc)
  return assert(messages.load_json(vim.json.encode(doc)))
end

describe('agent.acp.SessionUpdateEncoder:', function()
  it('includes locations only for visible tool inputs', function()
    local encoder = SessionUpdateEncoder({ edit = { kind = 'edit' } })
    local call = { block_kind = 'tool-call', tool_name = 'edit', raw_arguments = { path = 'file.lua' } }
    local update = encoder:encode_block(call)
    eq('edit', update.kind)
    eq('file.lua', update.locations[1].path)
    call.ui_visibility = 'redacted'
    eq(nil, encoder:encode_block(call).locations)
  end)

  it('turns a conversation into the updates a client replays', function()
    local updates = SessionUpdateEncoder():encode_history(load_history({
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'list files' } } },
      {
        kind = 'response',
        blocks = {
          { block_kind = 'thinking', content = 'let me look' },
          { block_kind = 'tool-call', tool_name = 'lua', args = '{"code":"return 1"}', tool_call_id = 'call_a' },
        },
      },
      {
        kind = 'request',
        blocks = { { block_kind = 'tool-return', tool_name = 'lua', content = 'ok', tool_call_id = 'call_a' } },
      },
      { kind = 'response', blocks = { { block_kind = 'text', content = 'done' } } },
    }))

    eq('user_message_chunk', updates[1].sessionUpdate)
    eq('list files', updates[1].content.text)
    eq('agent_thought_chunk', updates[2].sessionUpdate)
    eq('tool_call', updates[3].sessionUpdate)
    eq({ code = 'return 1' }, updates[3].rawInput)
    eq('tool_call_update', updates[4].sessionUpdate)
    eq('completed', updates[4].status)
    eq('ok', updates[4].content[1].content.text)
    eq('agent_message_chunk', updates[5].sessionUpdate)
    eq(5, #updates)
  end)

  it('marks a failed tool return and skips blocks it cannot show', function()
    local updates = SessionUpdateEncoder():encode_history(load_history({
      {
        kind = 'request',
        blocks = {
          {
            block_kind = 'tool-return',
            tool_name = 'lua',
            content = { a = 1 },
            tool_call_id = 'x',
            outcome = 'failed',
          },
          { block_kind = 'system-prompt', content = 'be brief' },
        },
      },
    }))

    eq(1, #updates)
    eq('failed', updates[1].status)
    eq('{"a":1}', updates[1].content[1].content.text)
  end)

  it('omits private calls and returns and withholds redacted payloads', function()
    local updates = SessionUpdateEncoder():encode_history(load_history({
      {
        kind = 'response',
        blocks = {
          {
            block_kind = 'tool-call',
            tool_name = 'probe',
            tool_call_id = 'a',
            args = '{"x":1}',
            ui_visibility = 'private',
          },
          {
            block_kind = 'tool-call',
            tool_name = 'probe',
            tool_call_id = 'b',
            args = '{"x":2}',
            ui_visibility = 'redacted',
          },
        },
      },
      {
        kind = 'request',
        blocks = {
          {
            block_kind = 'tool-return',
            tool_name = 'probe',
            tool_call_id = 'a',
            content = 'one',
          },
          {
            block_kind = 'tool-return',
            tool_name = 'probe',
            tool_call_id = 'b',
            content = 'two',
          },
        },
      },
    }))
    eq({
      { sessionUpdate = 'tool_call', toolCallId = 'b', title = 'probe', kind = 'execute', status = 'in_progress' },
      { sessionUpdate = 'tool_call_update', toolCallId = 'b', status = 'completed' },
    }, updates)
  end)

  it('assigns distinct messageIds to back-to-back prompts and replays usage when context_window is known', function()
    local updates = SessionUpdateEncoder(nil, 100000):encode_history(load_history({
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'first' } } },
      { kind = 'response', state = 'interrupted', blocks = {} },
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'second' } } },
      {
        kind = 'response',
        usage = { input_tokens = 120, output_tokens = 30 },
        blocks = { { block_kind = 'text', content = 'answer' } },
      },
    }))

    eq('user_message_chunk', updates[1].sessionUpdate)
    eq('first', updates[1].content.text)
    eq('user_message_chunk', updates[2].sessionUpdate)
    eq('second', updates[2].content.text)
    assert.is_string(updates[1].messageId)
    assert.is_string(updates[2].messageId)
    assert.is_not.equal(updates[1].messageId, updates[2].messageId)
    eq('agent_message_chunk', updates[3].sessionUpdate)
    eq({ sessionUpdate = 'usage_update', used = 150, size = 100000 }, updates[4])
  end)

  it('has nothing to replay for an empty history', function()
    eq({}, SessionUpdateEncoder():encode_history(nil))
    eq({}, SessionUpdateEncoder():encode_history({}))
  end)
end)
