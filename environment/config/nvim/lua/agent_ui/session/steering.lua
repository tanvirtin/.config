local lazy = require('core.lazy')

local ToolSteering = lazy('agent_ui.session.ToolSteering')
local NativeSteering = lazy('agent_ui.session.NativeSteering')

local steering = {}

function steering.native(connection)
  return type(connection) == 'table'
    and type(connection.capabilities) == 'function'
    and connection:capabilities().steer == true
end

function steering.of(session)
  local current = session._steering

  if current and current.connection == session.connection then return current end
  if current then current:settle() end

  session._steering = steering.native(session.connection) and NativeSteering(session) or ToolSteering(session)

  return session._steering
end

return steering
