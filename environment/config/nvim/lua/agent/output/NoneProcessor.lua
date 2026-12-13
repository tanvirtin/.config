local Object = require('core.Object')

---@class agent.output.NoneProcessor : core.Object
---@field display_name string
local NoneProcessor = Object:extend()

function NoneProcessor:constructor()
  return { display_name = 'None' }
end

function NoneProcessor:validate()
  return {}, nil
end

function NoneProcessor:execute()
  return { kind = 'none' }
end

return NoneProcessor
