local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')

vim.opt.runtimepath:prepend(root)

local Acp = require('agent.acp.Server')
local providers = require('agent.providers')
local AgentFeature = require('features.Agent')
local workspace_context = require('agent.acp.workspace_context')
local jsonrpc = require('acp.jsonrpc')

local eof = false
local requests = {}

local function send(message)
  if eof then return end

  if jsonrpc.is_response(message) then requests[message.id] = nil end

  io.stdout:write(jsonrpc.encode(message), '\n')
  io.stdout:flush()
end

local feature = AgentFeature()
local options = feature:parse(arg)
local server
local address = vim.env.TIN_AGENT_NVIM

if address and address ~= '' then
  local editor = vim.fn.sockconnect('pipe', address, { rpc = true })

  assert(editor > 0, 'Could not connect to TIN_AGENT_NVIM')

  local channel = vim.rpcrequest(editor, 'nvim_get_api_info')[1]

  package.loaded['agent.acp_stdio'] = { on_message = send }

  vim.rpcrequest(editor, 'nvim_exec_lua', 'return require(\'features.agent_bridge\').open(...)', { channel, options })

  server = {
    receive = function(_, message)
      local ok = pcall(
        vim.rpcnotify,
        editor,
        'nvim_exec_lua',
        'return require(\'features.agent_bridge\').receive(...)',
        { channel, message }
      )

      if not ok and jsonrpc.is_request(message) then
        send(jsonrpc.error(message.id, -32603, 'Native agent editor connection closed'))
      end
    end,
    alive = function()
      return vim.api.nvim_get_chan_info(editor).mode == 'rpc'
    end,
    close = function()
      pcall(
        vim.rpcnotify,
        editor,
        'nvim_exec_lua',
        'return require(\'features.agent_bridge\').disconnect(...)',
        { channel }
      )
      vim.fn.chanclose(editor)
    end,
  }
else
  server = Acp({
    send = send,
    context_provider = workspace_context.build,
    model = function()
      return providers.build_model(options)
    end,
  })
end

local pending = ''

vim.fn.stdioopen({
  on_stdin = function(_, lines)
    if #lines == 1 and lines[1] == '' then
      eof = true
      return
    end

    lines[1] = pending .. lines[1]
    pending = table.remove(lines)

    for _, line in ipairs(lines) do
      local ok, message = pcall(jsonrpc.decode, line)

      if not ok then
        send(jsonrpc.error(vim.NIL, -32700, 'Invalid JSON'))
      elseif type(message) ~= 'table' or message.jsonrpc ~= '2.0' then
        send(jsonrpc.error(vim.NIL, -32600, 'Invalid request'))
      else
        if jsonrpc.is_request(message) then requests[message.id] = true end

        server:receive(message)
      end
    end
  end,
})

while not eof do
  vim.wait(1000, function()
    return eof
  end)

  if not eof and server.alive and not server.alive() then
    for id in pairs(requests) do
      send(jsonrpc.error(id, -32603, 'Native agent editor connection closed'))
    end

    eof = true
  end
end

server:close()
