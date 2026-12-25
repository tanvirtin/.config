local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')
local buffers = lazy('core.editor.buffers')
local events = lazy('agent_ui.types.events')
local permissions = lazy('agent_ui.permissions')
local session_store = lazy('agent_ui.session.store')

local EditCheckTime = Object:extend()

EditCheckTime.COMPLETED = 'completed'

EditCheckTime.READ_ONLY_CATEGORIES = { read = true, search = true, think = true, fetch = true }

function EditCheckTime:constructor()
  return { _dispose = nil }
end

function EditCheckTime.applies(event)
  return event.kind == events.KIND.tool_update
    and event.status == EditCheckTime.COMPLETED
    and not EditCheckTime.READ_ONLY_CATEGORIES[event.category]
    and permissions.tier(event.name) == nil
end

function EditCheckTime:cleanup()
  if self._dispose then self._dispose() end
  self._dispose = nil
end

function EditCheckTime:register_events()
  self:cleanup()
  self._dispose = session_store.on(session_store.EVENT.event, function(_, event)
    if EditCheckTime.applies(event) then Timer.defer(0, buffers.checktime) end
  end)

  return self
end

return EditCheckTime
