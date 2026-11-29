local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('harness.async')

local ToolSteering = Object:extend()

ToolSteering.NAME = 'tool'

ToolSteering.NOTE = table.concat({
  '<steer>',
  'This arrived while you were working. Take it into account now, before you go on:',
  '%s',
  '</steer>',
}, '\n')

function ToolSteering:constructor(session)
  return { session = session, connection = session.connection, pending = {} }
end

function ToolSteering:steer(text, context, event)
  local delivered = async.Future.new()

  self.pending[#self.pending + 1] = { text = text, context = context, event = event, delivered = delivered }

  return delivered
end

function ToolSteering:take()
  local items = self.pending
  local notes = {}

  self.pending = {}

  for _, item in ipairs(items) do
    notes[#notes + 1] = string.format(ToolSteering.NOTE, item.text)
    item.delivered:set_result(true)
  end

  return notes
end

function ToolSteering:settle()
  local items = self.pending

  self.pending = {}

  for _, item in ipairs(items) do
    self.session.prompts:unsteer(item.event, item.text, item.context)
    item.delivered:set_result(false)
  end
end

return ToolSteering
