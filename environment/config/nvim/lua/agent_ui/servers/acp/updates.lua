local fs = require('core.system.fs')
local fences = require('core.fences')
local wire = require('acp.terminal.wire')
local core_str = require('core.utils.str')
local object = require('core.utils.object')
local core_json = require('core.utils.json')
local types = require('agent_ui.types.events')
local acp_config = require('agent_ui.servers.acp.config')

local events = setmetatable({}, { __index = types })

local K = types.KIND

local function str(value)
  return type(value) == 'string' and value or nil
end

local function num(value)
  return type(value) == 'number' and value or nil
end

local function diffs(content)
  local out = {}

  for _, item in ipairs(type(content) == 'table' and content or {}) do
    if type(item) == 'table' and item.type == 'diff' then
      out[#out + 1] = { path = str(item.path), old = str(item.oldText) or '', new = str(item.newText) or '' }
    end
  end

  return out
end

local function input_diffs(input)
  if type(input) ~= 'table' then return {} end

  local path = str(input.file_path) or str(input.filePath) or str(input.path)
  local old = str(input.old_string) or str(input.oldString)
  local new = str(input.new_string) or str(input.newString)

  if not (path and old and new) then return {} end

  return { { path = path, old = old, new = new } }
end

local function tool_diffs(update)
  local out = diffs(update.content)

  return #out > 0 and out or input_diffs(update.rawInput)
end

local FINISHED = { completed = true, failed = true }

local function unfence(text)
  local body = text:match('^```[%w_-]*\n(.-)\n?```%s*$')

  return body or text
end

local function language_of(resource)
  local mime = str(resource.mimeType)
  local extension = str(resource.uri) and resource.uri:match('%.([%w_]+)$')

  return (mime and mime:match('^text/x%-(.+)$')) or extension or ''
end

local function fenced(text, language)
  local body = core_str.split((text:gsub('\n$', '')), '\n', { plain = true })

  return '\n' .. table.concat(fences.wrap(body, language), '\n') .. '\n'
end

function events.block_text(block)
  if type(block) ~= 'table' then return nil end

  if block.type == 'text' or block.type == nil then return str(block.text) end

  if block.type == 'resource_link' then
    local uri = str(block.uri)
    local name = str(block.title) or str(block.name) or uri

    return uri and string.format('[%s](%s)', name, uri) or name
  end

  if block.type == 'resource' and type(block.resource) == 'table' then
    local resource = block.resource

    if str(resource.text) then return fenced(resource.text, language_of(resource)) end

    return string.format('⟨binary resource: %s⟩', str(resource.uri) or 'unnamed')
  end

  if block.type == 'image' then return string.format('⟨image: %s⟩', str(block.mimeType) or 'image') end
  if block.type == 'audio' then return string.format('⟨audio: %s⟩', str(block.mimeType) or 'audio') end
end

local function raw_output(raw)
  if type(raw) == 'string' then return str(raw) end
  if type(raw) == 'table' and next(raw) ~= nil then
    local ok, encoded = pcall(core_json.encode, raw)
    return ok and encoded or nil
  end
end

local function terminals(update)
  local out = wire.from_meta(update._meta)

  return #out > 0 and out or nil
end

function events.collect_terminal_links(update)
  if type(update) ~= 'table' then return {} end

  local tool = str(update.toolCallId)
  if not tool then return {} end

  local found = {}
  for _, id in ipairs(wire.references(update.content)) do
    found[id] = tool
  end
  for _, terminal in ipairs(wire.from_meta(update._meta)) do
    found[terminal.id] = tool
  end

  return found
end

local function terminal_text(list)
  local parts = {}

  for _, terminal in ipairs(list or {}) do
    if terminal.output ~= nil then parts = { terminal.output or nil } end
    if terminal.chunk then parts[#parts + 1] = terminal.chunk end
  end

  return #parts > 0 and table.concat(parts) or nil
end

local function output(update, list)
  if not FINISHED[update.status] then return nil end

  local parts = {}

  for _, item in ipairs(type(update.content) == 'table' and update.content or {}) do
    if type(item) == 'table' and item.type == 'content' then
      local text = events.block_text(item.content)
      if text then parts[#parts + 1] = unfence(text) end
    end
  end

  if #parts > 0 then return table.concat(parts, '\n') end

  return terminal_text(list) or raw_output(update.rawOutput)
end

local function locations(update)
  local out = {}

  for _, location in ipairs(type(update.locations) == 'table' and update.locations or {}) do
    if type(location) == 'table' and str(location.path) then
      out[#out + 1] = { path = location.path, line = num(location.line) }
    end
  end

  return #out > 0 and out or nil
end

local function input(update)
  return type(update.rawInput) == 'table' and next(update.rawInput) ~= nil and update.rawInput or nil
end

function events._find_vendor_field(tbl, field)
  local meta = type(tbl) == 'table' and tbl._meta or nil

  if type(meta) ~= 'table' then return nil end

  local keys = object.keys(meta)
  table.sort(keys)

  for _, key in ipairs(keys) do
    local vendor = meta[key]
    if type(vendor) == 'table' and str(vendor[field]) then return vendor[field] end
  end
end

function events.parent_of(update)
  return events._find_vendor_field(update, 'parentToolUseId')
end

function events.tool_name(call)
  return events._find_vendor_field(call, 'toolName')
end

function events.resolve_tool(call, fallback_input)
  local raw_input = (type(call) == 'table' and input(call))
    or (type(fallback_input) == 'table' and next(fallback_input) ~= nil and fallback_input)
    or nil
  local raw_name = events.tool_name(call) or (type(call) == 'table' and str(call.name)) or nil
  local title = type(call) == 'table' and str(call.title) or nil

  if type(raw_input) == 'table' then
    local server = str(raw_input.ServerName)
    local tool = str(raw_input.ToolName)
    local wrapped = raw_name == 'call_mcp_tool'
      or (
        raw_name == nil
        and server ~= nil
        and tool ~= nil
        and (title == 'MCP Tool ' .. tool or raw_input.Arguments ~= nil)
      )

    if wrapped and server and server ~= '' and tool and tool ~= '' and not server:find('__', 1, true) then
      local args = type(raw_input.Arguments) == 'table' and next(raw_input.Arguments) ~= nil and raw_input.Arguments
        or nil

      return { name = string.format('mcp__%s__%s', server, tool), input = args }
    end
  end

  return { name = raw_name, input = raw_input }
end

local function text_of(update)
  return events.block_text(update.content)
end

function events.selection_of(block)
  local resource = type(block) == 'table' and block.type == 'resource' and block.resource
  local uri = type(resource) == 'table' and str(resource.uri)
  local path, from, to = (uri or ''):match('^file://(.-)#L(%d+)%-?(%d*)$')

  if not path then return nil end

  return string.format('%s:%s', fs.display(path), (to == '' or to == from) and from or (from .. '-' .. to))
end

function events.terminal_event(terminal, links)
  if not terminal then return nil end

  return events.new({ kind = K.tool_update, id = links and links[terminal.id] or terminal.id, terminals = { terminal } })
end

local function tool_event(kind, update)
  local list = terminals(update)
  local tool_info = events.resolve_tool(update)
  local name, tool_input = tool_info.name, tool_info.input

  return events.new({
    kind = kind,
    id = str(update.toolCallId),
    parent = events.parent_of(update),
    name = name,
    category = str(update.kind),
    title = str(update.title),
    status = str(update.status),
    input = tool_input,
    locations = locations(update),
    output = output(update, list),
    diffs = tool_diffs(update),
    terminals = list,
  })
end

local FROM_UPDATE = {
  agent_message_chunk = function(update)
    local text = text_of(update)
    return text
      and events.new({
        kind = K.message,
        text = text,
        parent = events.parent_of(update),
        message_id = str(update.messageId),
      })
  end,

  agent_thought_chunk = function(update)
    local text = text_of(update)
    return text
      and events.new({
        kind = K.thought,
        text = text,
        parent = events.parent_of(update),
        message_id = str(update.messageId),
      })
  end,

  subagent_update = function(update)
    local state = type(update.state) == 'table' and update.state or {}

    return str(update.sessionId)
        and events.new({
          kind = K.subagent,
          child = update.sessionId,
          title = str(update.title),
          description = str(update.description),
          state = str(state.state),
          stop = str(state.stopReason),
        })
      or nil
  end,

  session_message = function(update)
    return events.new({ kind = K.delegation, message = str(update.messageId) })
  end,

  user_message_chunk = function(update)
    local message_id = str(update.messageId)
    local selection = events.selection_of(update.content)

    if selection then
      return events.new({ kind = K.user, text = '', selections = { selection }, message_id = message_id })
    end

    local text = text_of(update)
    return text and events.new({ kind = K.user, text = text, message_id = message_id })
  end,

  tool_call = function(update)
    return tool_event(K.tool_call, update)
  end,

  tool_call_update = function(update)
    return tool_event(K.tool_update, update)
  end,

  terminal_update = function(update, links)
    return events.terminal_event(wire.from_update(update), links)
  end,

  terminal_output_chunk = function(update, links)
    return events.terminal_event(wire.from_update(update), links)
  end,

  plan = function(update)
    local entries = {}

    for _, entry in ipairs(update.entries or {}) do
      entries[#entries + 1] = { content = str(entry.content) or '', status = str(entry.status) }
    end

    return events.new({ kind = K.plan, entries = entries })
  end,

  session_info_update = function(update)
    return type(update.title) == 'string' and events.new({ kind = K.title, title = update.title }) or nil
  end,

  config_option_update = function(update)
    return type(update.configOptions) == 'table'
        and events.new({ kind = K.config, options = acp_config.options(update.configOptions) })
      or nil
  end,

  current_mode_update = function(update)
    return str(update.currentModeId) and events.new({ kind = K.mode, id = update.currentModeId }) or nil
  end,

  available_commands_update = function(update)
    local commands = {}

    for _, command in ipairs(type(update.availableCommands) == 'table' and update.availableCommands or {}) do
      if type(command) == 'table' and str(command.name) then
        local input = type(command.input) == 'table' and command.input or {}
        commands[#commands + 1] =
          { name = command.name, description = str(command.description), hint = str(input.hint) }
      end
    end

    return events.new({ kind = K.commands, commands = commands })
  end,

  structured_output = function(update)
    if update.data == nil then return end
    return events.new({ kind = K.structured_output, data = update.data })
  end,
  usage_update = function(update)
    local cost = type(update.cost) == 'table' and num(update.cost.amount) or nil

    return events.new({ kind = K.usage, used = num(update.used), size = num(update.size), cost = cost })
  end,
}

function events.from_update(update, links)
  local convert = FROM_UPDATE[update and update.sessionUpdate]

  return convert and convert(update, links) or nil
end

return events
