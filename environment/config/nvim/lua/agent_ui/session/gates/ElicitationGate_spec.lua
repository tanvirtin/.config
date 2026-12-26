local async = require('agent_ui.async')
local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')
local elicitation = require('agent_ui.types.elicitation')
local ElicitationGate = require('agent_ui.session.gates.ElicitationGate')

local eq = assert.are.same

local FORM = elicitation.Request({
  mode = 'form',
  message = 'Which database?',
  tool = 't1',
  fields = {
    elicitation.Field({
      key = 'db',
      kind = 'choice',
      title = 'Database',
      other = 'db_custom',
      options = { elicitation.Option({ value = 'pg', label = 'Postgres' }) },
    }),
    elicitation.Field({ key = 'db_custom', kind = 'text' }),
  },
})

local URL = elicitation.Request({ mode = 'url', message = 'Sign in', url = 'https://x', id = 'e1' })

local function gate_with(elicit)
  local session = fake.session()

  session.elicit = elicit

  return { gate = ElicitationGate(session), session = session }
end

describe('agent_ui.session.ElicitationGate:', function()
  it('asks the session\'s elicit and answers with it, recording what was answered', function()
    local asked
    local gate_result = gate_with(function(ask)
      asked = ask
      return elicitation.accept({ db = 'pg', db_custom = 'v16' })
    end)
    local gate, session = gate_result.gate, gate_result.session
    local answer = gate:request(FORM)

    eq(FORM, asked.request)
    eq(session, asked.session)
    eq('accept', answer.result.action)

    local event = session.emitted[1]

    eq(events.KIND.elicitation, event.kind)
    eq({ 'Which database?', 'accept', 't1' }, { event.message, event.action, event.tool })
    eq({ { label = 'Database', value = 'Postgres; v16' } }, event.answers)
    eq({}, session.notified)
    eq({}, gate:waiting())
  end)

  it('declines when nobody can answer, or when answering fails', function()
    eq('decline', gate_with(nil).gate:request(FORM).result.action)
    eq(
      'decline',
      gate_with(function()
        error('boom')
      end).gate:request(FORM).result.action
    )
  end)

  it('lists the question while it waits, and settles when the answer comes', function()
    local later = async.Future.new()
    local gate_result = gate_with(function()
      return later
    end)
    local gate, session = gate_result.gate, gate_result.session
    local answer = gate:request(FORM)

    eq({ { kind = 'elicitation', id = 't1', title = 'Which database?' } }, gate:waiting())

    later:set_result(elicitation.decline())
    async.drain()

    eq('decline', answer.result.action)
    eq({}, gate:waiting())
    eq({ events.NOTICE.waiting, events.NOTICE.waiting }, session.notified)
  end)

  it('cancels everything open, dismissing each prompt once', function()
    local dismissed = 0
    local gate = gate_with(function()
      local later = async.Future.new()

      later.dismiss = function()
        dismissed = dismissed + 1
        later:set_result(elicitation.cancel())
      end

      return later
    end).gate
    local first, second = gate:request(FORM), gate:request(URL)

    gate:cancel_all()

    eq({ 'cancel', 'cancel' }, { first.result.action, second.result.action })
    eq(2, dismissed)
    eq({}, gate:waiting())
  end)

  it('cancels one question when the agent withdraws it', function()
    local later = async.Future.new()
    local gate = gate_with(function()
      return later
    end).gate
    local answer = gate:request(FORM)

    answer.cancel()

    eq('cancel', answer.result.action)
    eq({}, gate:waiting())
  end)

  it('closes an open url question the agent finished on its own', function()
    local later = async.Future.new()
    local dismissed = false
    local gate_result = gate_with(function()
      later.dismiss = function()
        dismissed = true
      end
      return later
    end)
    local gate, session = gate_result.gate, gate_result.session
    local answer = gate:request(URL)

    gate:complete('e1')

    eq('accept', answer.result.action)
    assert.is_true(dismissed)
    assert.is_true(session.emitted[1].completed)
  end)

  it('notes when a url question the user accepted is finished, once', function()
    local gate_result = gate_with(function()
      return elicitation.accept()
    end)
    local gate, session = gate_result.gate, gate_result.session

    gate:request(URL)
    gate:complete('e1')
    gate:complete('e1')
    gate:complete('unknown')

    eq(2, #session.emitted)
    eq({ nil, true }, { session.emitted[1].completed, session.emitted[2].completed })
  end)

  it('gates elicitation resume behind local GPU admission symmetrically with permissions', function()
    local object = require('core.utils.object')
    local later = async.Future.new()
    local admitted = false
    local session = object.extend(fake.session(), {
      elicit = function()
        return later
      end,
      endpoint_pool = 'http://127.0.0.1:8080/v1',
      admit = function()
        return admitted
      end,
    })
    local gate = ElicitationGate(session)

    local answer = gate:request(FORM)
    later:set_result(elicitation.accept({ db = 'pg' }))
    async.drain()

    eq(false, answer.done)
    eq(true, gate:has_pending())

    admitted = true
    gate:resume()
    eq(true, answer.done)
    eq('accept', answer.result.action)
    eq(false, gate:has_pending())
  end)
end)
