local SessionConfig = require('agent_ui.session.SessionConfig')
local config = require('agent_ui.types.config')
local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')

local eq = assert.are.same

describe('agent_ui.session.SessionConfig:', function()
  local function options()
    return {
      config.Option({
        id = 'mode',
        category = 'mode',
        current = 'plan',
        choices = { config.Choice({ value = 'plan', name = 'Plan' }), config.Choice({ value = 'code', name = 'Code' }) },
      }),
      config.Option({
        id = 'model',
        category = 'model',
        current = 'opus',
        choices = { config.Choice({ value = 'opus', name = 'Opus' }) },
      }),
    }
  end

  it('keeps the confirmed mode when the agent rejects a switch', function()
    local session = fake.session()
    local settings = SessionConfig(session)
    settings:configure(options())
    session.connection = {
      set_option = function()
        return nil, 'mode locked'
      end,
    }

    local _, err = settings:set_option('mode', 'code'):wait()
    assert.is_truthy(tostring(err):find('mode locked', 1, true))
    eq('plan', settings:mode().id)
  end)

  it('finds options by id or category, and the mode and model chosen in them', function()
    local session = fake.session()
    local settings = SessionConfig(session)

    settings:configure(options())

    eq('Opus', settings:choice('model').name)
    eq('model', settings:option('model').id)
    eq({ id = 'plan', name = 'Plan' }, settings:mode())
    eq({ { id = 'plan', name = 'Plan' }, { id = 'code', name = 'Code' } }, settings:mode_choices())
    eq({ events.NOTICE.config }, session.notified)
  end)

  it('applies option, mode and command updates to the session', function()
    local session = fake.session()
    local settings = SessionConfig(session)

    settings:apply(events.new({ kind = events.KIND.config, options = options() }))
    settings:apply(events.new({ kind = events.KIND.mode, id = 'code' }))
    settings:apply(events.new({ kind = events.KIND.commands, commands = { { name = 'review' } } }))

    eq('code', session.options[1].current)
    eq('review', session.commands[1].name)
  end)

  it('preserves acp:modes across config updates that omit mode', function()
    local acp_config = require('agent_ui.servers.acp.config')
    local session = fake.session()
    local settings = SessionConfig(session)

    settings:configure(acp_config.options({
      { id = 'model', category = 'model', currentValue = 'a', options = { { value = 'a', name = 'A' } } },
    }, {
      currentModeId = 'default',
      availableModes = {
        { id = 'default', name = 'Default' },
        { id = 'auto', name = 'Auto' },
      },
    }))

    settings:configure({
      config.Option({
        id = 'model',
        category = 'model',
        current = 'b',
        choices = { config.Choice({ value = 'b', name = 'B' }) },
      }),
    })

    eq('B', settings:choice('model').name)
    eq({ id = 'default', name = 'Default' }, settings:mode())
  end)

  it('reconciles permissions on mode updates and advances rapid cycle_mode presses', function()
    local async = require('agent_ui.async')
    local object = require('core.utils.object')
    local reconciled = 0
    local settings
    local session = object.extend(fake.session(), {
      permissions = {
        reconcile = function()
          reconciled = reconciled + 1
        end,
      },
      set_option = function(_, id, value)
        return settings:set_option(id, value)
      end,
      set_mode = function(_, id)
        return settings:set_mode(id)
      end,
      mode = function()
        return settings:mode()
      end,
      mode_choices = function()
        return settings:mode_choices()
      end,
    })
    local sent, replies = {}, {}
    session.connection = {
      set_option = function(_, _, _, value)
        sent[#sent + 1] = value
        local future = async.Future.new()
        replies[#replies + 1] = future
        return async.await(future)
      end,
    }
    settings = SessionConfig(session)
    settings:configure({
      config.Option({
        id = 'mode',
        category = 'mode',
        current = 'ask',
        choices = {
          config.Choice({ value = 'ask', name = 'Ask' }),
          config.Choice({ value = 'accept_edits', name = 'Accept edits' }),
          config.Choice({ value = 'auto', name = 'Auto' }),
        },
      }),
    })

    reconciled = 0
    local first = settings:cycle_mode()
    local second = settings:cycle_mode()
    async.drain()
    eq({ 'accept_edits', 'auto' }, sent)

    replies[2]:set_result(nil)
    replies[1]:set_result(nil)
    async.drain()
    first:wait()
    second:wait()

    eq('auto', settings:mode().id)
    eq(1, reconciled)

    settings:apply(events.new({ kind = events.KIND.mode, id = 'ask' }))
    eq('ask', settings:mode().id)
    eq(2, reconciled)
  end)

  it('ignores an empty set of options, and has no mode without a mode option', function()
    local session = fake.session()
    local settings = SessionConfig(session)

    settings:configure({})

    eq({}, session.options)
    eq(nil, settings:mode())
    eq({}, settings:mode_choices())
    eq(nil, settings:set_mode('code'))
  end)
end)
