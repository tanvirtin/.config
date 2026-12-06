local router = require('agent_ui.cli.router')

local eq = assert.are.same

describe('agent_ui.cli.router:', function()
  after_each(function()
    router.setup()
  end)

  it('registers the one :Agent command', function()
    router.setup()

    local registered = vim.api.nvim_get_commands({})

    eq(
      { 'Agent' },
      vim.tbl_map(function(command)
        return command.name
      end, router.commands())
    )
    eq('Agent', registered.Agent.name)

    for name in pairs(registered) do
      assert.is_false(name ~= 'Agent' and name:find('^Agent') ~= nil, name .. ' should be a subcommand of :Agent')
    end
  end)

  it('removes its command and shutdown hook on teardown', function()
    router.setup()
    router.teardown()

    local registered = vim.api.nvim_get_commands({})

    assert.is_nil(registered.Agent)
    assert.is_false(pcall(vim.api.nvim_get_autocmds, { group = 'agent_ui' }))
  end)

  it('runs a command by name, and refuses unknown ones', function()
    assert.is_nil(router.execute('Agent', { args = 'cancel', range = 0 }))

    assert.has_error(function()
      router.execute('AgentNope')
    end)
  end)

  it('gives every command a name, a description and an execute function', function()
    for _, command in ipairs(router.commands()) do
      eq('string', type(command.name))
      eq('string', type(command.opts.desc))
      eq('function', type(command.execute))
    end
  end)
end)
