local fs = require('core.system.fs')
local str = require('core.utils.str')
local json = require('core.utils.json')

local agent_log = {}

agent_log.INPUT_MAX = 300

function agent_log.launch(output)
  if type(output) ~= 'string' then return nil end

  local id = output:match('agentId:%s*([%w_%-%.]+)')
  local path = output:match('output_file:%s*([^\r\n]-%.output)')

  if not id or not path or path:sub(1, 1) ~= '/' then return nil end

  return { id = id, path = path }
end

function agent_log.resumed(output)
  if type(output) ~= 'string' then return nil end

  return output:match('resumedAgentId\\?"%s*:%s*\\?"([%w_%-%.]+)')
end

function agent_log.sibling(path, id)
  return fs.joinpath(fs.dirname(path), id .. '.output')
end

local function scalar_input(input)
  local out = {}

  if type(input) ~= 'table' then return out end

  for key, value in pairs(input) do
    local kind = type(value)

    if type(key) == 'string' and (kind == 'string' or kind == 'number' or kind == 'boolean') then
      out[key] = kind == 'string' and value:sub(1, agent_log.INPUT_MAX) or value
    end
  end

  return out
end

local function result_text(content)
  if type(content) == 'string' then return content end
  if type(content) ~= 'table' then return '' end

  local parts = {}

  for _, block in ipairs(content) do
    if type(block) == 'table' and type(block.text) == 'string' then parts[#parts + 1] = block.text end
  end

  return table.concat(parts, '\n')
end

local function item_of(block)
  if type(block) ~= 'table' then return nil end

  if block.type == 'text' and type(block.text) == 'string' then
    local text = str.trim(block.text)

    return text ~= '' and { kind = 'text', text = text } or nil
  end

  if block.type == 'tool_use' and type(block.id) == 'string' and type(block.name) == 'string' then
    return { kind = 'tool_use', id = block.id, name = block.name, input = scalar_input(block.input) }
  end

  if block.type == 'tool_result' and type(block.tool_use_id) == 'string' then
    return {
      kind = 'tool_result',
      id = block.tool_use_id,
      text = result_text(block.content),
      failed = block.is_error == true,
    }
  end

  return nil
end

function agent_log.parse(line)
  local ok, entry = pcall(json.decode, line, { luanil = { object = true, array = true } })

  if not ok or type(entry) ~= 'table' then return nil end
  if entry.type ~= 'user' and entry.type ~= 'assistant' then return nil end
  if type(entry.message) ~= 'table' then return nil end

  local role = entry.message.role or entry.type
  local content = entry.message.content
  local items = {}

  if type(content) == 'string' then
    items[1] = { kind = 'text', text = str.trim(content) }
  elseif type(content) == 'table' then
    for _, block in ipairs(content) do
      items[#items + 1] = item_of(block)
    end
  end

  return { role = role, items = items }
end

function agent_log.split(buffer, chunk)
  local data = buffer .. chunk
  local lines = {}
  local from = 1

  while true do
    local stop = data:find('\n', from, true)

    if not stop then break end

    lines[#lines + 1] = data:sub(from, stop - 1)
    from = stop + 1
  end

  return { lines = lines, remainder = data:sub(from) }
end

return agent_log
