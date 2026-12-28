local Object = require('core.Object')
local object = require('core.utils.object')
local scene = require('ui.pact.scene')

local state = {}

local NIL_SENTINEL = {}

state._modules = {}

state.builtins = {
  contains = function(haystack, needle)
    if type(haystack) ~= 'string' or type(needle) ~= 'string' then return false end
    return haystack:find(needle, 1, true) ~= nil
  end,
  len = function(value)
    if type(value) == 'string' or type(value) == 'table' then return #value end
    return 0
  end,
  filter = function(list, predicate)
    local out = {}
    if type(list) ~= 'table' then return out end
    for _, item in ipairs(list) do
      if predicate(item) then out[#out + 1] = item end
    end
    return out
  end,
  format = function(pattern, ...)
    return string.format(pattern, ...)
  end,
  min = math.min,
  max = math.max,
  floor = math.floor,
  ceil = math.ceil,
  sqrt = math.sqrt,
  str = function(value)
    if value == nil then return '' end
    return tostring(value)
  end,
}

function state.define(spec)
  return spec
end

function state.register_module(path, mod)
  state._modules[path] = mod
  return state
end

function state.unregister_module(path)
  state._modules[path] = nil
  return state
end

function state.load_module(path)
  local registered = state._modules[path]
  if registered then return registered end

  local normalized = path:gsub('^%./', ''):gsub('%.pact$', ''):gsub('/', '.')
  local ok, loaded = pcall(require, 'ui.pact.gen.' .. normalized)
  if ok then return loaded end

  ok, loaded = pcall(require, normalized)
  if ok then return loaded end

  error('pact module not registered: ' .. tostring(path), 0)
end

local Instance = Object:extend()

function Instance:constructor(definition, host, key)
  return {
    definition = definition,
    host = host or {},
    key = key or definition.name,
    slots = nil,
    children = {},
    dirty = true,
    _batch_depth = 0,
    _pending = nil,
  }
end

function Instance:_build_host()
  local host = self.host
  return {
    theme = host.theme or {
      accent = '#7aa2f7',
      error = '#f7768e',
      success = '#9ece6a',
      warn = '#e0af68',
      muted = '#565f89',
      border = '#3b4261',
      added = '#9ece6a',
      normal = '#c0caf5',
    },
    capability = host.capability or { pixels = false, motion = false },
    dispatch = function(action_name, ...)
      if host.actions and type(host.actions[action_name]) == 'function' then return host.actions[action_name](...) end
      if type(host.on_action) == 'function' then return host.on_action(action_name, { ... }) end
      return nil
    end,
  }
end

function Instance:set_state(name, value)
  if not self.slots then return self end
  if self._batch_depth > 0 then
    self._pending = self._pending or {}
    self._pending[name] = value == nil and NIL_SENTINEL or value
    return self
  end

  if self.slots[name] ~= value then
    self.slots[name] = value
    self.dirty = true
  end

  return self
end

function Instance:run_event(handler, event_name, payload)
  self._batch_depth = self._batch_depth + 1
  local ok, result = pcall(handler, event_name, payload)
  self._batch_depth = self._batch_depth - 1

  if self._batch_depth == 0 and self._pending then
    local pending = self._pending
    self._pending = nil
    for name, raw in pairs(pending) do
      local value = raw == NIL_SENTINEL and nil or raw
      if self.slots[name] ~= value then
        self.slots[name] = value
        self.dirty = true
      end
    end
  end

  if not ok then return nil, tostring(result) end
  return result
end

function Instance:_resolve_node(node, path, active_children, defs, slot_children)
  if not node then return nil end

  if node.node_type == 'error' then return nil, node.message end

  if node.node_type == 'text' then return node end

  if node.node_type == 'fragment' then
    local resolved = {}
    for index, child in ipairs(node.children) do
      local out, err = self:_resolve_node(child, path .. '/f' .. index, active_children, defs, slot_children)
      if err then return nil, err end
      if out then resolved[#resolved + 1] = out end
    end
    return scene.build_fragment(resolved)
  end

  if node.node_type == 'repeat' then
    local entries = {}
    for _, entry in ipairs(node.entries) do
      local entry_path = path .. '/k:' .. entry.key
      local resolved_children = {}
      for index, child in ipairs(entry.children) do
        local out, err = self:_resolve_node(child, entry_path .. '/' .. index, active_children, defs, slot_children)
        if err then return nil, err end
        if out then resolved_children[#resolved_children + 1] = out end
      end
      entries[#entries + 1] = scene.build_keyed(entry.key, resolved_children)
    end
    return { node_type = 'repeat', entries = entries }
  end

  if node.node_type == 'component' then
    local comp_key = node.key and tostring(node.key) or path
    local child_instance = self.children[comp_key]
    if not child_instance or child_instance.definition ~= node.definition then
      child_instance = Instance(node.definition, self.host, comp_key)
    end
    active_children[comp_key] = child_instance

    local resolved_slot = {}
    for index, child in ipairs(node.children) do
      local out, err = self:_resolve_node(child, path .. '/s' .. index, active_children, defs, slot_children)
      if err then return nil, err end
      if out then resolved_slot[#resolved_slot + 1] = out end
    end

    local rendered, err = child_instance:render(node.props, resolved_slot)
    if err then return nil, err end
    return rendered
  end

  if node.node_type == 'element' then
    if node.kind == 'slot' then return scene.build_fragment(slot_children or {}) end

    if node.kind == 'use_ref' then
      local expanded, err = scene.expand_use(node, defs)
      if err then return nil, err end
      return self:_resolve_node(expanded, path .. '/u', active_children, defs, slot_children)
    end

    local resolved_children = {}
    for index, child in ipairs(node.children) do
      local out, err = self:_resolve_node(child, path .. '/' .. index, active_children, defs, slot_children)
      if err then return nil, err end
      if out then resolved_children[#resolved_children + 1] = out end
    end

    local bound_events = {}
    for event_name, handler in pairs(node.events) do
      bound_events[event_name] = { instance = self, handler = handler }
    end

    return {
      node_type = 'element',
      kind = node.kind,
      tag = node.tag,
      attrs = node.attrs,
      events = bound_events,
      children = resolved_children,
      defs = defs,
    }
  end

  return node
end

function Instance:render(raw_props, slot_children)
  local props = object.extend({}, raw_props or {})
  local host = self:_build_host()

  if self.definition.apply_defaults then self.definition.apply_defaults(props, host) end
  if self.slots == nil then self.slots = self.definition.init_state(props, host) end

  local derives = self.definition.compute_derives(props, self.slots, host)
  local defs = self.definition.collect_defs(props, self.slots, derives, host)
  local raw_tree = self.definition.render(props, self.slots, derives, host, self)

  local active_children = {}
  local resolved, err = self:_resolve_node(raw_tree, self.key, active_children, defs, slot_children)
  if err then return nil, err end

  self.children = active_children
  self.dirty = false

  return {
    node_type = 'resolved_root',
    defs = defs,
    tree = resolved,
  }
end

state.Instance = Instance

function state.create_instance(definition, host, key)
  return Instance(definition, host, key)
end

return state
