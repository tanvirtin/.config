local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local Object = lazy('core.Object')
local events = lazy('agent_ui.types.events')

local Subagents = Object:extend()

Subagents.FIELDS = { 'title', 'description', 'state', 'stop' }
Subagents.ACTIVE = { running = true, active = true, working = true, in_progress = true }
Subagents.LIFECYCLE = { active = 'active', settled = 'settled' }

function Subagents.is_active(child)
  return child ~= nil and Subagents.ACTIVE[child.state] == true
end

function Subagents:constructor(session)
  return { session = session, children = {}, seen = {}, _lifecycle = {} }
end

function Subagents:_watch(child)
  local watch = self.session.watch

  if not watch or self._lifecycle[child.id] == Subagents.LIFECYCLE.settled then return end

  child.done = nil
  self._lifecycle[child.id] = Subagents.LIFECYCLE.active
  watch:open('subagent', child.id, { title = child.title, description = child.description })
end

function Subagents:_settle(child, stop)
  local watch = self.session.watch

  if not watch or self._lifecycle[child.id] == Subagents.LIFECYCLE.settled then return end

  child.done = true
  self._lifecycle[child.id] = Subagents.LIFECYCLE.settled
  watch:settle('subagent', child.id, { stop = stop, summary = child.summary })
end

function Subagents:_on_event(child, event)
  local session = self.session

  if session.is_state_event(event) then return end

  self.seen[child.id] = Timer.now()

  if event.kind == events.KIND.delegation then
    child.tool = event.message or child.tool
    return session:notify({ kind = events.KIND.subagent })
  end

  if event.kind == events.KIND.message then child.summary = event.text end

  if event.kind == events.KIND.stop then self:_settle(child, event.reason) end

  event.parent = event.parent or child.tool
  child.tool = child.tool or event.parent

  session:handle(event)
end

function Subagents:_follow(child)
  local session = self.session

  if not (session.connection and session.connection.attach) then return end

  session.connection:attach(child.id, {
    event = function(event)
      self:_on_event(child, event)
    end,
    permission = function(request)
      return session.permissions:request(request)
    end,
    elicitation = function(request)
      return session.elicitations:request(request)
    end,
    elicitation_complete = function(id)
      session.elicitations:complete(id)
    end,
  })
end

function Subagents:apply(event)
  local child = self.children[event.child]

  self.seen[event.child] = Timer.now()

  if not child then
    child = { id = event.child }
    self.children[event.child] = child
    self:_follow(child)
  end

  for _, key in ipairs(Subagents.FIELDS) do
    if event[key] ~= nil then child[key] = event[key] end
  end

  if event.state and Subagents.ACTIVE[event.state] then
    child.done = nil
    self._lifecycle[child.id] = Subagents.LIFECYCLE.active
    self:_watch(child)
  elseif event.state then
    self:_settle(child, child.stop)
  else
    self:_watch(child)
  end
end

function Subagents:summary(now)
  local active, quiet = 0, 0

  for id, child in pairs(self.children) do
    if child.tool and Subagents.is_active(child) then
      active = active + 1
      quiet = math.max(quiet, (now or Timer.now()) - (self.seen[id] or now or Timer.now()))
    end
  end

  return { active = active, quiet = quiet }
end

function Subagents:reattach()
  for _, child in pairs(self.children) do
    if self._lifecycle[child.id] ~= Subagents.LIFECYCLE.settled then self:_follow(child) end
  end
end

function Subagents:detach_all()
  local connection = self.session.connection

  for id in pairs(self.children) do
    if connection.detach then connection:detach(id) end
  end
end

return Subagents
