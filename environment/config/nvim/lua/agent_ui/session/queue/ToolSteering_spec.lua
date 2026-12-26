local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')
local PromptQueue = require('agent_ui.session.queue.PromptQueue')

local eq = assert.are.same

describe('agent_ui.session.ToolSteering:', function()
  local function steered()
    local session = fake.session()

    session.prompts = PromptQueue(session)
    session.state = 'running'
    session.prompts:steer('turn left')

    return { session = session, event = session.emitted[1] }
  end

  it('tracks waiting state out-of-band without mutating the history event', function()
    local session_result = steered()
    local session, event = session_result.session, session_result.event

    eq(nil, event.steer_waiting)
    eq(true, session:steering():is_waiting(event))

    eq(1, #session:steering():take())
    eq(false, session:steering():is_waiting(event))
    eq(nil, event.steer_waiting)
    eq(true, vim.tbl_contains(session.notified, events.NOTICE.reset))
  end)

  it('clears the waiting state when the turn ends first and queues the steer instead', function()
    local session_result = steered()
    local session, event = session_result.session, session_result.event

    session:steering():settle()

    eq(false, session:steering():is_waiting(event))
    eq(nil, event.steer_waiting)
    eq({ 'turn left' }, session.prompts:queued())
  end)
end)
