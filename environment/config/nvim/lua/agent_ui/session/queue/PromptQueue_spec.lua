local PromptQueue = require('agent_ui.session.queue.PromptQueue')
local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')

local eq = assert.are.same

describe('agent_ui.session.PromptQueue:', function()
  it('sends right away when idle, and holds messages while a turn runs', function()
    local session = fake.session()
    local queue = PromptQueue(session)

    queue:enqueue('now')
    eq({ 'now' }, session.prompted)

    session.state = 'running'
    queue:enqueue('later')
    queue:enqueue('much later')

    eq({ 'later', 'much later' }, queue:queued())

    session.state = 'idle'
    queue:drain()

    eq({ 'now', 'later' }, session.prompted)
    eq({ 'much later' }, queue:queued())
  end)

  it('does not dismiss a replacement at the same slot even when the text matches', function()
    local session = fake.session()
    local queue = PromptQueue(session)
    session.state = 'running'
    queue:enqueue('same')
    queue:enqueue('same')
    local id = tostring(queue.items[1].order)

    eq(true, queue:dismiss(1, id))
    eq(false, queue:dismiss(1, id))
    eq({ 'same' }, queue:queued())
    eq(3, #session.notified)
  end)

  it('hands everything back, emptying the same table', function()
    local session = fake.session()
    local queue = PromptQueue(session)
    local items = queue.items

    session.state = 'running'
    queue:enqueue('a')
    queue:enqueue('b')

    eq({ 'a', 'b' }, queue:take_all())
    eq(items, queue.items)
    eq(0, queue:size())
    eq(true, vim.tbl_contains(session.notified, events.NOTICE.queue))
  end)

  it('does not send while the session reloads', function()
    local session = fake.session()
    local queue = PromptQueue(session)

    session.state = 'loading'
    queue:enqueue('wait')

    eq({}, session.prompted)
    eq({ 'wait' }, queue:queued())
  end)

  it('queues a steer when no turn is running', function()
    local session = fake.session()
    local queue = PromptQueue(session)

    session.state = 'loading'
    queue:steer('turn left')

    eq({ 'turn left' }, queue:queued())
    eq({}, session.emitted)
  end)

  it('holds a steer the agent cannot take for its next tool call, and queues it if the turn ends first', function()
    local session = fake.session()
    local queue = PromptQueue(session)

    session.prompts = queue
    session.state = 'running'
    queue:steer('turn left')

    eq(
      { { kind = 'prompt', text = 'turn left', steered = true } },
      vim.tbl_map(function(event)
        return { kind = event.kind, text = event.text, steered = event.steered }
      end, session.emitted)
    )
    eq({}, queue:queued())

    session:steering():settle()

    eq({ 'turn left' }, queue:queued())
    eq(nil, session.emitted[1].steered)
    eq({}, session:steering():take())
  end)
end)
