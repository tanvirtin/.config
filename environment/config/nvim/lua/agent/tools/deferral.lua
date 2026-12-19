local errors = require('agent.errors')
local list = require('core.utils.list')
local json = require('core.utils.json')
local object = require('core.utils.object')

---@alias agent.tools.AnswerSchema { type?: 'string'|'number'|'integer'|'boolean'|'object', enum?: any[], properties?: table<string, agent.tools.AnswerSchema>, required?: string[] }

---@alias agent.tools.ToolRequirement { kind: 'approval' }|{ kind: 'external_result' }|{ kind: 'user_answer', question: string, answer_schema?: agent.tools.AnswerSchema }

---@alias agent.tools.ToolResolution { kind: 'approval', approved: true, arguments?: table }|{ kind: 'approval', approved: false, reason?: string }|{ kind: 'external_result', value: any }|{ kind: 'user_answer', value: any }|{ kind: 'retry', message: string }|{ kind: 'failure', message: string }

local deferral = {}

deferral.DENIED = 'The tool call was denied.'

local SCHEMA_TYPES = { string = true, number = true, integer = true, boolean = true, object = true }
local PRIMITIVE_TYPES = { string = true, number = true, integer = true, boolean = true }

function deferral._check_schema(schema, path, allow_object)
  if type(schema) ~= 'table' then return false, path .. ' must be a table' end

  if schema.type ~= nil and not SCHEMA_TYPES[schema.type] then
    return false, path .. ' has unsupported type ' .. tostring(schema.type)
  end

  if schema.type == 'object' and not allow_object then return false, path .. ' cannot nest an object' end

  if schema.enum ~= nil and (not list.is_list(schema.enum) or #schema.enum == 0) then
    return false, path .. '.enum must be a non-empty list'
  end

  if schema.type ~= 'object' then return true end

  for name, property in pairs(schema.properties or {}) do
    local ok, message = deferral._check_schema(property, path .. '.' .. name, false)
    if not ok then return false, message end
  end

  for _, name in ipairs(schema.required or {}) do
    if not (schema.properties or {})[name] then return false, path .. ' requires undeclared property ' .. name end
  end

  return true
end

function deferral._has_type(value, schema_type)
  if schema_type == nil then return true end
  if schema_type == 'integer' then return type(value) == 'number' and value % 1 == 0 end
  if schema_type == 'object' then return type(value) == 'table' and (next(value) == nil or not list.is_list(value)) end

  return PRIMITIVE_TYPES[schema_type] and type(value) == schema_type
end

function deferral._check_answer(schema, value, path)
  if not deferral._has_type(value, schema.type) then return false, path .. ' must be of type ' .. schema.type end

  if schema.enum and not object.contains(schema.enum, value) then
    return false, path .. ' must be one of ' .. json.encode(schema.enum)
  end

  if schema.type ~= 'object' then return true end

  local properties = schema.properties or {}

  for _, name in ipairs(schema.required or {}) do
    if value[name] == nil then return false, path .. '.' .. name .. ' is required' end
  end

  for name, item in pairs(value) do
    local property = properties[name]
    if not property then return false, path .. '.' .. tostring(name) .. ' is not an expected field' end

    local ok, message = deferral._check_answer(property, item, path .. '.' .. name)
    if not ok then return false, message end
  end

  return true
end

function deferral.validate_requirement(requirement)
  if type(requirement) ~= 'table' then
    error('A deferred tool call needs a requirement such as { kind = "approval" }', 0)
  end

  local kind = requirement.kind

  if kind == 'approval' or kind == 'external_result' then return requirement end

  if kind ~= 'user_answer' then error('Unknown tool requirement kind: ' .. tostring(kind), 0) end

  if type(requirement.question) ~= 'string' or requirement.question == '' then
    error('A user_answer requirement needs a question', 0)
  end

  if requirement.answer_schema ~= nil then
    local ok, message = deferral._check_schema(requirement.answer_schema, 'answer_schema', true)
    if not ok then error(message, 0) end
  end

  return requirement
end

function deferral.build_declared_requirement(route)
  if route == 'approval' or route == 'external_result' then return { kind = route } end

  error('Tools of kind ' .. tostring(route) .. ' do not defer', 0)
end

function deferral.request_approval()
  errors.raise('Deferred', 'approval required', { requirement = { kind = 'approval' } })
end

function deferral.request_external_result()
  errors.raise('Deferred', 'external result required', { requirement = { kind = 'external_result' } })
end

function deferral.request_user_answer(question, answer_schema)
  local requirement =
    deferral.validate_requirement({ kind = 'user_answer', question = question, answer_schema = answer_schema })

  errors.raise('Deferred', 'user answer required', { requirement = requirement })
end

function deferral.is_approved(resolution)
  return resolution ~= nil and resolution.kind == 'approval' and resolution.approved == true
end

function deferral._reject(pending, message)
  errors.raise(
    'InputRejected',
    string.format(
      'Invalid resolution for tool call %s (%s): %s',
      pending.tool_call_id,
      pending.requirement.kind,
      message
    )
  )
end

function deferral.validate_resolution(pending, resolution)
  if type(resolution) ~= 'table' then
    errors.raise('InputRejected', 'Tool call results need to be provided for all deferred tool calls.')
  end

  local required = pending.requirement.kind
  local kind = resolution.kind

  if required == 'approval' then
    if kind ~= 'approval' or type(resolution.approved) ~= 'boolean' then
      deferral._reject(pending, 'expected { kind = "approval", approved = true|false }')
    end

    if resolution.approved and resolution.arguments == nil then
      return { kind = kind, approved = true, approved_arguments = pending.arguments }
    end

    return { kind = kind, approved = resolution.approved, arguments = resolution.arguments, reason = resolution.reason }
  end

  if kind == 'retry' or kind == 'failure' then
    if type(resolution.message) ~= 'string' then deferral._reject(pending, kind .. ' needs a message') end

    return resolution
  end

  if kind ~= required then deferral._reject(pending, 'expected kind ' .. required .. ', got ' .. tostring(kind)) end

  if resolution.value == nil then deferral._reject(pending, kind .. ' needs a value') end

  local schema = pending.requirement.answer_schema
  if kind == 'user_answer' and schema then
    local ok, message = deferral._check_answer(schema, resolution.value, 'answer')
    if not ok then deferral._reject(pending, message) end
  end

  return resolution
end

return deferral
