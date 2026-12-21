local Timer = require('core.Timer')
local jsonrpc = require('acp.jsonrpc')
local console = require('core.console')
local object = require('core.utils.object')
local process = require('core.system.process')

local transport = {}

transport.CLOSE_TIMEOUT_MS = 1000
transport.MAX_FRAME_BYTES = 16 * 1024 * 1024
transport.STDERR_KEEP_BYTES = 8 * 1024
local TEXT_FRAME_MS = 16

local function text_content(message)
  if message.id ~= nil or message.method ~= 'session/update' then return nil end

  local params = message.params
  local update = type(params) == 'table' and params.update
  if type(update) ~= 'table' then return nil end
  if update.sessionUpdate ~= 'agent_message_chunk' and update.sessionUpdate ~= 'agent_thought_chunk' then return nil end

  local content = update.content
  if type(content) == 'table' and content.type == 'text' and type(content.text) == 'string' then return content end
end

local function same_fields(left, right, except)
  for key, value in pairs(left) do
    if key ~= except and not object.deep_equal(value, right[key]) then return false end
  end
  for key in pairs(right) do
    if key ~= except and left[key] == nil then return false end
  end
  return true
end

local function same_stream(left, right)
  return same_fields(left, right, 'params')
    and same_fields(left.params, right.params, 'update')
    and same_fields(left.params.update, right.params.update, 'content')
    and same_fields(left.params.update.content, right.params.update.content, 'text')
end

function transport.process(cmd, opts)
  opts = opts or {}

  local self = { stderr = {} }
  local pending, held, dropping = {}, 0, false
  local stderr_held = 0
  local on_message, on_close
  local messages, timer, scheduled = {}, nil, false

  local function drain()
    scheduled = false
    if timer then
      timer:close()
      timer = nil
    end

    local batch = messages
    messages = {}
    if not on_message then return end

    for _, entry in ipairs(batch) do
      if entry.parts then entry.content.text = table.concat(entry.parts) end
      local ok, err = pcall(on_message, entry.message)
      if not ok then console.warn('Agent: failed to deliver an ACP message: ' .. tostring(err)) end
    end
  end

  local function enqueue(message)
    local content = text_content(message)
    local last = messages[#messages]
    if content and last and last.parts and same_stream(last.message, message) then
      last.parts[#last.parts + 1] = content.text
    else
      messages[#messages + 1] = { message = message, content = content, parts = content and { content.text } }
    end

    if scheduled then return end
    if not content then
      scheduled = true
      Timer.schedule(drain)
    elseif not timer then
      local handle = Timer()
      timer = handle
      handle:after(TEXT_FRAME_MS, function()
        if timer == handle and not scheduled then drain() end
      end)
    end
  end

  local function consume(chunk)
    local from = 1

    while from <= #chunk do
      local newline = chunk:find('\n', from, true)
      local length = (newline or (#chunk + 1)) - from

      if not dropping and held + length > transport.MAX_FRAME_BYTES then
        console.debug.warn('Agent: dropped an agent frame that grew past ' .. transport.MAX_FRAME_BYTES .. ' bytes')
        pending, held, dropping = {}, 0, true
      end

      if not dropping and length > 0 then
        pending[#pending + 1] = chunk:sub(from, from + length - 1)
        held = held + length
      end

      if not newline then return end

      if held > 0 then
        local line = table.concat(pending)
        local ok, message = pcall(jsonrpc.decode, line)

        if ok and type(message) == 'table' then
          enqueue(message)
        else
          console.debug.warn('Agent: dropped a malformed agent frame: ' .. line:sub(1, 200))
        end
      end

      pending, held, dropping = {}, 0, false
      from = newline + 1
    end
  end

  local proc = process.system(cmd, {
    stdin = true,
    env = opts.env,
    cwd = opts.cwd,
    stdout = function(_, data)
      if data then consume(data) end
    end,
    stderr = function(_, data)
      if not data then return end

      self.stderr[#self.stderr + 1] = data
      stderr_held = stderr_held + #data

      if stderr_held > transport.STDERR_KEEP_BYTES * 2 then
        local tail = table.concat(self.stderr):sub(-transport.STDERR_KEEP_BYTES)

        self.stderr = { tail }
        stderr_held = #tail
      end
    end,
  }, function(out)
    Timer.schedule(function()
      drain()
      if on_close then on_close(out) end
    end)
  end)

  function self:send(message)
    proc:write(jsonrpc.encode(message) .. '\n')
  end

  function self:on_message(callback)
    on_message = callback
  end

  function self:on_close(callback)
    on_close = callback
  end

  function self:close()
    if self.closed then return end
    self.closed = true

    pcall(proc.write, proc, nil)
    pcall(proc.kill, proc, 15)
    local ok, result = pcall(proc.wait, proc, transport.CLOSE_TIMEOUT_MS)
    if ok and result then return end

    pcall(proc.kill, proc, 9)
    pcall(proc.wait, proc, transport.CLOSE_TIMEOUT_MS)
  end

  return self
end

return transport
