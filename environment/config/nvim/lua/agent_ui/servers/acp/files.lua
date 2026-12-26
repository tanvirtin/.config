local fs = require('core.system.fs')
local str = require('core.utils.str')
local json = require('core.utils.json')
local buffers = require('core.editor.buffers')

local files = {}

local function fail(message)
  error(message, 0)
end

local function check(path)
  if type(path) ~= 'string' or path == '' then fail('a path is required') end

  if path:sub(1, 1) ~= '/' and not path:match('^%a:[/\\]') then fail('the path must be absolute: ' .. path) end
end

local function real(path)
  local resolved = fs.realpath(path)

  if resolved then return resolved end

  local parent = fs.realpath(fs.dirname(path))

  if parent then return fs.joinpath(parent, fs.basename(path)) end
end

local function confine(dir, path)
  if not dir then return end

  local root = fs.realpath(dir)
  local target = real(path)

  if not root or not target then fail('outside the project: ' .. path) end

  local prefix = root:sub(-1) == '/' and root or root .. '/'

  if target ~= root and target:sub(1, #prefix) ~= prefix then fail('outside the project: ' .. path) end
end

local function buffer_text(buffer)
  local lines = buffer:get_lines()

  if #lines == 1 and lines[1] == '' then return '' end

  return table.concat(lines, '\n') .. (buffer:get_option('eol') and '\n' or '')
end

local function disk_text(path)
  local handle, why = io.open(path, 'rb')

  if not handle then fail('cannot read ' .. path .. ': ' .. tostring(why)) end

  local text = handle:read('*a')

  handle:close()

  return text or ''
end

local function slice(text, line, limit)
  if line == nil and limit == nil then return text end

  local lines = str.split(text, '\n', { plain = true })

  if #lines > 0 and lines[#lines] == '' then table.remove(lines) end

  local first = math.max(line or 1, 1)
  local last = limit and math.min(first + limit - 1, #lines) or #lines
  local out = {}

  for i = first, last do
    out[#out + 1] = lines[i]
  end

  return table.concat(out, '\n')
end

local function lines_of(text)
  if text == '' then return { lines = { '' }, eol = false } end

  local eol = text:sub(-1) == '\n'

  return { lines = str.split(eol and text:sub(1, -2) or text, '\n', { plain = true }), eol = eol }
end

local function write_disk(path, text)
  local handle, why = io.open(path, 'wb')

  if not handle then fail('cannot write ' .. path .. ': ' .. tostring(why)) end

  handle:write(text)
  handle:close()
end

function files.read(params, dir)
  check(params.path)
  confine(dir, params.path)

  local buffer = buffers.find(params.path)
  local text

  if buffer and buffer:is_loaded() then
    text = buffer_text(buffer)
  elseif fs.exists(params.path) then
    text = disk_text(params.path)
  else
    fail('no such file: ' .. params.path)
  end

  return { content = slice(text, params.line, params.limit) }
end

function files.write(params, dir)
  check(params.path)
  confine(dir, params.path)

  if type(params.content) ~= 'string' then fail('content must be a string') end

  local buffer = buffers.find(params.path)

  if buffer and buffer:is_loaded() then
    local rendered = lines_of(params.content)
    local lines, eol = rendered.lines, rendered.eol

    buffer:break_undo()
    buffer:replace_lines(0, -1, lines)
    buffer:set_option('eol', eol)
    buffer:save()
  else
    local parent = fs.dirname(params.path)

    if not fs.is_dir(parent) then fail('no such directory: ' .. parent) end

    write_disk(params.path, params.content)
  end

  return json.empty_object()
end

return files
