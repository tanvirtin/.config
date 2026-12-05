local Object = require('core.Object')
local pty = require('core.system.pty')

local Terminal = Object:extend()

Terminal.SLACK_BYTES = 8 * 1024

function Terminal:constructor(id, limit)
  return { id = id, output = '', limit = limit, truncated = false, waiters = {} }
end

local function boundary(text, drop)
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
    local drop = boundary(self.output, #self.output - self.limit)

    self.output = self.output:sub(drop + 1)
    self.truncated = true
  end
end

function Terminal:text()
  if self.limit ~= nil and self.limit >= 0 and #self.output > self.limit then
    local drop = boundary(self.output, #self.output - self.limit)

    return self.output:sub(drop + 1), true
  end

  return self.output, self.truncated
end

function Terminal:finish(code)
  if self.exit then return end

  self.exit = { exitCode = type(code) == 'number' and code >= 0 and code or nil, signal = nil }

  local waiters = self.waiters
  self.waiters = {}

  for _, waiter in ipairs(waiters) do
    waiter(self.exit)
  end
end

local Terminals = Object:extend()

function Terminals:constructor()
  return { by_id = {}, next_id = 0 }
end

function Terminals:_get(id)
  local terminal = self.by_id[id]

  if not terminal then error('unknown terminal: ' .. tostring(id), 0) end

  return terminal
end

function Terminals:create(params)
  if type(params.command) ~= 'string' or params.command == '' then error('a command is required', 0) end

  self.next_id = self.next_id + 1

  local id = 'term-' .. self.next_id
  local terminal = Terminal(id, params.outputByteLimit)
  local env = {}

  self.by_id[id] = terminal

  for _, variable in ipairs(type(params.env) == 'table' and params.env or {}) do
    if type(variable) == 'table' and type(variable.name) == 'string' then
      env[variable.name] = type(variable.value) == 'string' and variable.value or ''
    end
  end

  local command = vim.list_extend({ params.command }, type(params.args) == 'table' and params.args or {})
  local job, why = pty.start(command, {
    cwd = params.cwd,
    env = next(env) and env or nil,
    on_output = function(chunk)
      terminal:append(chunk)
    end,
    on_exit = function(code)
      terminal:finish(code)
    end,
  })

  if not job then
    self.by_id[id] = nil
    error(why, 0)
  end

  terminal.job = job

  return id
end

function Terminals:output(id)
  local terminal = self:_get(id)
  local text, truncated = terminal:text()

  return { output = text, truncated = truncated, exitStatus = terminal.exit }
end

function Terminals:wait(id)
  local terminal = self:_get(id)

  if terminal.exit then return { exitCode = terminal.exit.exitCode, signal = terminal.exit.signal } end

  local waiter = { done = false, callbacks = {} }

  function waiter:on_complete(callback)
    if self.done then
      callback(nil, self.result)
    else
      self.callbacks[#self.callbacks + 1] = callback
    end
  end

  function waiter:_finish(result)
    if self.done then return end

    self.done = true
    self.result = result

    local callbacks = self.callbacks
    self.callbacks = {}

    for _, callback in ipairs(callbacks) do
      callback(nil, result)
    end
  end

  function waiter:cancel()
    self:_finish(vim.empty_dict())
  end

  terminal.waiters[#terminal.waiters + 1] = function(status)
    waiter:_finish(status)
  end

  return waiter
end

function Terminals:kill(id)
  local terminal = self:_get(id)

  if terminal.job and not terminal.exit then pty.kill(terminal.job) end

  return vim.empty_dict()
end

function Terminals:release(id)
  local terminal = self:_get(id)

  if not terminal.exit then terminal:finish(nil) end
  if terminal.job then pty.kill(terminal.job) end

  self.by_id[id] = nil

  return vim.empty_dict()
end

function Terminals:close()
  for _, terminal in pairs(self.by_id) do
    if terminal.job and not terminal.exit then pty.kill(terminal.job) end
  end

  self.by_id = {}
end

return Terminals
