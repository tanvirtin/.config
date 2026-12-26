local StreamRelay = require('agent.acp.StreamRelay')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local eq = assert.are.same

describe('agent.acp.StreamRelay:', function()
  it('flushes buffered chunks when switching between thought and message blocks', function()
    local encoder = SessionUpdateEncoder({})
    local emitted = {}
    local relay = StreamRelay(encoder, function(update, raw)
      emitted[#emitted + 1] = { update = update, raw = raw }
    end)

    relay:handle({ event_kind = 'block_started', index = 0, block = { block_kind = 'thinking', content = 'plan ' } })
    relay:handle({ event_kind = 'block_updated', index = 0, delta = { content_delta = 'first' } })
    relay:handle({ event_kind = 'block_ended', index = 0, block = { block_kind = 'thinking', content = 'plan first' } })
    relay:handle({ event_kind = 'block_started', index = 1, block = { block_kind = 'text', content = 'done' } })
    relay:handle({ event_kind = 'block_ended', index = 1, block = { block_kind = 'text', content = 'done' } })
    relay:flush()
    relay:close()

    eq(2, #emitted)
    eq('agent_thought_chunk', emitted[1].update.sessionUpdate)
    eq('plan first', emitted[1].update.content.text)
    eq(true, emitted[1].raw)
    eq('agent_message_chunk', emitted[2].update.sessionUpdate)
    eq('done', emitted[2].update.content.text)
    eq(true, emitted[2].raw)
  end)

  it('orders out-of-sequence blocks and emits completed tool calls in index order', function()
    local encoder = SessionUpdateEncoder({ shell = { kind = 'execute' } })
    local emitted = {}
    local relay = StreamRelay(encoder, function(update, raw)
      emitted[#emitted + 1] = { update = update, raw = raw }
    end)

    local tool_block = {
      block_kind = 'tool-call',
      tool_call_id = 'call-1',
      tool_name = 'shell',
      raw_arguments = '{"cmd":"pwd"}',
    }

    relay:handle({ event_kind = 'block_started', index = 1, block = tool_block })
    relay:handle({ event_kind = 'block_ended', index = 1, block = tool_block })
    eq(0, #emitted)

    relay:handle({ event_kind = 'block_started', index = 0, block = { block_kind = 'text', content = 'checking' } })
    relay:handle({ event_kind = 'block_ended', index = 0, block = { block_kind = 'text', content = 'checking' } })
    relay:flush()
    relay:close()

    eq(2, #emitted)
    eq('agent_message_chunk', emitted[1].update.sessionUpdate)
    eq('checking', emitted[1].update.content.text)
    eq(true, emitted[1].raw)
    eq('tool_call', emitted[2].update.sessionUpdate)
    eq('call-1', emitted[2].update.toolCallId)
    eq('shell', emitted[2].update.title)
    eq('execute', emitted[2].update.kind)
    eq(false, emitted[2].raw)
  end)

  it('resets block sequence state cleanly between turns', function()
    local encoder = SessionUpdateEncoder({})
    local emitted = {}
    local relay = StreamRelay(encoder, function(update)
      emitted[#emitted + 1] = update
    end)

    relay:handle({ event_kind = 'block_started', index = 0, block = { block_kind = 'text', content = 'first' } })
    relay:handle({ event_kind = 'block_ended', index = 0, block = { block_kind = 'text', content = 'first' } })
    relay:flush()
    relay:reset()
    relay:handle({ event_kind = 'block_started', index = 0, block = { block_kind = 'text', content = 'second' } })
    relay:handle({ event_kind = 'block_ended', index = 0, block = { block_kind = 'text', content = 'second' } })
    relay:flush()
    relay:close()

    eq(2, #emitted)
    eq('first', emitted[1].content.text)
    eq('second', emitted[2].content.text)
  end)
end)
