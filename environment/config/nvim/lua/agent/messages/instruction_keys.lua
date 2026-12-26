local schema = require('agent.schema')
local json = require('core.utils.json')
local InstructionId = require('agent.messages.InstructionId')
local instruction_sources = require('agent.messages.instruction_sources')

local NIL = json.null
local instruction_keys = {}

function instruction_keys._has_unknown_kind(doc)
  local source = schema.is_object(doc) and doc.source

  if not schema.is_object(source) then return false end

  local kind = source.kind

  return kind ~= nil and kind ~= NIL and instruction_sources.classes[kind] == nil
end

instruction_keys.serialized = schema.descriptor('instruction-id', function(doc, path, errs)
  if type(doc) == 'string' then return { valid = true, value = InstructionId.parse(doc) } end

  if instruction_keys._has_unknown_kind(doc) then return { valid = true } end

  return InstructionId:load(doc, path, errs)
end, function(value)
  return value:render()
end, function(value)
  return InstructionId:is_instance(value)
end)

return instruction_keys
