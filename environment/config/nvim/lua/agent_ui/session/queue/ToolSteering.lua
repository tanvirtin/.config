local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('agent_ui.async')
local events = lazy('agent_ui.types.events')

local ToolSteering = Object:extend()

ToolSteering.NAME = 'tool'

ToolSteering.NOTE = table.concat({
  '<steer>',
  'This arrived while you were working. Take it into account now, before you go on:',
  '%s',
  '</steer>',
}, '\n')

function ToolSteering:constructor(session)
  return { session = session, connection = session.connection, pending = {}, waiting = {} }
end

function ToolSteering:is_waiting(event)
  return event ~= nil and self.waiting[event] == true
end

function ToolSteering:steer(text, context, event)
  local delivered = async.Future.new()

  if event then self.waiting[event] = true end
  self.pending[#self.pending + 1] = { text = text, context = context, event = event, delivered = delivered }

  return delivered
end

function ToolSteering:_redraw()
  local log = self.session.log

  if log then log:reindex() end
  self.session:notify({ kind = events.NOTICE.reset })
end

function ToolSteering:take()
  local items = self.pending
  local notes = {}

  self.pending = {}

  for _, item in ipairs(items) do
    notes[#notes + 1] = string.format(ToolSteering.NOTE, item.text)
    if item.event then self.waiting[item.event] = nil end
    item.delivered:set_result(true)
  end

  if #items > 0 then self:_redraw() end

  return notes
end

function ToolSteering:settle()
  local items = self.pending

  self.pending = {}

  for _, item in ipairs(items) do
    if item.event then self.waiting[item.event] = nil end
    self.session.prompts:unsteer(item.event, item.text, item.context)
    item.delivered:set_result(false)
  end
end

return ToolSteering
