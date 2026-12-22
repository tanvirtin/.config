local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')

local Admission = Object:extend()

function Admission:constructor(opts)
  return { store = opts.store, limit = opts.limit, _dispose = nil }
end

function Admission.awaiting(session)
  return session.awaiting_until ~= nil and Timer.now() < session.awaiting_until
end

function Admission._is_descendant(session, lead, by_key)
  local key = session.parent

  while key do
    if key == lead.key then return true end

    local up = by_key[key]

    key = up and up.parent
  end

  return false
end

function Admission:running(candidate)
  local sessions, by_key = {}, {}
  local count = 0

  self.store.each(function(session)
    sessions[#sessions + 1] = session

    if session.key then by_key[session.key] = session end
  end)

  for _, session in ipairs(sessions) do
    local lent = candidate and Admission.awaiting(session) and Admission._is_descendant(candidate, session, by_key)

    if session:running() and not lent then count = count + 1 end
  end

  return count
end

function Admission:allows(session)
  return session:running() or self:running(session) < self.limit()
end

function Admission:waiting()
  local waiting = {}

  self.store.each(function(session)
    if session:idle() and session.prompts:size() > 0 then waiting[#waiting + 1] = session end
  end)

  table.sort(waiting, function(a, b)
    return a.prompts:since() < b.prompts:since()
  end)

  return waiting
end

function Admission:release()
  for _, session in ipairs(self:waiting()) do
    if self:running(session) < self.limit() then session.prompts:drain() end
  end
end

function Admission:register_events()
  local function later()
    Timer.schedule(function()
      self:release()
    end)
  end

  local on = self.store.on
  local names = self.store.EVENT

  local stop = on(names.event, function(_, event)
    if event.kind == 'stop' then later() end
  end)
  local close = on(names.close, later)

  self._dispose = function()
    stop()
    close()
  end

  return self
end

function Admission:cleanup()
  if self._dispose then self._dispose() end

  self._dispose = nil
end

return Admission
