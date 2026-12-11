local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.ContentItem : agent.schema.Model
---@field kind string
local ContentItem = Model:extend()

ContentItem.fields = {
  kind = types.tag,
}

return ContentItem
