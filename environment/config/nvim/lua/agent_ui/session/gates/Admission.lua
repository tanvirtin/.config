local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')

local Admission = Object:extend()

function Admission:constructor(opts)
  return {
    store = opts.store,
    limit = opts.limit,
    pool_of = opts.pool_of,
    pool_limit = opts.pool_limit,
    _leases = setmetatable({}, { __mode = 'k' }),
    _dispose = nil,
  }
end

function Admission.awaiting(session)
  return session.awaiting_until ~= nil and Timer.now() < session.awaiting_until
end

function Admission:is_lent(session)
  return (self._leases[session] or 0) > 0 or Admission.awaiting(session)
end

function Admission:reserve_lease(session)
  if not session then
    return function() end
  end

  self._leases[session] = (self._leases[session] or 0) + 1
  local released = false

  return function()
    if released then return end
    released = true
    local remaining = (self._leases[session] or 1) - 1
    self._leases[session] = remaining > 0 and remaining or nil
  end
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

function Admission._has_pending_ask(session)
  if session.has_pending_asks and session:has_pending_asks() then return true end
  if session.pending and next(session.pending) ~= nil then return true end
  if session.elicitations and session.elicitations.has_pending and session.elicitations:has_pending() then
    return true
  end

  return false
end

function Admission:_count_running(candidate)
  local sessions, by_key = {}, {}
  local count, active = 0, 0
  local pool = candidate and self.pool_of and self.pool_of(candidate)

  self.store.each(function(session)
    sessions[#sessions + 1] = session

    if session.key then by_key[session.key] = session end
  end)

  for _, session in ipairs(sessions) do
    local lent = candidate and self:is_lent(session) and Admission._is_descendant(candidate, session, by_key)

    if session:running() and not lent then
      count = count + 1
      if
        pool
        and session ~= candidate
        and self.pool_of(session) == pool
        and not Admission._has_pending_ask(session)
        and (not session.waiting or #session:waiting() == 0)
      then
        active = active + 1
      end
    end
  end

  return { count = count, active = active, pool = pool }
end

function Admission:running(candidate)
  return self:_count_running(candidate).count
end

function Admission:allows(session)
  local running = session:running()
  if running and not Admission._has_pending_ask(session) then return true end
  local packed = self:_count_running(session)
  local count, active, pool = packed.count, packed.active, packed.pool
  return (running or count < self.limit()) and (not pool or active < self.pool_limit(pool, session))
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
  self.store.each(function(session)
    if session:running() and Admission._has_pending_ask(session) then
      if session.permissions and session.permissions.resume then session.permissions:resume() end
      if session.elicitations and session.elicitations.resume then session.elicitations:resume() end
    end
  end)

  for _, session in ipairs(self:waiting()) do
    if self:allows(session) then session.prompts:drain() end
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
    if event.kind == 'stop' or event.kind == 'waiting' or event.kind == 'permission' or event.kind == 'elicitation' then
      later()
    end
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
