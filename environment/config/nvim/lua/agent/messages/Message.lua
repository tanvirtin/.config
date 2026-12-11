local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.Message : agent.schema.Model
---@field kind string
local Message = Model:extend()

Message.fields = {
  kind = types.tag,
}

return Message
