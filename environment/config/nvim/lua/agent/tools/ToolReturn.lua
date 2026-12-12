local Object = require('core.Object')

---@class agent.tools.ToolReturn : core.Object
---@field value any
---@field content? string
---@field metadata? any
local ToolReturn = Object:extend()

function ToolReturn:constructor(fields)
  return { value = fields.value, content = fields.content, metadata = fields.metadata }
end

return ToolReturn
