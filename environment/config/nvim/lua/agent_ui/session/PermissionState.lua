local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')
local object = lazy('core.utils.object')
local core_list = lazy('core.utils.list')
local permission = require('agent_ui.types.permission')

local PermissionState = Object:extend()

PermissionState.MAX_DECISIONS = 200

function PermissionState:constructor()
  return { _grants = {}, _decisions = {}, _listeners = {} }
end

function PermissionState:subscribe(fn)
  local listener = { fn = fn }

  self._listeners[#self._listeners + 1] = listener

  return function()
    for i, candidate in ipairs(self._listeners) do
      if candidate == listener then table.remove(self._listeners, i) end
    end
  end
end

function PermissionState:_notify(kind, tool)
  for _, listener in ipairs(core_list.slice(self._listeners)) do
    pcall(listener.fn, kind, tool)
  end
end

function PermissionState:grant(tool)
  self._grants[tool] = permission.Grant({ tool = tool, time = Timer.now() })
  self:_notify('grant', tool)

  return self
end

function PermissionState:granted(tool)
  return self._grants[tool] ~= nil
end

function PermissionState:revoke(tool)
  if not self._grants[tool] then return false end

  self._grants[tool] = nil
  self:_notify('revoke', tool)

  return true
end

function PermissionState:grants()
  local out = {}

  for _, grant in pairs(self._grants) do
    out[#out + 1] = grant
  end

  table.sort(out, function(a, b)
    return a.tool < b.tool
  end)

  return out
end

function PermissionState:record(entry)
  local list = self._decisions

  list[#list + 1] = permission.Entry(object.extend({ time = Timer.now() }, entry))

  if #list > PermissionState.MAX_DECISIONS then table.remove(list, 1) end

  return self
end

function PermissionState:decisions()
  return core_list.slice(self._decisions)
end

return PermissionState
