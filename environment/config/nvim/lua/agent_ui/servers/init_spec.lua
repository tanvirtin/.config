local servers = require('agent_ui.servers')

local eq = assert.are.same

describe('agent_ui.servers:', function()
  it('finds the server an agent names, ACP by default', function()
    eq(require('agent_ui.servers.acp'), servers.get('acp'))
    eq(require('agent_ui.servers.acp'), servers.get(nil))
    eq('function', type(servers.get().connect))
  end)

  it('refuses a server it does not know', function()
    eq({ nil, 'unknown agent server: carrier-pigeon' }, { servers.get('carrier-pigeon') })
  end)
end)
