local Object = require('core.Object')

---@class agent.models.Model : core.Object
---@field name string
local Model = Object:extend()

function Model:constructor(name)
  return { name = name }
end

function Model:get_model_name()
  return self.name
end

function Model:get_provider_name()
  return nil
end

function Model:begin() end

function Model:request()
  error('Model:request is not implemented', 2)
end

function Model:stream()
  error('Model:stream is not implemented', 2)
end

return Model
