local Timer = require('core.Timer')
local Object = require('core.Object')
local str = require('core.utils.str')
local object = require('core.utils.object')
local process = require('core.system.process')
local suspend = require('agent.suspend')

---@class agent.providers.Transport : core.Object
---@field process table
---@field curl string
local Transport = Object:extend()

Transport.FLAGS = { 'silent', 'show-error', 'no-buffer' }
Transport.DEFAULT_CONNECT_TIMEOUT = 10

function Transport:constructor(options)
  options = options or {}

  return { process = options.process or process, curl = options.curl or 'curl' }
end

function Transport:_quote_config_value(value)
  local text = tostring(value)
  if text:find('[\r\n%z]') then error('curl config value cannot contain control characters', 0) end

  return '"' .. text:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

function Transport:_read_header_lines(path)
  local fd = io.open(path, 'rb')

  if not fd then return nil end

  local text = fd:read('*a')

  fd:close()

  return str.split(text or '', '\n', { plain = true })
end

function Transport:_write_temp_file(path, lines)
  local fd, open_err = io.open(path, 'wb')

  if not fd then error('failed to open temporary file: ' .. tostring(open_err), 0) end

  for _, line in ipairs(lines) do
    local wrote, write_err = fd:write(line, '\n')
    if not wrote then
      fd:close()
      error('failed to write temporary file: ' .. tostring(write_err), 0)
    end
  end

  local closed, close_err = fd:close()
  if not closed then error('failed to close temporary file: ' .. tostring(close_err), 0) end
end

function Transport:build_config(request, body_path, headers_path)
  local lines = {
    'url = ' .. self:_quote_config_value(request.url),
    'dump-header = ' .. self:_quote_config_value(headers_path),
  }

  if request.body ~= nil then lines[#lines + 1] = 'data-binary = ' .. self:_quote_config_value('@' .. body_path) end

  local connect_timeout = request.connect_timeout
  if connect_timeout == nil then connect_timeout = Transport.DEFAULT_CONNECT_TIMEOUT end
  if type(connect_timeout) == 'number' and connect_timeout > 0 then
    lines[#lines + 1] = 'connect-timeout = ' .. tostring(connect_timeout)
  end

  if type(request.max_time) == 'number' and request.max_time > 0 then
    lines[#lines + 1] = 'max-time = ' .. tostring(request.max_time)
  end

  for _, flag in ipairs(Transport.FLAGS) do
    lines[#lines + 1] = flag
  end

  local names = object.keys(request.headers or {})

  table.sort(names)

  for _, name in ipairs(names) do
    lines[#lines + 1] = 'header = ' .. self:_quote_config_value(name .. ': ' .. request.headers[name])
  end

  return table.concat(lines, '\n')
end

function Transport:parse_status(lines)
  local status

  for _, line in ipairs(lines or {}) do
    local code = line:match('^HTTP/[%d%.]+%s+(%d%d%d)')

    if code then status = tonumber(code) end
  end

  return status
end

function Transport:parse_headers(lines)
  local headers = {}
  for _, line in ipairs(lines or {}) do
    if line:match('^HTTP/') then
      headers = {}
    else
      local name, value = line:match('^([^:]+):%s*(.-)%s*$')
      if name then headers[name:lower()] = value end
    end
  end
  return headers
end

function Transport:split_lines(buffer, chunk)
  local text = buffer .. chunk
  local lines, start = {}, 1

  while true do
    local newline = text:find('\n', start, true)

    if not newline then break end

    lines[#lines + 1] = text:sub(start, newline - 1):gsub('\r$', '')
    start = newline + 1
  end

  return { remainder = text:sub(start), lines = lines }
end

function Transport:parse_data(line)
  local payload = line:match('^data:%s?(.*)$')

  if payload == nil or payload == '' or payload == '[DONE]' then return nil end

  return payload
end

function Transport:_remove_temp_files(paths)
  for index = 1, #paths do
    local path = paths[index]
    if path then
      paths[index] = nil
      os.remove(path)
    end
  end
end

function Transport:_run_curl(config_path, consume, stderr, cleanup)
  local code
  local failure = suspend.wait(function(done)
    local pending = {}
    local on_close, consumer_error, scheduled, exited, finished, job
    local function drain()
      scheduled = false
      if finished then return end
      if exited then code = exited.code end

      if on_close then
        if exited then
          if cleanup then cleanup() end
          on_close()
        end
        return
      end

      local data = table.concat(pending)
      pending = {}
      if not consumer_error then
        local consumed, failure = pcall(consume, data)
        if not consumed then
          consumer_error = true
          if not exited then job:kill(15) end
          finished = true
          return done(failure)
        end
      end
      if exited then
        finished = true
        done()
      end
    end

    local function queue_drain()
      if scheduled then return end
      scheduled = true
      Timer.schedule(drain)
    end

    job = self.process.system({ self.curl, '--config', config_path }, {
      stdout = function(_, data)
        if not data or data == '' or on_close or consumer_error then return end
        pending[#pending + 1] = data
        queue_drain()
      end,
      stderr = function(_, data)
        if data then stderr[#stderr + 1] = data end
      end,
    }, function(result)
      exited = result
      queue_drain()
    end)

    return {
      close = function(_, closed)
        if finished then return closed() end
        if exited then
          consumer_error = true
          if cleanup then cleanup() end
          return closed()
        end

        on_close = closed
        job:kill(15)
      end,
    }
  end)
  if failure ~= nil then error(failure, 0) end

  return code
end

function Transport:stream(request, on_line)
  local body_path, headers_path, config_path = os.tmpname(), os.tmpname(), os.tmpname()
  local stderr, raw, buffer, code = {}, {}, '', nil
  local done_marker = false

  local function consume_line(line)
    if done_marker then return end
    if line:match('^data:%s*%[DONE%]%s*$') then
      done_marker = true
      return
    end

    local payload = self:parse_data(line)
    if payload and on_line then on_line(payload) end
  end

  local function consume(data)
    if data == nil or data == '' then return end

    raw[#raw + 1] = data
    local remainder_result = self:split_lines(buffer, data)
    local rest, lines = remainder_result.remainder, remainder_result.lines

    buffer = rest

    for _, line in ipairs(lines) do
      consume_line(line)
    end
  end

  local temp_files = { body_path, headers_path, config_path }
  local ok, err = pcall(function()
    if request.body ~= nil then self:_write_temp_file(body_path, { request.body }) end
    self:_write_temp_file(config_path, { self:build_config(request, body_path, headers_path) })
    code = self:_run_curl(config_path, consume, stderr, function()
      self:_remove_temp_files(temp_files)
    end)
    consume_line(buffer:gsub('\r$', ''))
  end)

  local response_headers = ok and self:_read_header_lines(headers_path) or nil

  self:_remove_temp_files(temp_files)

  if not ok then error(err, 0) end

  return {
    status = self:parse_status(response_headers),
    headers = self:parse_headers(response_headers),
    code = code,
    done_marker = done_marker,
    body = table.concat(raw),
    stderr = table.concat(stderr),
  }
end

return Transport
