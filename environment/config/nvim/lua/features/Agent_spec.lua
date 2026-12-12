local AgentFeature = require('features.Agent')

local eq = assert.are.same

describe('features.Agent:', function()
  it('parses a prompt from the command string', function()
    local options = AgentFeature():parse('read the buffer')

    eq('read the buffer', options.prompt)
    eq(nil, options.model)
  end)

  it('parses a model flag before the prompt', function()
    local options = AgentFeature():parse('--model google/gemini-2.5-flash summarize this')

    eq('google/gemini-2.5-flash', options.model)
    eq('summarize this', options.prompt)
  end)

  it('parses a provider flag', function()
    local options = AgentFeature():parse({ '--provider', 'gateway', 'hi' })

    eq('gateway', options.provider)
    eq('hi', options.prompt)
  end)

  it('exposes editor tools through the native agent tool bridge', function()
    local bridge = require('nvim_mcp.agent_tools')
    local vt = require('core.system.vt')
    local tools = bridge.build({ names = { 'ui_capabilities' } })

    eq(1, #tools)
    eq('ui_capabilities', tools[1].declaration.name)
    eq('kitty_graphics = false\nlibghostty_vt = ' .. tostring(vt.available()), tools[1].run({}))
  end)
end)
