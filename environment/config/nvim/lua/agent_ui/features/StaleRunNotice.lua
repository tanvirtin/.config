local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local console = lazy('core.console')
local object = lazy('core.utils.object')
local events = lazy('agent_ui.types.events')
local session_store = lazy('agent_ui.session.store')

local StaleRunNotice = Object:extend()

StaleRunNotice.COMMAND_WIDTH = 60

function StaleRunNotice:constructor()
  return { _dispose = nil }
end

function StaleRunNotice.applies(session, event)
  return event.kind == events.KIND.stop and event.reason ~= 'error' and session:idle()
end

function StaleRunNotice.message(run)
  local names = object.map(fs.basename, run.paths)

  return string.format(
    'Agent: `%s` ran while %s %s unsaved, so it saw the old text; :wa saves them',
    run.command:match('^[^\n]*'):sub(1, StaleRunNotice.COMMAND_WIDTH),
    table.concat(names, ', '),
    #names == 1 and 'was' or 'were'
  )
end

function StaleRunNotice:cleanup()
  if self._dispose then self._dispose() end
  self._dispose = nil
end

function StaleRunNotice:register_events()
  self:cleanup()
  self._dispose = session_store.on(session_store.EVENT.event, function(session, event)
    if not StaleRunNotice.applies(session, event) then return end

    local runs = session.audit:stale_runs()

    if #runs > 0 then console.notify(StaleRunNotice.message(runs[#runs]), 'warn') end
  end)

  return self
end

return StaleRunNotice
