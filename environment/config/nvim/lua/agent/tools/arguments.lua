local json = require('core.utils.json')
local JsonScanner = require('agent.schema.JsonScanner')

local arguments = {}

arguments.find_syntax_error = JsonScanner.find_syntax_error

function arguments.decode(raw)
  if type(raw) == 'table' then return raw, nil end

  local text = (raw == nil or raw == '') and '{}' or raw
  local message = arguments.find_syntax_error(text)

  if message then return nil, { type = 'json_invalid', loc = {}, msg = message, input = text } end

  local value = json.decode(text)

  if type(value) ~= 'table' or value == json.null or (value[1] ~= nil) then
    return nil, { type = 'dict_type', loc = {}, msg = 'Input should be a valid dictionary', input = value }
  end

  return value, nil
end

return arguments
