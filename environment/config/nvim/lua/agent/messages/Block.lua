local Model = require('agent.schema.Model')
local types = require('agent.schema.types')

---@class agent.messages.Block : agent.schema.Model
---@field block_kind string
local Block = Model:extend()

Block.fields = {
  block_kind = types.tag,
}

return Block
