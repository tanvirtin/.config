local lazy = require('core.lazy')

local event = lazy('core.event')
local object = lazy('core.utils.object')
local hub = lazy('agent_ui.session.hub')

local router = {}

router.COMMANDS = { 'agent_ui' }

local disposers = {}

function router.commands()
  return object.map(function(name)
    return require('agent_ui.cli.commands.' .. name)
  end, router.COMMANDS)
end

function router.find(name)
  for _, command in ipairs(router.commands()) do
    if command.name == name then return command end
  end
end

function router.execute(name, args)
  local command = router.find(name)

  if not command then error(string.format('unknown Agent command "%s"', tostring(name)), 2) end

  return command.execute(args or { args = '', range = 0 })
end

function router.teardown()
  for _, dispose in ipairs(disposers) do
    dispose()
  end

  disposers = {}
end

function router.setup()
  router.teardown()

  for _, command in ipairs(router.commands()) do
    disposers[#disposers + 1] = event.command(command.name, command.execute, command.opts)
  end

  local group = event.augroup('agent_ui')

  group.on('VimLeavePre', function()
    hub.shutdown()
  end)

  disposers[#disposers + 1] = group.dispose
end

return router
