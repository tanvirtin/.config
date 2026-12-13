local Model = require('agent.schema.Model')
local types = require('agent.schema.types')
local capability_frame = require('agent.messages.capability_frame')

local str, optional = types.str, types.optional

---@class agent.messages.CapabilityRendering : agent.schema.Model
---@field voice 'data'|'instruction'
---@field tag? string
---@field note? string
---@field attributes string[]
local CapabilityRendering = Model:extend()

CapabilityRendering.fields = {
  voice = { types.literal('data', 'instruction'), default = 'data' },
  tag = optional(str),
  note = optional(str),
  attributes = { types.list(str), default_factory = types.create_empty },
}

function CapabilityRendering:is_valid()
  if self.voice == 'instruction' then return self.tag == nil and self.note == nil and #self.attributes == 0 end

  if not capability_frame.is_valid_tag(self.tag) then return false end

  for _, name in ipairs(self.attributes) do
    if not capability_frame.is_valid_name(name) then return false end
  end

  return self.note == nil or capability_frame.count(self.note, '{frame}') == 1
end

return CapabilityRendering
