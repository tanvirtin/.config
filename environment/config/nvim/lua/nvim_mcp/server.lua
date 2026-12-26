local schema = require('core.schema')
local object = require('core.utils.object')
local json = require('core.utils.json')

local server = {}

local PROTOCOL_VERSION = '2025-06-18'
local SERVER_INFO = { name = 'nvim-mcp', version = '0.2.0' }

local METHOD_NOT_FOUND = -32601
local INVALID_PARAMS = -32602

server.INSTRUCTIONS = table.concat({
  'These tools drive the Neovim editor the user is working in.',
  'They take a path (or bufnr; omit both for the focused buffer) and 1-based, inclusive lines.',
  'Read and edit through buffer_read and buffer_edit rather than the file on disk: buffers can hold unsaved changes.',
  'Edits stay unsaved, so save with buffer_save before a command that reads files from disk.',
}, ' ')

local function text_result(value, is_error)
  if value == nil then value = json.null end

  local text = type(value) == 'string' and value or json.encode(value)

  return { content = { { type = 'text', text = text } }, isError = is_error == true }
end

function server.error_text(err)
  local text = tostring(err)

  text = text:gsub('\n%s*stack traceback:.*$', '')
  text = text:gsub('^Error executing lua:?%s*', ''):gsub('^Lua:%s*', '')

  return (text:gsub('%s+$', ''))
end

local SCHEMA_KEYS = { properties = true, additionalProperties = true, items = true }

local function fix_objects(node)
  if type(node) ~= 'table' then return node end

  for key, value in pairs(node) do
    if SCHEMA_KEYS[key] and type(value) == 'table' and next(value) == nil then
      node[key] = json.empty_object()
    else
      fix_objects(value)
    end
  end

  return node
end

function server.encode(message)
  return json.encode(message)
end

local function annotations(entry)
  if entry.risk == 'read' then return { readOnlyHint = true, openWorldHint = false } end

  local destructive = entry.risk == 'exec'
    or entry.risk == 'destructive'
    or entry.destructive_hint == true
    or entry.always_ask == true

  return { readOnlyHint = false, destructiveHint = destructive, openWorldHint = false }
end

function server.tool_definition(entry)
  return {
    name = entry.name,
    description = entry.summary,
    inputSchema = fix_objects(schema.json_schema(schema.model(entry.params))),
    annotations = annotations(entry),
    _meta = {
      tier = entry.risk,
      ['anthropic/maxResultSizeChars'] = entry.max_result_chars,
      ['anthropic/alwaysLoad'] = entry.always_load,
    },
  }
end

server.RETRY = '_retry_ms'
server.RETRY_TOOL = '_retry_tool'
server.RETRY_ARGS = '_retry_args'
server.MAX_WAIT_MS = 600000

local function retry_of(value)
  local ms = type(value) == 'table' and value[server.RETRY]

  return type(ms) == 'number' and ms > 0 and ms or nil
end

function server._resolve_handoff(entry)
  return type(entry) == 'table' and type(entry.handoffs) == 'table' and entry.handoffs or nil
end

function server._call_tool(by_name, call_editor, now, max_wait, sleep, name, arguments)
  local entry = by_name[name]

  if not entry then return text_result('unknown tool: ' .. tostring(name), true) end

  local started = now()

  while true do
    local elapsed = now() - started
    local ok, value = pcall(call_editor, name, arguments, elapsed)

    if not ok then return text_result(server.error_text(value), true) end

    local retry = retry_of(value)

    if not retry then return text_result(value, false) end
    if elapsed >= max_wait then return text_result(string.format('%s timed out after %d ms', name, max_wait), true) end

    local allowed_handoff = server._resolve_handoff(entry)
    local next_tool = value[server.RETRY_TOOL]
    local next_args = value[server.RETRY_ARGS]
    if allowed_handoff and type(next_tool) == 'string' and allowed_handoff[next_tool] and by_name[next_tool] then
      name = next_tool
      entry = by_name[next_tool]
      if type(next_args) == 'table' then arguments = next_args end
    end

    sleep(retry)
  end
end

function server._handle_message(handlers, message)
  if type(message) ~= 'table' or message.method == nil then return nil end
  if type(message.method) ~= 'string' then
    return {
      jsonrpc = '2.0',
      id = message.id,
      error = { code = -32600, message = 'invalid request: method must be a string' },
    }
  end
  if message.method:sub(1, 14) == 'notifications/' then return nil end

  local handler = handlers[message.method]
  local reply = { jsonrpc = '2.0', id = message.id }

  if not handler then
    reply.error = { code = METHOD_NOT_FOUND, message = 'unknown method: ' .. message.method }
    return reply
  end

  local ok, value = pcall(handler, message.params)

  if ok then
    reply.result = value
  else
    reply.error = { code = INVALID_PARAMS, message = tostring(value) }
  end

  return reply
end

function server.new(entries, call_editor, opts)
  opts = opts or {}

  local now = opts.now or vim.uv.now
  local max_wait = opts.max_wait_ms or server.MAX_WAIT_MS
  local sleep = opts.sleep or function(ms)
    vim.wait(ms)
  end
  local by_name = {}

  for _, entry in ipairs(entries) do
    by_name[entry.name] = entry
  end

  local handlers = {
    initialize = function(params)
      return {
        protocolVersion = (params and params.protocolVersion) or PROTOCOL_VERSION,
        capabilities = { tools = { listChanged = false } },
        serverInfo = SERVER_INFO,
        instructions = server.INSTRUCTIONS,
      }
    end,

    ping = function()
      return json.empty_object()
    end,

    ['tools/list'] = function()
      return { tools = object.map(server.tool_definition, entries) }
    end,

    ['tools/call'] = function(params)
      params = params or {}

      return server._call_tool(by_name, call_editor, now, max_wait, sleep, params.name, params.arguments or {})
    end,
  }

  return {
    handle = function(_, message)
      return server._handle_message(handlers, message)
    end,
  }
end

function server.connect(addr)
  local chan = vim.fn.sockconnect('pipe', addr, { rpc = true })

  if chan == 0 then error('cannot connect to editor at ' .. tostring(addr)) end

  local editor = vim.rpcrequest(chan, 'nvim_exec_lua', 'return require(\'nvim_mcp.tools\').definitions()', {})
  local caller = vim.env.AGENT_SESSION or ''

  return {
    editor = editor,
    call = function(name, args, waited)
      if next(args) == nil then args = json.empty_object() end

      return vim.rpcrequest(
        chan,
        'nvim_exec_lua',
        'return require(\'nvim_mcp.tools\').run(...)',
        { name, args, caller, waited or 0 }
      )
    end,
  }
end

function server.main(addr)
  if not addr or addr == '' then error('usage: run.lua <editor-socket-address>') end

  local connection = server.connect(addr)
  local protocol = server.new(connection.editor, connection.call)

  for line in io.lines() do
    local ok, message = pcall(json.decode, line)
    local reply = ok and protocol:handle(message)

    if reply then
      io.stdout:write(server.encode(reply), '\n')
      io.stdout:flush()
    end
  end
end

return server
