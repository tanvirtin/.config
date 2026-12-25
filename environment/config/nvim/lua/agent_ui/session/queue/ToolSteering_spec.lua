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

    return session, session.emitted[1]
  end

  it('marks a steer as waiting until the agent takes it on a tool call', function()
    local session, event = steered()

    eq(true, event.steer_waiting)

    eq(1, #session:steering():take())
    eq(nil, event.steer_waiting)
    eq(true, vim.tbl_contains(session.notified, events.NOTICE.reset))
  end)

  it('clears the waiting mark when the turn ends first and the steer is queued instead', function()
    local session, event = steered()

    session:steering():settle()

    eq(nil, event.steer_waiting)
    eq({ 'turn left' }, session.prompts:queued())
  end)
end)
