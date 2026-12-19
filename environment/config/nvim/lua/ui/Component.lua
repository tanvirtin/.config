local lazy = require('core.lazy')

local object = require('core.utils.object')
local Object = lazy('core.Object')
local json = lazy('core.utils.json')

local Component = Object:extend()

local function clean_nil_values(props)
  for k, v in pairs(props) do
    if v == json.null then props[k] = nil end
  end
end

Component.clean_nil_values = clean_nil_values

function Component:constructor(props)
  return {
    props = props or {},
    state = self:get_initial_state() or {},
    _mounted = false,
  }
end

function Component:get_initial_state()
  return {}
end

function Component:mount()
  if self._mounted then return end
  self._mounted = true
end

function Component:on_mount() end
function Component:render() end
function Component:on_props(prev_props) end
function Component:on_unmount() end

function Component:set_state(updates)
  if not updates then return end
  self.state = object.extend(self.state, updates)
  if self._mounted then self:render() end
end

function Component:unmount()
  self._mounted = false
end

function Component:is_mounted()
  return self._mounted
end

function Component:with_element() end

local object_proxy = getmetatable(Component)
local component_mt = {}
for k, v in pairs(object_proxy) do
  component_mt[k] = v
end
component_mt.__call = function(_, config)
  return require('ui.declare_component')(config)
end
setmetatable(component_mt, { __index = object_proxy })
setmetatable(Component, component_mt)

return Component
