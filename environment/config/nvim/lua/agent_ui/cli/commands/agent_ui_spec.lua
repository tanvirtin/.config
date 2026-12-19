local object = require('core.utils.object')
local agent_ui = require('agent_ui')
local command = require('agent_ui.cli.commands.agent_ui').command

local eq = assert.are.same

describe('agent_ui.cli.commands.agent_ui:', function()
  local called, saved

  local function run(text, extra)
    command.execute(object.extend({ args = text, range = 0 }, extra or {}))
  end

  before_each(function()
    called, saved = {}, {}

    local function record(owner, name)
      saved[#saved + 1] = { owner, name, owner[name] }
      owner[name] = function(...)
        called[#called + 1] = { name, ... }
      end
    end

    for _, name in ipairs(agent_ui.VERBS) do
      record(agent_ui, name)
    end
  end)

  after_each(function()
    for _, entry in ipairs(saved) do
      entry[1][entry[2]] = entry[3]
    end
  end)

  it('opens the sessions selector when it is run bare, as the one thing worth a bare command', function()
    run('')

    eq({ { 'switch' } }, called)
  end)

  it('asks with the rest of the line, and with the lines of a range', function()
    run('ask what is wrong here?')
    run('ask explain this', { range = 2, line1 = 4, line2 = 9 })

    eq({ 'ask', 'what is wrong here?', { range = nil } }, called[1])
    eq({ 'ask', 'explain this', { range = { 4, 9 } } }, called[2])
  end)

  it('does not take a prompt for a command just because its first word is one', function()
    run('new feature please')

    eq({ 'new', { agent = 'feature please' } }, called[1])
  end)

  it('passes a scope to revert and quickfix, and an agent to new', function()
    run('revert turn')
    run('quickfix')
    run('new opencode')

    eq({ { 'revert', 'turn' }, { 'quickfix', '' }, { 'new', { agent = 'opencode' } } }, called)
  end)

  it('says which commands there are when the first word is none of them', function()
    local notice = require('agent_ui.ui.notice')
    local warn, said = notice.warn, nil

    notice.warn = function(message)
      said = message
    end
    run('frobnicate')
    notice.warn = warn

    assert.truthy(said:find('no Agent command "frobnicate"', 1, true))
    assert.truthy(said:find('permissions', 1, true))
    eq({}, called)
  end)

  it('completes the commands, then the words each one takes', function()
    eq(command.names(), command.complete('', 'Agent '))
    eq({ 'waiting' }, command.complete('wa', 'Agent wa'))
    eq({ 'edit', 'session', 'turn' }, command.complete('', 'Agent revert '))
  end)

  it('names every public verb as a command, and every command as a verb', function()
    local names = command.names()

    for _, verb in ipairs(agent_ui.VERBS) do
      assert.truthy(vim.tbl_contains(names, verb), verb .. ' has no :Agent command')
    end

    for _, name in ipairs(names) do
      assert.truthy(vim.tbl_contains(agent_ui.VERBS, name), name .. ' is not a verb')
    end
  end)
end)
