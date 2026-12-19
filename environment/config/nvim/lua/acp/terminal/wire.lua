local json = require('core.utils.json')
local core_str = require('core.utils.str')

local wire = {}

wire.CLIENT_META = { terminal_output = true, terminal_output_delta = true }

local function str(value)
  return type(value) == 'string' and value or nil
end

local function null(value)
  return value == json.null
end

local function decode(data)
  if type(data) ~= 'string' then return nil end

  local ok, bytes = pcall(core_str.decode_base64, data)

  return ok and bytes or nil
end

local function patch(out, key, value, convert)
  if null(value) then
    out[key] = false
  elseif value ~= nil then
    out[key] = convert(value)
  end
end

local function exit_of(status)
  if type(status) ~= 'table' then return nil end

  return {
    code = type(status.exitCode) == 'number' and status.exitCode or nil,
    signal = str(status.signal),
  }
end

local function size_of(size)
  return type(size) == 'table' and type(size.cols) == 'number' and size.cols or nil
end

local function output_of(output)
  return type(output) == 'table' and decode(output.data) or nil
end

local FROM_UPDATE = {
  terminal_update = function(update)
    local out = { id = update.terminalId }

    patch(out, 'command', update.command, str)
    patch(out, 'cwd', update.cwd, str)
    patch(out, 'cols', update.size, size_of)
    patch(out, 'output', update.output, output_of)
    patch(out, 'exit', update.exitStatus, exit_of)

    return out
  end,

  terminal_output_chunk = function(update)
    local bytes = decode(update.data)

    return bytes and { id = update.terminalId, chunk = bytes } or nil
  end,
}

function wire.from_update(update)
  local convert = type(update) == 'table' and FROM_UPDATE[update.sessionUpdate]

  if not convert or not str(update.terminalId) then return nil end

  return convert(update)
end

function wire.from_meta(meta)
  if type(meta) ~= 'table' then return {} end

  local out = {}
  local info, output, delta, exit =
    meta.terminal_info, meta.terminal_output, meta.terminal_output_delta, meta.terminal_exit

  if type(info) == 'table' and str(info.terminal_id) then
    out[#out + 1] = { id = info.terminal_id, cwd = str(info.cwd) }
  end

  if type(output) == 'table' and str(output.terminal_id) and str(output.data) then
    out[#out + 1] = { id = output.terminal_id, output = output.data }
  end

  if type(delta) == 'table' and str(delta.terminal_id) and str(delta.data) then
    out[#out + 1] = { id = delta.terminal_id, chunk = delta.data }
  end

  if type(exit) == 'table' and str(exit.terminal_id) then
    out[#out + 1] = {
      id = exit.terminal_id,
      exit = { code = type(exit.exit_code) == 'number' and exit.exit_code or nil, signal = str(exit.signal) },
    }
  end

  return out
end

function wire.references(content)
  local out = {}

  for _, item in ipairs(type(content) == 'table' and content or {}) do
    if type(item) == 'table' and item.type == 'terminal' and str(item.terminalId) then
      out[#out + 1] = item.terminalId
    end
  end

  return out
end

return wire
