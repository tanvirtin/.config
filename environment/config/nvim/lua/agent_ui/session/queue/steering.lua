local lazy = require('core.lazy')

local ToolSteering = lazy('agent_ui.session.queue.ToolSteering')
local NativeSteering = lazy('agent_ui.session.queue.NativeSteering')

local steering = {}

function steering.native(connection)
  return type(connection) == 'table'
    and type(connection.capabilities) == 'function'
    and connection:capabilities().steer == true
end

function steering.create(session)
  return steering.native(session.connection) and NativeSteering(session) or ToolSteering(session)
end

return steering
