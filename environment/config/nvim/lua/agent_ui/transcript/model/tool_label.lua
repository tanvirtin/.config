local text = require('core.text')
local compact = require('compact')
local str = require('core.utils.str')
local json = require('core.utils.json')
local settings = require('agent_ui.settings.transcript')

local tool_label = {}

function tool_label.relative(path, dir)
  if type(path) ~= 'string' then return path end

  if dir and path == dir then return '.' end
  if dir and path:sub(1, #dir + 1) == dir .. '/' then return path:sub(#dir + 2) end

  return text.display_path(path)
end

local ARGUMENT_KEYS = {
  'command',
  'CommandLine',
  'cmd',
  'file_path',
  'filePath',
  'absolute_path',
  'path',
  'Path',
  'pattern',
  'query',
  'url',
  'description',
  'code',
  'bufnr',
}

local function argument_text(key, value, dir)
  if type(value) == 'table' then
    local parts = {}

    for _, part in ipairs(value) do
      parts[#parts + 1] = tostring(part)
    end

    value = table.concat(parts, ' ')
  end

  value = tostring(value)

  return key:lower():find('path') and tool_label.relative(value, dir) or value
end

tool_label.CATEGORY_NAMES = {
  execute = 'Shell',
  read = 'Read',
  edit = 'Edit',
  search = 'Search',
  fetch = 'Fetch',
  delete = 'Delete',
  move = 'Move',
}

local function title_name(state, argument)
  local title = state.title and str.trim(state.title)

  if not title or title == '' then return nil end
  if argument and argument:sub(1, #title) == title then return nil end

  return title:match('^(%S+)')
end

function tool_label.label(state, id, dir)
  local argument

  for _, key in ipairs(ARGUMENT_KEYS) do
    local value = state.input[key]

    if value ~= nil and value ~= json.null and value ~= '' then
      argument = argument_text(key, value, dir)
      break
    end
  end

  if not argument and state.locations and state.locations[1] then
    argument = tool_label.relative(state.locations[1].path, dir)
  end

  local raw = state.name or title_name(state, argument) or tool_label.CATEGORY_NAMES[state.category] or 'tool'
  local name = raw
  local server, tool = name:match('^mcp__(.-)__(.+)$')

  if server then name = server:gsub('_h%d+$', '') .. ':' .. tool end

  if not argument and state.title and state.title:find('%s') then
    argument = state.title:gsub('^' .. str.escape_pattern(raw) .. '%s*', '')
  end

  if not argument and not state.name and not state.title then argument = id end

  local argument_line

  if argument then
    argument_line = state.category == 'execute' and compact.raw(argument)
      or compact.line(argument, settings:get('argument_max'))
  end

  return { label = compact.line(name, 80), arguments = argument_line }
end

return tool_label
