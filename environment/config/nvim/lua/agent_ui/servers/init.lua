local object = require('core.utils.object')

local servers = {}

servers.DEFAULT = 'acp'

servers.MODULES = {
  acp = 'agent_ui.servers.acp',
  native = 'agent_ui.servers.native',
}

servers.SIMULATORS = {
  acp = 'agent_ui.servers.acp.sim_driver',
  fake = 'agent_ui.servers.fake.sim_driver',
}

function servers.simulators()
  local out = {}

  for _, name in ipairs(object.keys(servers.SIMULATORS)) do
    out[#out + 1] = require(servers.SIMULATORS[name])
  end

  table.sort(out, function(a, b)
    return a.NAME < b.NAME
  end)

  return out
end

function servers.get(name)
  name = name == 'tin' and 'native' or name
  local module = servers.MODULES[name or servers.DEFAULT]

  if not module then return nil, 'unknown agent server: ' .. tostring(name) end

  return require(module)
end

return servers
