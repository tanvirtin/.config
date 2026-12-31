local Timer = require('core.Timer')
local Acp = require('agent.acp.Server')
local providers = require('agent.providers')
local AcpServer = require('agent_ui.servers.acp')
local agent_tools = require('nvim_mcp.agent_tools')
local workspace_context = require('agent.acp.workspace_context')

local native = { NAME = 'native' }

local DEFAULT_RETRY = { max_attempts = 4, initial_delay = 1, max_delay = 8 }

function native._discovery_providers(meta, target)
  if type(meta.providers) ~= 'table' or #meta.providers == 0 then return end

  local providers_list, seen = {}, {}

  for _, id in ipairs(meta.providers) do
    if type(id) == 'string' and not seen[id] then
      seen[id] = true
      providers_list[#providers_list + 1] = id
    end
  end
  if not seen[target] then providers_list[#providers_list + 1] = target end

  return providers_list
end

function native.build_model_options(agent, requested)
  local meta = agent.meta or {}
  local ref = providers.split(agent.model)
  local provider, model = ref.provider, ref.model
  local base = meta.provider or provider
  if meta.provider and meta.provider ~= provider then model = nil end
  local requested_ref = providers.split(requested)
  local selected, name = requested_ref.provider, requested_ref.model
  local target = selected or base
  local retry = meta.retry
  if retry == nil then retry = DEFAULT_RETRY end
  return {
    provider = target,
    model = name or (not selected and model or nil),
    discover = true,
    discover_providers = native._discovery_providers(meta, target),
    retry = retry,
    env = agent.get_environment and agent:get_environment() or agent.env,
    base_url = target == base and meta.base_url or nil,
    extra_body = target == base and meta.extra_body or nil,
    connect_timeout = meta.connect_timeout,
  }
end

function native.spawn(agent, dir, options)
  options = options or {}

  local meta = agent.meta or {}
  local ref = providers.split(agent.model)
  local provider, model = ref.provider, ref.model
  local transport = {}
  local worker = Acp({
    tools = function(_, cwd, tool_opts)
      tool_opts = tool_opts or {}
      return agent_tools.build_native({
        caller = options.caller,
        cwd = cwd or dir,
        names = agent_tools.select_tools(meta.tools, tool_opts.tools),
        read_only = meta.read_only == true or tool_opts.read_only == true,
        ceiling = tool_opts.ceiling,
      })
    end,
    system_prompt = agent_tools.SYSTEM,
    default_prompt = agent.system,
    context_provider = workspace_context.build,
    thinking = meta.thinking,
    mode = meta.mode,
    request_limit = meta.request_limit,
    context_window = meta.context_window,
    default_provider = meta.provider or provider,
    model_id = model,
    models = meta.models,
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
