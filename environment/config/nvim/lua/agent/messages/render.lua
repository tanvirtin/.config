local schema = require('agent.schema')
local str = require('core.utils.str')
local json = require('core.utils.json')

local render = {}

local NIL = json.null

function render.sort_keys(object)
  local keys = {}

  for key in pairs(object) do
    keys[#keys + 1] = key
  end

  table.sort(keys)

  return keys
end

function render.format_number(value)
  if value % 1 == 0 and math.abs(value) < 1e16 then return string.format('%d', value) end

  for precision = 1, 17 do
    local text = string.format('%.' .. precision .. 'g', value)

    if tonumber(text) == value then return text end
  end

  return string.format('%.17g', value)
end

function render._encode(value, out)
  local kind = type(value)

  if value == nil or value == NIL then
    out[#out + 1] = 'null'
  elseif kind == 'boolean' then
    out[#out + 1] = tostring(value)
  elseif kind == 'number' then
    out[#out + 1] = (render.format_number(value):gsub('e%+', 'e'):gsub('e(%-?)0+(%d)', 'e%1%2'))
  elseif kind == 'string' then
    out[#out + 1] = json.encode(str.clean_utf8(value))
  elseif schema.is_array(value) then
    out[#out + 1] = '['

    for index, item in ipairs(value) do
      if index > 1 then out[#out + 1] = ',' end

      render._encode(item, out)
    end

    out[#out + 1] = ']'
  else
    out[#out + 1] = '{'

    for index, key in ipairs(render.sort_keys(value)) do
      if index > 1 then out[#out + 1] = ',' end

      out[#out + 1] = json.encode(key) .. ':'
      render._encode(value[key], out)
    end

    out[#out + 1] = '}'
  end
end

function render.format_json(value)
  local out = {}

  render._encode(value, out)

  return table.concat(out)
end

return render
