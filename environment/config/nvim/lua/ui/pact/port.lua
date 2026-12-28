local Object = require('core.Object')
local object = require('core.utils.object')

local port = {}

port._services = {}

function port.validate_value(value, schema, models, path)
  if not schema or schema.kind == 'any' then return true end

  local label = path or 'value'
  local kind = schema.kind

  if kind == 'optional' then
    if value == nil then return true end
    return port.validate_value(value, schema.inner, models, label)
  end

  if kind == 'id' then
    if (type(value) == 'string' and value ~= '') or type(value) == 'number' then return true end
    return false, label .. ': expected non-empty Id'
  end

  if kind == 'text' then
    if type(value) == 'string' then return true end
    return false, label .. ': expected Text'
  end

  if kind == 'number' then
    if type(value) == 'number' then return true end
    return false, label .. ': expected Number'
  end

  if kind == 'bool' then
    if type(value) == 'boolean' then return true end
    return false, label .. ': expected Bool'
  end

  if kind == 'union' then
    for _, allowed in ipairs(schema.values or {}) do
      if value == allowed then return true end
    end
    return false, label .. ': expected one of ' .. table.concat(schema.values or {}, ', ')
  end

  if kind == 'list' then
    if type(value) ~= 'table' then return false, label .. ': expected List' end
    for index, item in ipairs(value) do
      local ok, err = port.validate_value(item, schema.item, models, label .. '[' .. index .. ']')
      if not ok then return false, err end
    end
    return true
  end

  if kind == 'model' then
    if type(value) ~= 'table' then return false, label .. ': expected model ' .. tostring(schema.name) end
    local model_fields = models and models[schema.name]
    if not model_fields then return true end
    for field_name, field_schema in pairs(model_fields) do
      local ok, err = port.validate_value(value[field_name], field_schema, models, label .. '.' .. field_name)
      if not ok then return false, err end
    end
    return true
  end

  return true
end

local Channel = Object:extend()

function Channel:constructor(name, contract, opts)
  opts = opts or {}
  return {
    name = name,
    contract = contract or { sources = {}, intents = {} },
    models = opts.models or {},
    values = object.extend({}, opts.initial or {}),
    revisions = {},
    handlers = opts.handlers or {},
    on_intent = opts.on_intent,
    on_attach = opts.on_attach,
    _detach = nil,
    listeners = {},
    listener_count = 0,
    next_listener_id = 0,
    emitted = {},
  }
end

function Channel:read(source_name)
  return self.values[source_name]
end

function Channel:get_revision(source_name)
  return self.revisions[source_name] or 0
end

function Channel:subscribe(listener)
  self.next_listener_id = self.next_listener_id + 1
  local id = self.next_listener_id
  self.listeners[id] = listener
  self.listener_count = self.listener_count + 1
  if self.listener_count == 1 and type(self.on_attach) == 'function' then self._detach = self.on_attach(self) end
  local active = true

  return function()
    if not active then return end
    active = false
    self.listeners[id] = nil
    self.listener_count = self.listener_count - 1
    if self.listener_count == 0 and type(self._detach) == 'function' then
      local detach = self._detach
      self._detach = nil
      detach()
    end
  end
end

function Channel:push(source_name, data, revision)
  local schema = self.contract.sources and self.contract.sources[source_name]
  if not schema then return false, 'unknown source ' .. tostring(source_name) .. ' on port ' .. self.name end

  local current_rev = self.revisions[source_name] or 0
  if revision ~= nil and revision <= current_rev then
    return false, 'stale revision ' .. tostring(revision) .. ' <= ' .. tostring(current_rev)
  end

  local valid, err = port.validate_value(data, schema, self.models, source_name)
  if not valid then return false, err end

  local next_rev = revision ~= nil and revision or (current_rev + 1)
  self.values[source_name] = data
  self.revisions[source_name] = next_rev

  for _, listener in pairs(self.listeners) do
    listener(source_name, next_rev)
  end

  return true
end

function Channel:emit(intent_name, args)
  local params = self.contract.intents and self.contract.intents[intent_name]
  if not params then return nil, 'unknown intent ' .. tostring(intent_name) .. ' on port ' .. self.name end

  args = args or {}
  if #args ~= #params then
    return nil, string.format('intent %s expects %d argument(s), got %d', intent_name, #params, #args)
  end

  for index, param in ipairs(params) do
    local ok, err = port.validate_value(args[index], param.type, self.models, intent_name .. '.' .. param.name)
    if not ok then return nil, err end
  end

  local envelope = {
    port = self.name,
    intent = intent_name,
    args = args,
    revisions = object.extend({}, self.revisions),
    origin = 'user',
  }
  self.emitted[#self.emitted + 1] = envelope

  local handler = self.handlers[intent_name]
  if type(handler) == 'function' then return handler(envelope) end
  if type(self.on_intent) == 'function' then return self.on_intent(envelope) end
  return envelope
end

port.Channel = Channel

function port.create(name, contract, opts)
  return Channel(name, contract, opts)
end

function port.register_service(name, factory)
  port._services[name] = factory
  return port
end

function port.unregister_service(name)
  port._services[name] = nil
  return port
end

function port.resolve(binding, manifest, opts)
  opts = opts or {}
  local contract = manifest and manifest.ports and manifest.ports[binding.port]
  local models = manifest and manifest.models or {}
  local supplied = opts.ports and opts.ports[binding.param]

  if supplied then return supplied end

  local factory = port._services[binding.port]
  if type(factory) == 'function' then
    local instance, err = factory(contract, models, opts)
    if not instance then return nil, err or ('failed to create service port ' .. binding.port) end
    return instance
  end

  if opts.strict_ports then return nil, 'unregistered port ' .. binding.port end

  return port.create(binding.port, contract, {
    models = models,
    initial = opts.initial_ports and opts.initial_ports[binding.param] or nil,
    handlers = opts.intent_handlers and opts.intent_handlers[binding.param] or nil,
    on_intent = opts.on_intent,
  })
end

return port
