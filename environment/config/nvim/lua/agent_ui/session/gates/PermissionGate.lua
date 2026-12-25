local lazy = require('core.lazy')

local Object = lazy('core.Object')
local console = lazy('core.console')
local async = lazy('agent_ui.async')
local events = lazy('agent_ui.types.events')
local permission = require('agent_ui.types.permission')
local PermissionState = require('agent_ui.session.gates.PermissionState')

local DECISION = permission.DECISION

local PermissionGate = Object:extend()

function PermissionGate:constructor(session, grants)
  local state = grants or PermissionState()
  local gate

  gate = {
    session = session,
    pending = {},
    state = state,
    _unsubscribe = state:subscribe(function(kind)
      if gate then gate:handle_state_change(kind) end
    end),
  }

  return gate
end

function PermissionGate:close()
  if self._unsubscribe then self._unsubscribe() end
  self._unsubscribe = nil
end

function PermissionGate:_label_of(choices, decision)
  for _, choice in ipairs(choices or {}) do
    if decision.option and choice.option == decision.option then return choice.label end
  end

  for _, choice in ipairs(choices or {}) do
    if choice.kind == decision.kind then return choice.label end
  end
end

function PermissionGate:_answer(pending)
  local session = self.session
  local decision = pending.decision
  local allowed = permission.allows(decision)

  self.pending[pending] = nil
  if pending.grant and allowed then
    self._answering = true
    local ok, err = pcall(self.state.grant, self.state, pending.grant)
    self._answering = nil
    if not ok then error(err, 0) end
  end
  if pending.notified then session:notify({ kind = events.NOTICE.waiting }) end
  local recorded_kind = pending.grant and allowed and DECISION.allow_always or decision.kind
  local label = not (pending.grant and allowed) and self:_label_of(pending.choices, decision) or nil
  self.state:record({
    tool = pending.tool,
    kind = recorded_kind,
    title = pending.title,
    label = label,
  })
  session:notify({ kind = events.NOTICE.permissions })
  session:record_permission(pending.tool, allowed)
  session:emit(events.permission(pending.tool, allowed, { id = pending.id }))
  pending.answer:set_result(decision)
end

function PermissionGate:resume()
  local session = self.session
  for pending in pairs(self.pending) do
    if pending.decision then
      if session.endpoint_pool and session.admit and not session.admit(session) then return end
      self:_answer(pending)
    end
  end
end

function PermissionGate:_cancel(pending)
  if not self.pending[pending] then return end

  self.pending[pending] = nil
  pending.dismissed = true
  if pending.dismiss then pcall(pending.dismiss) end
  self.state:record({ tool = pending.tool, kind = DECISION.cancelled, title = pending.title })
  self.session:emit(events.permission(pending.tool, false, { id = pending.id, cancelled = true }))
  pending.answer:set_result(permission.decision(DECISION.cancelled))
end

function PermissionGate:_build_cancel(pending)
  return function()
    self:_cancel(pending)
    async.drain()
  end
end

function PermissionGate:request(request)
  local session = self.session
  local tool = request.tool
  local answer = async.Future.new()
  local pending = {
    tool = tool,
    answer = answer,
    id = request.id,
    title = request.title,
    category = request.category,
    input = request.input,
    choices = request.choices,
  }

  local function decide(value)
    if answer.done or pending.dismissed or pending.decision then return end

    pending.decision = permission.decision(value)
    pending.dismiss = nil
    self:resume()
    if not answer.done then session:notify({ kind = events.NOTICE.waiting }) end
  end

  self.pending[pending] = true
  answer.cancel = self:_build_cancel(pending)

  local ok, decision = pcall(session.approve, {
    tool = tool,
    id = request.id,
    title = request.title,
    category = request.category,
    input = request.input,
    choices = request.choices,
    session = session,
    grants = self.state,
    defer_grant = function(key)
      if self.pending[pending] then pending.grant = key end
    end,
  })

  if not ok then
    console.warn('Agent: permission check failed for ' .. tostring(tool) .. ': ' .. tostring(decision))
    decide(DECISION.reject_once)
  elseif async.is_awaitable(decision) and not decision.done then
    pending.notified = true
    pending.dismiss = decision.dismiss
    pending.refresh = decision.refresh
    session:notify({ kind = events.NOTICE.waiting })
    async.detach(function()
      local value, err = async.await(decision)
      if err then console.warn('Agent: permission check failed for ' .. tostring(tool) .. ': ' .. tostring(err)) end
      decide(not err and value or DECISION.reject_once)
    end)
  elseif async.is_awaitable(decision) then
    if decision.err ~= nil then
      console.warn('Agent: permission check failed for ' .. tostring(tool) .. ': ' .. tostring(decision.err))
    end
    decide(decision.err == nil and decision.result or DECISION.reject_once)
  else
    decide(decision)
  end

  return answer
end

function PermissionGate:reconcile()
  local session = self.session
  local approve = session.approve

  if type(approve) ~= 'table' or type(approve.check_auto) ~= 'function' then return end

  local waiting = {}
  for pending in pairs(self.pending) do
    if not pending.decision and not pending.dismissed then waiting[#waiting + 1] = pending end
  end

  local resolved = false
  for _, pending in ipairs(waiting) do
    if self.pending[pending] and not pending.decision and not pending.dismissed then
      local ok, decision = pcall(approve.check_auto, approve, {
        tool = pending.tool,
        id = pending.id,
        title = pending.title,
        category = pending.category,
        input = pending.input,
        choices = pending.choices,
        session = session,
        grants = self.state,
      })

      if ok and decision ~= nil then
        resolved = true
        pending.decision = permission.decision(decision)
        local dismiss = pending.dismiss
        pending.dismiss = nil
        pending.refresh = nil
        if dismiss then pcall(dismiss) end
        self:resume()
        if not pending.answer.done then session:notify({ kind = events.NOTICE.waiting }) end
      elseif pending.refresh then
        pcall(pending.refresh)
      end
    end
  end

  if resolved then async.drain() end
end

function PermissionGate:handle_state_change(kind)
  if kind == 'grant' then self:reconcile() end
  if not self._answering then self.session:notify({ kind = events.NOTICE.permissions }) end
end

function PermissionGate:waiting()
  local out = {}

  for pending in pairs(self.pending) do
    if not pending.decision then
      out[#out + 1] = { kind = events.ASK.permission, tool = pending.tool, id = pending.id, title = pending.title }
    end
  end

  return out
end

function PermissionGate:dismiss_all()
  local dismissed = false

  for pending in pairs(self.pending) do
    self.pending[pending] = nil
    pending.dismissed = true
    dismissed = true
    if pending.dismiss then pcall(pending.dismiss) end
  end

  if dismissed then self.session:notify({ kind = events.NOTICE.waiting }) end

  async.drain()
end

function PermissionGate:cancel_all()
  for pending in pairs(self.pending) do
    self:_cancel(pending)
  end

  async.drain()
end

function PermissionGate:grants()
  return self.state:grants()
end

function PermissionGate:revoke(tool)
  return self.state:revoke(tool)
end

function PermissionGate:decisions()
  return self.state:decisions()
end

return PermissionGate
