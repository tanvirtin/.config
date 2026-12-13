local messages = require('agent.messages')
local replay = require('agent.acp.replay')

local eq = assert.are.same

local function load_history(doc)
  return assert(messages.load_json(vim.json.encode(doc)))
end

describe('agent.acp.replay:', function()
  it('turns a conversation into the updates a client replays', function()
    local updates = replay.build_updates(load_history({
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
    local updates = replay.build_updates(load_history({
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

  it('has nothing to replay for an empty history', function()
    eq({}, replay.build_updates(nil))
    eq({}, replay.build_updates({}))
  end)
end)
