local Block = require('agent_ui.transcript.model.Block')
local actions = require('agent_ui.transcript.actions')
local content = require('agent_ui.transcript.model.content')
local builtin = require('agent_ui.transcript.model.content.builtin')

local eq = assert.are.same

describe('agent_ui.transcript.actions:', function()
  before_each(function()
    content.reset()
    builtin()
  end)

  after_each(function()
    content.reset()
    builtin()
  end)

  it('should find the built-in diff action', function()
    local action = actions.find(Block.make(Block.KIND.diff, { 'x' }), 'diff')

    assert.is_not_nil(action)
    eq('diff', action.key)
  end)

  it('should find the built-in diff open and yank actions', function()
    local block = Block.make(Block.KIND.diff, { 'x' })

    assert.is_not_nil(actions.find(block, 'open'))
    assert.is_not_nil(actions.find(block, 'yank'))
  end)

  it('should find the built-in JSON yank action', function()
    local block = { kind = Block.KIND.tool, lang = 'json' }

    assert.is_not_nil(actions.find(block, 'yank'))
  end)

  it('should find the built-in message yank action', function()
    assert.is_not_nil(actions.find(Block.make(Block.KIND.message, { 'x' }), 'yank'))
  end)

  it('should find the built-in CSV yank action', function()
    local block = { kind = Block.KIND.tool, lang = 'csv' }

    assert.is_not_nil(actions.find(block, 'yank'))
  end)

  it('should run an action and return its result', function()
    local called = false

    content.register({
      id = 'custom',
      kind = 'custom',
      render = { mode = 'raw' },
      actions = {
        {
          key = 'go',
          handler = function()
            called = true
            return 'ok'
          end,
        },
      },
    })

    local action_result = actions.run({}, { kind = 'custom' }, 'go')
    local handled, result = action_result and action_result.handled, action_result and action_result.result

    eq(true, handled)
    eq('ok', result)
    eq(true, called)
  end)

  it('should run a bound handler when the type declares only a key', function()
    content.register({
      id = 'symbolic',
      kind = 'symbolic',
      render = { mode = 'raw' },
      actions = { { key = 'symbolic-go' } },
    })

    actions.bind('symbolic-go', function()
      return 'bound'
    end)

    local action_result = actions.run({}, { kind = 'symbolic' }, 'symbolic-go')
    local handled, result = action_result and action_result.handled, action_result and action_result.result

    eq(true, handled)
    eq('bound', result)
  end)

  it('should unbind a handler', function()
    content.register({
      id = 'unbind',
      kind = 'unbind',
      render = { mode = 'raw' },
      actions = { { key = 'unbind-key' } },
    })

    actions.bind('unbind-key', function()
      return 'ok'
    end)

    local action_result = actions.run({}, { kind = 'unbind' }, 'unbind-key')
    local handled, result = action_result and action_result.handled, action_result and action_result.result

    eq(true, handled)
    eq('ok', result)

    actions.unbind('unbind-key')

    assert.is_false((actions.run({}, { kind = 'unbind' }, 'unbind-key') or {}).handled)
  end)

  it('should respect when and fall back', function()
    content.register({
      id = 'custom',
      kind = 'custom',
      render = { mode = 'raw' },
      actions = {
        {
          key = 'go',
          when = function()
            return false
          end,
          handler = function() end,
        },
      },
    })

    eq(nil, actions.find({ kind = 'custom' }, 'go'))
    assert.is_false((actions.run({}, { kind = 'custom' }, 'go') or {}).handled)
  end)

  it('should return nil without a block', function()
    eq(nil, actions.find(nil, 'diff'))
    assert.is_false((actions.run({}, nil, 'diff') or {}).handled)
  end)
end)
