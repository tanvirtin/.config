local Object = require('core.Object')

---@class agent.models.Model : core.Object
---@field model_route string
local Model = Object:extend()

function Model.get_route(target)
  if type(target) ~= 'table' then return nil end
  if type(target.get_model_route) == 'function' then return target:get_model_route() end
  return target.model_route or target.name
end

function Model.get_name(target)
  if type(target) ~= 'table' then return nil end
  if type(target.get_model_name) == 'function' then return target:get_model_name() end
  return Model.get_route(target)
end

function Model.get_provider(target)
  if type(target) ~= 'table' then return nil end
  if type(target.get_provider_name) == 'function' then return target:get_provider_name() end
  return nil
end

function Model.is_local_model(target)
  return type(target) == 'table' and type(target.is_local) == 'function' and target:is_local() == true
end

function Model.get_context_window_of(target)
  if type(target) ~= 'table' or type(target.get_context_window) ~= 'function' then return nil end
  return target:get_context_window()
end

function Model.get_endpoint_key_of(target)
  if type(target) ~= 'table' or type(target.get_endpoint_key) ~= 'function' then return nil end
  return target:get_endpoint_key()
end

function Model.should_replay_reasoning(target)
  if type(target) ~= 'table' then return false end
  if type(target.protocol) == 'table' and target.protocol.replay_reasoning == true then return true end
  if type(target.model) == 'table' then return Model.should_replay_reasoning(target.model) end
  if type(target.models) == 'table' and target.models[1] then return Model.should_replay_reasoning(target.models[1]) end
  return false
end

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

function Model:get_context_window()
  return nil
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
