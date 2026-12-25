local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('agent_ui.async')
local content = lazy('agent_ui.types.content')

local NativeSteering = Object:extend()

NativeSteering.NAME = 'native'

function NativeSteering:constructor(session)
  return { session = session, connection = session.connection }
end

function NativeSteering:steer(text, context, event)
  local session = self.session

  return async.run(function()
    local taken, err = session.connection:steer(session.id, content.prompt(text, context))

    if err then return nil, err end

    if taken == false then session.prompts:unsteer(event, text, context) end

    return taken
  end)
end

function NativeSteering:is_waiting()
  return false
end

function NativeSteering:take()
  return {}
end

function NativeSteering:settle() end

return NativeSteering
