local Acp = require('agent.acp.Server')
local providers = require('agent.providers')
local agent_tools = require('nvim_mcp.agent_tools')
local workspace_context = require('agent.acp.workspace_context')

local bridge = {}
local connections = {}
local receiver = 'return require(\'agent.acp_stdio\').on_message(...)'

function bridge.disconnect(channel)
  local worker = connections[channel]

  if not worker then return end

  connections[channel] = nil
  worker:close()
end

function bridge._watch_channel(channel, worker)
  if connections[channel] ~= worker then return end

  if vim.api.nvim_get_chan_info(channel).mode ~= 'rpc' then
    bridge.disconnect(channel)
    return
  end

  vim.defer_fn(function()
    bridge._watch_channel(channel, worker)
  end, 1000)
end

function bridge.open(channel, options)
  assert(type(channel) == 'number' and vim.api.nvim_get_chan_info(channel).mode == 'rpc', 'Expected an RPC channel')
  assert(not connections[channel], 'The native agent is already attached to this channel')

  local worker = Acp({
    tools = function()
      return { agent_tools.lua() }
    end,
    system_prompt = agent_tools.SYSTEM,
    context_provider = workspace_context.build,
    model = function()
      return providers.build_model(options)
    end,
    send = function(message)
      if not connections[channel] then return end

      local ok = pcall(vim.rpcnotify, channel, 'nvim_exec_lua', receiver, { message })

      if not ok then vim.schedule(function()
        bridge.disconnect(channel)
      end) end
    end,
  })

  connections[channel] = worker

  vim.defer_fn(function()
    bridge._watch_channel(channel, worker)
  end, 1000)

  return true
end

function bridge.receive(channel, message)
  local worker = connections[channel]

  if worker then worker:receive(message) end
end

return bridge
