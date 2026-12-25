local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local client = lazy('agent_ui.client')
local display = lazy('agent_ui.ui.display')

local inbox = { seen = {} }

function inbox.read(session)
  local at = math.max(Timer.now(), session.turn_ended or 0)

  session.read_at = at
  inbox.seen[session.key] = at
end

function inbox.unread(session)
  local ended = session.turn_ended

  if not ended or session:running() then return false end

  if display.showing(session) then
    inbox.read(session)

    return false
  end

  local seen = math.max(session.read_at or 0, inbox.seen[session.key] or 0)

  return ended > seen
end

function inbox.watch()
  if inbox._unwatch then return inbox._unwatch end

  inbox._unwatch = client.on({ 'event', 'close' }, function(session, update)
    if update == nil then
      inbox.seen[session.key] = nil
    elseif update.kind == 'stop' and display.showing(session) then
      inbox.read(session)
    end
  end)

  return inbox._unwatch
end

return inbox
