local Timer = require('core.Timer')
local Acp = require('agent.acp.Server')
local providers = require('agent.providers')
local AcpServer = require('agent_ui.servers.acp')
local agent_tools = require('nvim_mcp.agent_tools')

local native = { NAME = 'native' }

function native.build_model_options(agent, requested)
  local meta = agent.meta or {}
  local provider, model = providers.split(agent.model)
  local base = meta.provider or provider
  local selected, name = providers.split(requested)
  local target = selected or base
  return {
    provider = target,
    model = name or (not selected and model or nil),
    env = agent.environment and agent:environment() or agent.env,
    base_url = target == base and meta.base_url or nil,
    extra_body = target == base and meta.extra_body or nil,
    connect_timeout = meta.connect_timeout,
  }
end

function native.spawn(agent, dir, options)
  options = options or {}

  local meta = agent.meta or {}
  local provider, model = providers.split(agent.model)
  local transport = {}
  local worker = Acp({
    tools = function(_, cwd, tool_opts)
      tool_opts = tool_opts or {}
      return agent_tools.build_native({
        caller = options.caller,
        cwd = cwd or dir,
        names = agent_tools.select_tools(meta.tools, tool_opts.tools),
        read_only = meta.read_only == true or tool_opts.read_only == true,
      })
    end,
    system_prompt = agent_tools.SYSTEM,
    default_prompt = agent.system,
    thinking = meta.thinking,
    mode = meta.mode,
    request_limit = meta.request_limit,
    context_window = meta.context_window,
    model_id = model,
    models = meta.models,
    normalize_model_id = function(requested, current)
      local base = meta.provider or provider
      local selected, bare = providers.split(requested)
      if selected and selected ~= base then return requested, true end
      if selected and (not bare or bare == 'auto') then return current or 'auto' end
      if selected and bare and providers.split(bare) then return requested end
      return bare or requested
    end,
    model = options.model or function(model_id)
      return providers.build_model(native.build_model_options(agent, model_id))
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
      return (options and options.spawn and options.spawn(spec, cwd)) or native.spawn(spec, cwd, options)
    end,
  })
end

return native
