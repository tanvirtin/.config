local list = require('core.utils.list')
local object = require('core.utils.object')
local providers = require('agent.providers')

local model_selector = {}

function model_selector.resolve_request(default_provider, requested, current_model_id)
  local ref = providers.split(requested)
  local selected, bare = ref.provider, ref.model

  if selected and (not default_provider or selected ~= default_provider) then
    return { name = requested, cross_provider = true }
  end
  if selected and (not bare or bare == 'auto') then
    return { name = current_model_id or 'auto', cross_provider = false }
  end
  if selected then return { name = requested, cross_provider = false } end

  return { name = requested, cross_provider = false }
end

function model_selector.format_id(item, prefix, qualify_all)
  if not prefix or item:sub(1, #prefix) == prefix then return item end
  if qualify_all then return prefix .. item end
  if providers.split(item).provider then return prefix .. item end

  return item
end

function model_selector.resolve_opened(model, requested_id, discovered, default_models, qualified)
  local resolved_id = requested_id
  local session_models

  if list.is_list(discovered) and #discovered > 0 then
    local provider_prefix = type(model.get_provider_name) == 'function' and model:get_provider_name() or nil
    local prefix = provider_prefix and (provider_prefix .. '/') or nil
    if #(default_models or {}) == 0 then
      if qualified then
        session_models = object.map(function(item)
          return item
        end, discovered)
      else
        session_models = object.map(function(item)
          return model_selector.format_id(item, prefix, false)
        end, discovered)
      end
    end
    if qualified and type(model.get_model_route) == 'function' then
      local route = model:get_model_route()
      if type(route) == 'string' and route ~= '' then resolved_id = route end
    elseif (not resolved_id or resolved_id == 'auto') and type(model.get_model_name) == 'function' then
      resolved_id = model_selector.format_id(model:get_model_name(), prefix, false)
    end
  end

  return { id = resolved_id, models = session_models }
end

function model_selector.resolve_switched(session, model, name, discovered, default_models, cross_provider, qualified)
  local provider_prefix = type(model.get_provider_name) == 'function' and model:get_provider_name() or nil
  local prefix = provider_prefix and (provider_prefix .. '/') or nil

  if qualified then
    if list.is_list(discovered) and #discovered > 0 then
      if cross_provider or #(default_models or {}) == 0 then
        session.models = object.map(function(item)
          return item
        end, discovered)
      end
    elseif cross_provider then
      session.models = nil
    end
    if type(model.get_model_route) == 'function' then
      local route = model:get_model_route()
      if type(route) == 'string' and route ~= '' then name = route end
    end
    return name
  end

  if cross_provider then
    if list.is_list(discovered) and #discovered > 0 then
      session.models = object.map(function(item)
        return model_selector.format_id(item, prefix, true)
      end, discovered)
      if type(model.get_model_route) == 'function' then
        local route = model:get_model_route()
        if type(route) == 'string' and route ~= '' then name = route end
      end
    else
      session.models = nil
    end
  elseif list.is_list(discovered) and #discovered > 0 and not session.models and #(default_models or {}) == 0 then
    session.models = object.map(function(item)
      return model_selector.format_id(item, prefix, false)
    end, discovered)
  end

  return name
end

function model_selector.build_config(session, default_models, default_mode, mode_options)
  local config = {}
  local options = {}
  local models = session.models or default_models or {}

  if session.model_id and not object.contains(models, session.model_id) then
    options[1] = { value = session.model_id, name = session.model_id }
  end
  for _, name in ipairs(models) do
    options[#options + 1] = { value = name, name = name }
  end
  if #options > 0 then
    config[#config + 1] = {
      id = 'model',
      category = 'model',
      type = 'select',
      name = 'Model',
      currentValue = session.model_id,
      options = options,
    }
  end

  config[#config + 1] = {
    id = 'mode',
    category = 'mode',
    type = 'select',
    name = 'Mode',
    currentValue = session.mode or default_mode,
    options = mode_options,
  }

  return config
end

return model_selector
