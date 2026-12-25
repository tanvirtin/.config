local list = require('core.utils.list')
local transport = require('agent_ui.servers.acp.transport')
local Connection = require('agent_ui.servers.acp.Connection')

local AcpServer = {}

AcpServer.NAME = 'acp'

function AcpServer.spawn(agent, dir)
  return transport.process(
    list.extend({ agent:find_executable() }, agent.args),
    { cwd = dir, env = agent:get_environment() }
  )
end

function AcpServer.connect(agent, dir, opts)
  local spawned = opts and opts.spawn and opts.spawn(agent, dir) or AcpServer.spawn(agent, dir)
  local connection = Connection(spawned, dir)

  connection.login = agent.login
  connection.fork_at_message = agent.fork_at_message == true

  local _, err = connection:initialize()

  if err then
    connection:close()
    return nil, err
  end

  return connection
end

return AcpServer
