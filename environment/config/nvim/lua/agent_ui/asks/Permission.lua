local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local object = lazy('core.utils.object')
local ASK = require('agent_ui.types.events').ASK
local presenter = lazy('agent_ui.asks.presenter')
local permission = require('agent_ui.types.permission')

local Permission = Object:extend()

function Permission.ask(request)
  return presenter.present(request.session, Permission(request))
end

Permission.FLEET_ALWAYS = 'Allow always (whole fleet)'

function Permission.choices_for(request)
  local choices = client.permission_choices(request)
  local session = request.session

  if not (session and session.parent) then return choices end

  return object.map(function(choice)
    if choice.kind ~= permission.DECISION.allow_always or choice.option then return choice end

    return object.extend(choice, { label = Permission.FLEET_ALWAYS })
  end, choices)
end

function Permission:constructor(request)
  return {
    kind = ASK.permission,
    request = request,
    session = request.session,
    future = async.Future(),
    text = client.describe_permission(request),
    tool = request.tool,
    choices = Permission.choices_for(request),
  }
end

function Permission:is_open()
  return not self.future.done
end

function Permission:refresh()
  if not self:is_open() then return self end

  self.choices = Permission.choices_for(self.request)

  return self
end

function Permission:choice(key)
  local selected
  for _, choice in ipairs(self.choices) do
    if choice.key == key then return choice end
    if choice.kind == key then
      if selected then return nil end
      selected = choice
    end
  end

  return selected
end

function Permission:answer(key)
  local chosen = self:choice(key)

  if not chosen then return false end

  self.future:set_result(permission.Decision({ kind = chosen.kind, option = chosen.option }))
  async.drain()

  return true
end

function Permission:dismiss()
  self.future:set_result(permission.decision(permission.DECISION.cancelled))
  async.drain()

  return self
end

return Permission
