local json = require('core.utils.json')
local list = require('core.utils.list')
local object = require('core.utils.object')
local dataclass = require('core.dataclass')
local elicitation = require('agent_ui.types.elicitation')

local events = {}

events.KIND = dataclass.enum({
  'message',
  'thought',
  'user',
  'prompt',
  'tool_call',
  'tool_update',
  'plan',
  'title',
  'usage',
  'structured_output',
  'permission',
  'elicitation',
  'stop',
  'error',
  'note',
  'config',
  'mode',
  'commands',
  'subagent',
  'delegation',
})

events.NOTICE = dataclass.enum({
  'queue',
  'waiting',
  'reset',
  'appended',
  'external',
  'config',
  'returned',
  'loaded',
  'permissions',
  'restarting',
  'restarted',
})

events.ASK = dataclass.enum({ 'permission', 'elicitation' })

events.STOP_REASON = dataclass.enum({ 'end_turn', 'max_tokens', 'max_turn_requests', 'refusal', 'cancelled' })

function events.build_choice_id(choice, step)
  if choice.kind then return json.encode({ choice.kind, choice.option or json.null }) end
  if choice.action then
    local value = choice.value
    if value == nil then value = json.null end
    return json.encode({ step or 1, choice.action, choice.target or json.null, value })
  end

  return tostring(choice.id or choice.label or choice.key)
end

local K = events.KIND

events.TEXT = { [K.user] = true, [K.message] = true, [K.thought] = true }

events.TOOL = { [K.tool_call] = true, [K.tool_update] = true }

events.TOOL_STATUS = dataclass.enum({ 'pending', 'in_progress', 'completed', 'failed' })

events.TOOL_FINISHED = { [events.TOOL_STATUS.completed] = true, [events.TOOL_STATUS.failed] = true }

local STRING = { type = 'string' }
local TABLE = { type = 'table' }

function events._build_schema(fields)
  fields.kind = { type = 'string', required = true }
  return fields
end

function events._build_tool_schema(extra)
  local fields = {
    id = STRING,
    parent = STRING,
    name = STRING,
    category = STRING,
    title = STRING,
    status = STRING,
    input = TABLE,
    locations = TABLE,
    terminals = TABLE,
    diffs = {
      type = 'table',
      default = function()
        return {}
      end,
    },
  }

  for key, value in pairs(extra or {}) do
    fields[key] = value
  end

  return events._build_schema(fields)
end

function events._build_text_schema(name, extra)
  local fields = { text = { type = 'string', required = true }, parent = STRING, message_id = STRING }

  for key, value in pairs(extra or {}) do
    fields[key] = value
  end

  return dataclass.define(name, events._build_schema(fields))
end

events.TYPES = {
  [K.message] = events._build_text_schema('Message'),
  [K.thought] = events._build_text_schema('Thought'),
  [K.user] = events._build_text_schema('User', { selections = TABLE }),
  [K.prompt] = events._build_text_schema('Prompt', { steered = { type = 'boolean' }, selections = TABLE }),
  [K.tool_call] = dataclass.define('ToolCall', events._build_tool_schema({ output = STRING })),
  [K.tool_update] = dataclass.define('ToolUpdate', events._build_tool_schema({ output = STRING })),
  [K.plan] = dataclass.define('Plan', events._build_schema({ entries = { type = 'table', required = true } })),
  [K.title] = dataclass.define('Title', events._build_schema({ title = { type = 'string', required = true } })),
  [K.structured_output] = dataclass.define(
    'StructuredOutput',
    events._build_schema({ data = { type = 'any', required = true } })
  ),
  [K.usage] = dataclass.define(
    'Usage',
    events._build_schema({ used = { type = 'number' }, size = { type = 'number' }, cost = { type = 'number' } })
  ),
  [K.permission] = dataclass.define(
    'Permission',
    events._build_schema({
      tool = { type = 'string', required = true },
      allowed = { type = 'boolean', required = true },
      id = STRING,
      cancelled = { type = 'boolean' },
    })
  ),
  [K.elicitation] = dataclass.define(
    'Elicitation',
    events._build_schema({
      message = { type = 'string', required = true },
      action = { type = 'string', required = true },
      mode = STRING,
      tool = STRING,
      parent = STRING,
      answers = TABLE,
      completed = { type = 'boolean' },
    })
  ),
  [K.stop] = dataclass.define('Stop', events._build_schema({ reason = STRING })),
  [K.error] = dataclass.define('Error', events._build_schema({ message = { type = 'string', required = true } })),
  [K.note] = dataclass.define(
    'Note',
    events._build_schema({ label = { type = 'string', required = true }, text = { type = 'string', required = true } })
  ),
  [K.config] = dataclass.define('Config', events._build_schema({ options = { type = 'table', required = true } })),
  [K.mode] = dataclass.define('Mode', events._build_schema({ id = { type = 'string', required = true } })),
  [K.commands] = dataclass.define('Commands', events._build_schema({ commands = { type = 'table', required = true } })),
  [K.subagent] = dataclass.define(
    'Subagent',
    events._build_schema({
      child = { type = 'string', required = true },
      title = STRING,
      description = STRING,
      state = STRING,
      stop = STRING,
    })
  ),
  [K.delegation] = dataclass.define('Delegation', events._build_schema({ message = STRING })),
}

function events.new(fields)
  local class = events.TYPES[fields.kind]

  if not class then error(string.format('unknown event kind "%s"', tostring(fields.kind)), 2) end
  if class.is(fields) then return fields end

  return class(fields)
end

function events.prompt(text, opts)
  opts = opts or {}

  return events.new({ kind = K.prompt, text = text, steered = opts.steered, selections = opts.selections })
end

function events.permission(tool, allowed, opts)
  opts = opts or {}

  return events.new({ kind = K.permission, tool = tool, allowed = allowed, id = opts.id, cancelled = opts.cancelled })
end

function events.elicitation(request, answer, opts)
  opts = opts or {}

  return events.new({
    kind = K.elicitation,
    message = request.message,
    mode = request.mode,
    tool = request.tool,
    action = answer.action,
    answers = elicitation.summary(request, answer),
    completed = opts.completed,
  })
end

function events.stop(reason)
  return events.new({ kind = K.stop, reason = reason })
end

function events.error(message)
  return events.new({ kind = K.error, message = message })
end

function events.note(label, text)
  return events.new({ kind = K.note, label = label, text = text })
end

function events.append(history, event)
  event = events.new(event)

  local last = history[#history]
  local same_message = last ~= nil
    and (event.message_id == nil or last.message_id == nil or event.message_id == last.message_id)

  if events.TEXT[event.kind] and last and last.kind == event.kind and last.parent == event.parent and same_message then
    last.text = last.text .. event.text
    last.message_id = event.message_id or last.message_id

    if event.selections then
      last.selections = list.extend(object.deep_copy(last.selections or {}), event.selections)
    end
  else
    history[#history + 1] = object.deep_copy(event)
  end
end

return events
