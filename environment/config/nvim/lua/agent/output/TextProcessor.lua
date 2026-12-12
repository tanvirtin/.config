local Object = require('core.Object')

---@class agent.output.TextProcessor : core.Object
local TextProcessor = Object:extend()

function TextProcessor:constructor()
  return {}
end

function TextProcessor:process(text)
  return { kind = 'text', value = text }
end

return TextProcessor
