local Model = require('agent.schema.Model')
local types = require('agent.schema.types')
local instruction_sources = require('agent.messages.instruction_sources')

---@class agent.messages.InstructionId : agent.schema.Model
---@field source agent.schema.Model
---@field name? string
local InstructionId = Model:extend()

InstructionId.fields = {
  source = instruction_sources,
  name = types.optional(types.str),
}

local WITH_ID = { toolset = true, capability = true }

function InstructionId:render()
  local source = self.source
  local text = source.kind

  if source.id ~= nil then text = text .. ':' .. source.id end

  if self.name ~= nil then text = text .. ':' .. self.name end

  return text
end

function InstructionId.parse(text)
  local kind, colon, rest = text:match('^([^:]+)(:?)(.*)$')
  local class = instruction_sources.classes[kind]

  if not class then return nil end

  if not WITH_ID[kind] then return InstructionId({ source = class(), name = colon ~= '' and rest or nil }) end

  local id, name = rest:match('^([^:]*):(.*)$')

  if colon == '' then return nil end

  return InstructionId({ source = class({ id = id or rest }), name = name })
end

return InstructionId
