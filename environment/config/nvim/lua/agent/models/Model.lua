local Object = require('core.Object')

---@class agent.models.Model : core.Object
---@field model_route string
local Model = Object:extend()

function Model:constructor(model_route)
  return { model_route = model_route }
end

function Model:get_model_route()
  return self.model_route or self.name
end

function Model:get_model_name()
  return self:get_model_route()
end

function Model:get_provider_name()
  return nil
end

function Model:is_local()
  return false
end

function Model:get_endpoint_key()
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
