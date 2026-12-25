local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('agent_ui.async')
local events = lazy('agent_ui.types.events')

local AskGate = Object:extend()

function AskGate:constructor(session, hooks)
  return {
    session = session,
    hooks = hooks or {},
    entries = {},
    pending = {},
  }
end

function AskGate:_remove(entry)
  if not self.pending[entry] then return false end

  self.pending[entry] = nil
  for index, candidate in ipairs(self.entries) do
    if candidate == entry then
      table.remove(self.entries, index)
      break
    end
  end

  return true
end

function AskGate:has_pending()
  return #self.entries > 0
end

function AskGate:get_entries()
  local out = {}

  for index, entry in ipairs(self.entries) do
    out[index] = entry
  end

  return out
end

function AskGate:enqueue(entry)
  self.pending[entry] = true
  self.entries[#self.entries + 1] = entry
end

function AskGate:resume()
  local session = self.session
  local index = 1

  while index <= #self.entries do
    local entry = self.entries[index]
    if entry.decided then
      if session.endpoint_pool and session.admit and not session.admit(session) then return end
      self:_remove(entry)
      if self.hooks.deliver then self.hooks.deliver(entry) end
    else
      index = index + 1
    end
  end
end

function AskGate:resolve(entry, value, opts)
  if entry.answer.done or entry.dismissed or entry.decided then return false end

  entry.decided = true
  entry.decision = value
  entry.decision_opts = opts
  entry.dismiss = nil
  entry.refresh = nil
  self:resume()
  if not entry.answer.done then self.session:notify({ kind = events.NOTICE.waiting }) end

  return true
end

function AskGate:cancel(entry, opts)
  if not self:_remove(entry) then return false end

  entry.dismissed = true
  local dismiss = entry.dismiss
  entry.dismiss = nil
  entry.refresh = nil
  if self.hooks.cancel then self.hooks.cancel(entry, opts) end
  if dismiss then pcall(dismiss) end

  return true
end

function AskGate:dismiss_all()
  local dismissed = false

  for _, entry in ipairs(self:get_entries()) do
    if self:_remove(entry) then
      entry.dismissed = true
      dismissed = true
      local dismiss = entry.dismiss
      entry.dismiss = nil
      entry.refresh = nil
      if dismiss then pcall(dismiss) end
    end
  end

  if dismissed then self.session:notify({ kind = events.NOTICE.waiting }) end

  async.drain()
end

function AskGate:cancel_all(opts)
  for _, entry in ipairs(self:get_entries()) do
    self:cancel(entry, opts)
  end

  async.drain()
end

return AskGate
