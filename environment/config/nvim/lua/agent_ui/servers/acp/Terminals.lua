local Object = require('core.Object')
local pty = require('core.system.pty')
local async = require('agent_ui.async')
local json = require('core.utils.json')
local list = require('core.utils.list')

local Terminal = Object:extend()

Terminal.SLACK_BYTES = 8 * 1024

function Terminal:constructor(id, limit, session_id)
  return {
    id = id,
    session_id = session_id,
    tool_call_id = nil,
    output = '',
    limit = limit,
    truncated = false,
    waiters = {},
  }
end

function Terminal:_find_boundary(text, drop)
  while drop < #text do
    local byte = text:byte(drop + 1)

    if not byte or byte < 0x80 or byte >= 0xC0 then break end

    drop = drop + 1
  end

  return drop
end

function Terminal:append(chunk)
  if chunk == '' then return end

  self.output = self.output .. chunk

  if self.limit ~= nil and self.limit >= 0 and #self.output > self.limit + Terminal.SLACK_BYTES then
    local drop = self:_find_boundary(self.output, #self.output - self.limit)

    self.output = self.output:sub(drop + 1)
    self.truncated = true
  end
end

function Terminal:text()
  if self.limit ~= nil and self.limit >= 0 and #self.output > self.limit then
    local drop = self:_find_boundary(self.output, #self.output - self.limit)

    return { text = self.output:sub(drop + 1), truncated = true }
  end

  return { text = self.output, truncated = self.truncated }
end

function Terminal:finish(code)
  if self.exit then return false end

  self.exit = { exitCode = type(code) == 'number' and code >= 0 and code or nil, signal = nil }

  local waiters = self.waiters
  self.waiters = {}

  for _, waiter in ipairs(waiters) do
    waiter:set_result(self.exit)
  end

  return true
end

local Terminals = Object:extend()

function Terminals._join_command(params)
  return table.concat(list.extend({ params.command }, type(params.args) == 'table' and params.args or {}), ' ')
end

function Terminals:constructor()
  return { by_id = {}, next_id = 0 }
end

function Terminals:_get(id)
  local terminal = self.by_id[id]

  if not terminal then error('unknown terminal: ' .. tostring(id), 0) end

  return terminal
end

function Terminals:create(params, notify, session_id)
  if type(params.command) ~= 'string' or params.command == '' then error('a command is required', 0) end

  self.next_id = self.next_id + 1

  local id = 'term-' .. self.next_id
  local terminal = Terminal(id, params.outputByteLimit, session_id)
  local env = {}

  terminal.command = Terminals._join_command(params)
  terminal.cwd = params.cwd
  terminal.notify = notify

  self.by_id[id] = terminal

  for _, variable in ipairs(type(params.env) == 'table' and params.env or {}) do
    if type(variable) == 'table' and type(variable.name) == 'string' then
      env[variable.name] = type(variable.value) == 'string' and variable.value or ''
    end
  end

  local command = list.extend({ params.command }, type(params.args) == 'table' and params.args or {})
  local job, why = pty.start(command, {
    cwd = params.cwd,
    env = next(env) and env or nil,
    clear_env = params.clearEnv,
    on_output = function(chunk)
      terminal:append(chunk)
      if terminal.notify then pcall(terminal.notify, id, { chunk = chunk }) end
    end,
    on_exit = function(code)
      local finished = terminal:finish(code)

      if finished and terminal.notify then
        local callback = terminal.notify

        terminal.notify = nil
        pcall(callback, id, { exit = { code = terminal.exit.exitCode, signal = terminal.exit.signal } })
      end
    end,
  })

  if not job then
    self.by_id[id] = nil
    error(why, 0)
  end

  terminal.job = job

  return id
end

function Terminals:bind_tool(id, tool_call_id)
  local terminal = self.by_id[id]
  if terminal then terminal.tool_call_id = tool_call_id end
end

function Terminals:get_tool_call_id(id)
  local terminal = self.by_id[id]
  return terminal and terminal.tool_call_id or nil
end

function Terminals:info(id)
  local terminal = self.by_id[id]

  if not terminal then return nil end

  return { id = id, command = terminal.command, cwd = terminal.cwd }
end

function Terminals:snapshot(id)
  local terminal = self.by_id[id]

  if not terminal then return nil end

  local text = terminal:text().text

  return {
    id = id,
    command = terminal.command,
    cwd = terminal.cwd,
    output = text,
    exit = terminal.exit and { code = terminal.exit.exitCode, signal = terminal.exit.signal } or nil,
  }
end

function Terminals:output(id)
  local terminal = self:_get(id)
  local formatted = terminal:text()
  local text, truncated = formatted.text, formatted.truncated

  return { output = text, truncated = truncated, exitStatus = terminal.exit }
end

function Terminals:wait(id)
  local terminal = self:_get(id)

  if terminal.exit then return { exitCode = terminal.exit.exitCode, signal = terminal.exit.signal } end

  local waiter = async.Future.new()

  function waiter.cancel()
    waiter:set_result(json.empty_object())
  end

  terminal.waiters[#terminal.waiters + 1] = waiter

  return waiter
end

function Terminals:kill(id)
  local terminal = self:_get(id)

  if terminal.job and not terminal.exit then pty.kill(terminal.job) end

  return json.empty_object()
end

function Terminals:release(id)
  local terminal = self:_get(id)

  terminal.notify = nil

  if not terminal.exit then terminal:finish(nil) end
  if terminal.job then pty.kill(terminal.job) end

  self.by_id[id] = nil

  return json.empty_object()
end

function Terminals:release_for_session(session_id)
  if not session_id then return end

  local ids = {}
  for id, terminal in pairs(self.by_id) do
    if terminal.session_id == session_id then ids[#ids + 1] = id end
  end

  for _, id in ipairs(ids) do
    pcall(self.release, self, id)
  end
end

function Terminals:close()
  for _, terminal in pairs(self.by_id) do
    terminal.notify = nil
    if not terminal.exit then terminal:finish(nil) end
    if terminal.job then pty.kill(terminal.job) end
  end

  self.by_id = {}
end

return Terminals
