local json = require('core.utils.json')
local core_str = require('core.utils.str')

local wire = {}

wire.CLIENT_META = { terminal_output = true, terminal_output_delta = true }

function wire._get_string(value)
  return type(value) == 'string' and value or nil
end

function wire._is_null(value)
  return value == json.null
end

function wire._decode_base64(data)
  if type(data) ~= 'string' then return nil end

  local ok, bytes = pcall(core_str.decode_base64, data)

  return ok and bytes or nil
end

function wire._patch_field(out, key, value, convert)
  if wire._is_null(value) then
    out[key] = false
  elseif value ~= nil then
    out[key] = convert(value)
  end
end

function wire._parse_exit(status)
  if type(status) ~= 'table' then return nil end

  return {
    code = type(status.exitCode) == 'number' and status.exitCode or nil,
    signal = wire._get_string(status.signal),
  }
end

function wire._parse_size(size)
  return type(size) == 'table' and type(size.cols) == 'number' and size.cols or nil
end

function wire._parse_output(output)
  return type(output) == 'table' and wire._decode_base64(output.data) or nil
end

local FROM_UPDATE = {
  terminal_update = function(update)
    local out = { id = update.terminalId }

    wire._patch_field(out, 'command', update.command, wire._get_string)
    wire._patch_field(out, 'cwd', update.cwd, wire._get_string)
    wire._patch_field(out, 'cols', update.size, wire._parse_size)
    wire._patch_field(out, 'output', update.output, wire._parse_output)
    wire._patch_field(out, 'exit', update.exitStatus, wire._parse_exit)

    return out
  end,

  terminal_output_chunk = function(update)
    local bytes = wire._decode_base64(update.data)

    return bytes and { id = update.terminalId, chunk = bytes } or nil
  end,
}

function wire.from_update(update)
  local convert = type(update) == 'table' and FROM_UPDATE[update.sessionUpdate]

  if not convert or not wire._get_string(update.terminalId) then return nil end

  return convert(update)
end

function wire.from_meta(meta)
  if type(meta) ~= 'table' then return {} end

  local out = {}
  local info, output, delta, exit =
    meta.terminal_info, meta.terminal_output, meta.terminal_output_delta, meta.terminal_exit

  if type(info) == 'table' and wire._get_string(info.terminal_id) then
    out[#out + 1] = { id = info.terminal_id, cwd = wire._get_string(info.cwd) }
  end

  if type(output) == 'table' and wire._get_string(output.terminal_id) and wire._get_string(output.data) then
    out[#out + 1] = { id = output.terminal_id, output = output.data }
  end

  if type(delta) == 'table' and wire._get_string(delta.terminal_id) and wire._get_string(delta.data) then
    out[#out + 1] = { id = delta.terminal_id, chunk = delta.data }
  end

  if type(exit) == 'table' and wire._get_string(exit.terminal_id) then
    out[#out + 1] = {
      id = exit.terminal_id,
      exit = {
        code = type(exit.exit_code) == 'number' and exit.exit_code or nil,
        signal = wire._get_string(exit.signal),
      },
    }
  end

  return out
end

function wire.references(content)
  local out = {}

  for _, item in ipairs(type(content) == 'table' and content or {}) do
    if type(item) == 'table' and item.type == 'terminal' and wire._get_string(item.terminalId) then
      out[#out + 1] = item.terminalId
    end
  end

  return out
end

return wire
