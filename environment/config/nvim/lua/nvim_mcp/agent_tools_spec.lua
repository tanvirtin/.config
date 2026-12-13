local agent_tools = require('nvim_mcp.agent_tools')

local eq = assert.are.same

describe('nvim_mcp.agent_tools lua:', function()
  it('asks permission to run the code it was given', function()
    local tool = agent_tools.lua()
    local request = tool.build_permission_request({ code = 'return 1' })

    eq('lua', tool.name)
    eq('Run Lua in Neovim', request.title)
    eq('return 1', request.content[1].content.text)
  end)

  it('refuses a call without code', function()
    local request, problem = agent_tools.lua().build_permission_request({})

    eq(nil, request)
    eq('Lua code is required', problem)
  end)
end)
