local compaction = require('agent.acp.compaction')

local eq = assert.are.same

describe('agent.acp.compaction:', function()
  it('ignores un-replayed thinking blocks when sizing prompt tokens', function()
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'hello' } } },
      {
        kind = 'response',
        blocks = {
          { block_kind = 'thinking', content = string.rep('thought ', 5000) },
          { block_kind = 'text', content = 'hi' },
        },
      },
    }

    local kept = compaction.build_history(history, 'system', 1024, { replay_reasoning = false })
    eq(history, kept)
  end)

  it('prunes stale large tool outputs before dropping conversation turns without mutating history', function()
    local big = string.rep('x', 2000)
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'fix the bug' } } },
    }

    for i = 1, 9 do
      history[#history + 1] = {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c' .. i, raw_arguments = '{}' },
        },
      }
      history[#history + 1] = {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'shell', tool_call_id = 'c' .. i, content = big },
        },
      }
    end

    local view = compaction.build_history(history, 'sys', 5000)

    eq(#history, #view)
    assert.is_truthy(view[3].blocks[1].content:find('Earlier shell output omitted', 1, true))
    eq(big, view[#view].blocks[1].content)
    eq(big, history[3].blocks[1].content)
  end)

  it('applies a tighter compaction ceiling for local models than raw context window', function()
    local big = string.rep('a', 4000)
    local history = {
      { kind = 'request', blocks = { { block_kind = 'prompt', content = 'investigate' } } },
    }
    for i = 1, 55 do
      history[#history + 1] = {
        kind = 'response',
        blocks = {
          { block_kind = 'tool-call', tool_name = 'shell', tool_call_id = 'c' .. i, raw_arguments = '{}' },
        },
      }
      history[#history + 1] = {
        kind = 'request',
        blocks = {
          { block_kind = 'tool-return', tool_name = 'shell', tool_call_id = 'c' .. i, content = big },
        },
      }
    end

    local cloud = compaction.build_history(history, 'sys', 131072, { is_local = false })
    local local_view = compaction.build_history(history, 'sys', 131072, { is_local = true })

    eq(history, cloud)
    assert.is_not.equal(history, local_view)
    assert.is_truthy(local_view[3].blocks[1].content:find('Earlier shell output omitted', 1, true))
  end)
end)
