local schema = require('agent.schema')
local json = require('core.utils.json')
local render = require('agent.messages.render')

local xml = {}

local INDENT = '  '

local START_RANGES = {
  { 0x41, 0x5A },
  { 0x5F, 0x5F },
  { 0x61, 0x7A },
  { 0xC0, 0xD6 },
  { 0xD8, 0xF6 },
  { 0xF8, 0x2FF },
  { 0x370, 0x37D },
  { 0x37F, 0x1FFF },
  { 0x200C, 0x200D },
  { 0x2070, 0x218F },
  { 0x2C00, 0x2FEF },
  { 0x3001, 0xD7FF },
  { 0xF900, 0xFDCF },
  { 0xFDF0, 0xFFFD },
  { 0x10000, 0xEFFFF },
}

local REST_RANGES = { { 0x2D, 0x2E }, { 0x30, 0x39 }, { 0xB7, 0xB7 }, { 0x300, 0x36F }, { 0x203F, 0x2040 } }

function xml._is_in_ranges(code, ranges)
  for _, range in ipairs(ranges) do
    if code >= range[1] and code <= range[2] then return true end
  end

  return false
end

function xml._escape_text(text)
  return (text:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
end

function xml._escape_attribute(text)
  return (xml._escape_text(text):gsub('"', '&quot;'):gsub('\r', '&#13;'):gsub('\n', '&#10;'):gsub('\t', '&#09;'))
end

function xml._is_name(key)
  local first = true

  for character in key:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    local bytes = { character:byte(1, -1) }
    local code

    if #bytes == 1 then
      code = bytes[1]
    elseif #bytes == 2 then
      code = (bytes[1] % 32) * 64 + bytes[2] % 64
    elseif #bytes == 3 then
      code = (bytes[1] % 16) * 4096 + (bytes[2] % 64) * 64 + bytes[3] % 64
    else
      code = (bytes[1] % 8) * 262144 + (bytes[2] % 64) * 4096 + (bytes[3] % 64) * 64 + bytes[4] % 64
    end

    if not (xml._is_in_ranges(code, START_RANGES) or (not first and xml._is_in_ranges(code, REST_RANGES))) then
      return false
    end

    first = false
  end

  return not first
end

function xml._format_scalar(value)
  if value == nil or value == json.null then return 'null' end
  if value == true then return 'True' end
  if value == false then return 'False' end
  if type(value) == 'number' then return render.format_number(value) end
  if type(value) == 'string' then return value end

  return nil
end

function xml._build_element(tag, value, attributes)
  local node = { tag = tag, attributes = attributes, children = {} }
  local text = xml._format_scalar(value)

  if text then
    node.text = text
  elseif schema.is_array(value) then
    for _, item in ipairs(value) do
      node.children[#node.children + 1] = xml._build_element('item', item)
    end
  else
    for _, key in ipairs(render.sort_keys(value)) do
      if xml._is_name(key) then
        node.children[#node.children + 1] = xml._build_element(key, value[key])
      else
        node.children[#node.children + 1] = xml._build_element('item', value[key], { key = key })
      end
    end
  end

  return node
end

function xml._write(node, depth, out)
  local pad = string.rep(INDENT, depth)
  local open = pad .. '<' .. node.tag

  if node.attributes and node.attributes.key then
    open = open .. ' key="' .. xml._escape_attribute(node.attributes.key) .. '"'
  end

  if node.text and node.text ~= '' then
    out[#out + 1] = open .. '>' .. xml._escape_text(node.text) .. '</' .. node.tag .. '>'
  elseif #node.children == 0 then
    out[#out + 1] = open .. ' />'
  else
    out[#out + 1] = open .. '>'

    for _, child in ipairs(node.children) do
      xml._write(child, depth + 1, out)
    end

    out[#out + 1] = pad .. '</' .. node.tag .. '>'
  end
end

function xml.format(value, root_tag)
  local root = xml._build_element(root_tag or 'item', value)
  local out = {}

  if root_tag == nil and root.text == nil then
    for _, child in ipairs(root.children) do
      xml._write(child, 0, out)
    end
  else
    xml._write(root, 0, out)
  end

  return table.concat(out, '\n')
end

return xml
