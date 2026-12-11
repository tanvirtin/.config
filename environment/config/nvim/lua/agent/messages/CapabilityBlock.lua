local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local schema = require('agent.schema')
local sources = require('agent.messages.sources')
local content = require('agent.messages.content')
local identifier = require('agent.schema.identifier')
local capability_frame = require('agent.messages.capability_frame')
local CapabilityRendering = require('agent.messages.CapabilityRendering')

local str, optional = types.str, types.optional

local REGISTERED = {
  ['agent.capability_content'] = { voice = 'data', tag = 'capability_content' },
  ['agent.capability_instruction'] = { voice = 'instruction' },
  ['agent.capability_instructions'] = { voice = 'instruction' },
}

---@class agent.messages.CapabilityBlock : agent.messages.Block
---@field source agent.schema.Model
---@field scope 'conversation'|'request'
---@field capability_id? string
---@field metadata? table<string, any>
---@field timestamp number
---@field record_id string
---@field rendering agent.messages.CapabilityRendering
---@field kind string
---@field content string|agent.schema.Model|agent.schema.Model[]
---@field data? table<string, any>
---@field block_kind 'capability'
local CapabilityBlock = Block:extend()

CapabilityBlock.block_kind = 'capability'
CapabilityBlock.fields = {
  source = sources,
  scope = { types.literal('conversation', 'request'), default = 'conversation' },
  capability_id = optional(str),
  metadata = optional(types.dict(types.any)),
  timestamp = { types.datetime, default_factory = types.now },
  record_id = {
    str,
    default_factory = function(env)
      return identifier.generate('rec_', env)
    end,
  },
  rendering = { CapabilityRendering, omittable = true },
  kind = { str, default = '' },
  content = types.union(str, content.StructuredContent, types.list(content.user)),
  data = optional(types.dict(types.any)),
}

function CapabilityBlock:_fits(registered)
  local rendering = self.rendering

  if registered and rendering.voice ~= registered.voice then return false end

  if not rendering:fits() then return false end

  if rendering.voice == 'instruction' then
    if type(self.content) ~= 'string' then return false end

    return registered ~= nil or capability_frame.valid_tag(capability_frame.kind_name(self.kind))
  end

  return self.scope ~= 'request'
end

function CapabilityBlock:_attributes_fit()
  for _, name in ipairs(self.rendering.attributes) do
    local value = (self.data or {})[name]
    local kind = type(value)

    if value ~= nil and value ~= vim.NIL and kind ~= 'string' and not (kind == 'number' and value % 1 == 0) then
      return false
    end
  end

  return true
end

function CapabilityBlock:check()
  local registered = REGISTERED[self.kind]

  self.rendering = self.rendering or CapabilityRendering(registered or {})

  if registered then self.data = nil end

  if not self:_fits(registered) then return false, schema.ROOT end

  return registered ~= nil or self:_attributes_fit()
end

return CapabilityBlock
