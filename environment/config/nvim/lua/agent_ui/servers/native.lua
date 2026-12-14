local Timer = require('core.Timer')
local Acp = require('agent.acp.Server')
local providers = require('agent.providers')
local AcpServer = require('agent_ui.servers.acp')
local agent_tools = require('nvim_mcp.agent_tools')

local native = { NAME = 'native' }

function native.spawn(_, _, options)
  options = options or {}

  local transport = {}
  local worker = Acp({
    tools = function()
      return { agent_tools.lua() }
    end,
    system_prompt = agent_tools.SYSTEM,
    model = options.model or function()
      return providers.build_model({})
    end,
    send = function(message)
      Timer.schedule(function()
        if not transport.closed then transport.deliver(message) end
      end)
    end,
  })

  function transport:on_message(callback)
    self.deliver = callback
  end

  function transport:on_close(callback)
    self.closed_callback = callback
  end

  function transport:send(message)
    Timer.schedule(function()
      if not self.closed then worker:receive(message) end
    end)
  end

  function transport:close()
    if self.closed then return end

    self.closed = true
    worker:close()

    if self.closed_callback then self.closed_callback({ code = 0 }) end
  end

  return transport
end

function native.connect(agent, dir, options)
  return AcpServer.connect(agent, dir, {
    spawn = function(spec, cwd)
      return (options and options.spawn and options.spawn(spec, cwd)) or native.spawn(spec, cwd)
    end,
  })
end

return native
