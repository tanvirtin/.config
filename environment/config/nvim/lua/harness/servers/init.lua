local servers = {}

servers.DEFAULT = 'acp'

servers.MODULES = {
  acp = 'harness.servers.acp',
}

servers.SIMULATORS = {
  acp = 'harness.servers.acp.sim_driver',
  fake = 'harness.servers.fake.sim_driver',
}

function servers.simulators()
  local out = {}

  for _, name in ipairs(vim.tbl_keys(servers.SIMULATORS)) do
    out[#out + 1] = require(servers.SIMULATORS[name])
  end

  table.sort(out, function(a, b)
    return a.NAME < b.NAME
  end)

  return out
end

function servers.get(name)
  local module = servers.MODULES[name or servers.DEFAULT]

  if not module then return nil, 'unknown agent server: ' .. tostring(name) end

  return require(module)
end

return servers
