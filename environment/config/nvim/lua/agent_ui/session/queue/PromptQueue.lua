local lazy = require('core.lazy')

local Object = lazy('core.Object')
local console = lazy('core.console')
local object = lazy('core.utils.object')
local events = lazy('agent_ui.types.events')
local content = lazy('agent_ui.types.content')

local PromptQueue = Object:extend()

PromptQueue.BUSY = 'no free turn slot; queued until a running turn ends'

local queued = 0

function PromptQueue:_item(text, context, opts)
  queued = queued + 1
  return { text = text, context = context, opts = opts or {}, order = queued }
end

function PromptQueue:constructor(session)
  return { session = session, items = {} }
end

function PromptQueue:_changed()
  self.session:notify({ kind = events.NOTICE.queue })
end

function PromptQueue:queued()
  return object.map(function(item)
    return item.text
  end, self.items)
end

function PromptQueue:size()
  return #self.items
end

function PromptQueue:since()
  return self.items[1] and self.items[1].order or math.huge
end

function PromptQueue:take_all()
  local texts = object.map(function(item)
    return item.opts.draft or item.text
  end, self.items)

  for i = #self.items, 1, -1 do
    self.items[i] = nil
  end

  if #texts > 0 then self:_changed() end

  return texts
end

function PromptQueue:drain()
  local session = self.session

  if not session:idle() or #self.items == 0 then return end

  local next = table.remove(self.items, 1)

  self:_changed()

  local _, err = session:prompt(next.text, next.context, next.opts)

  if err then
    table.insert(self.items, 1, next)
    self:_changed()

    if err ~= PromptQueue.BUSY then console.warn('Agent: could not send the queued message: ' .. tostring(err)) end
  end
end

function PromptQueue:dismiss(slot, id)
  local item = self.items[slot]
  if not item or tostring(item.order) ~= id then return false end

  table.remove(self.items, slot)
  self:_changed()
  return true
end

function PromptQueue:promote(slot)
  local item = self.items[slot]

  if not item then return false end

  table.remove(self.items, slot)
  table.insert(self.items, 1, item)
  self:_changed()

  return true
end

function PromptQueue:enqueue(text, context, opts)
  self.items[#self.items + 1] = self:_item(text, context, opts)
  self:_changed()

  if self.session:idle() then self:drain() end

  return self
end

function PromptQueue:steer(text, context)
  local session = self.session

  if not session:running() then
    self:enqueue(text, context)
    return nil
  end

  session:emit(events.prompt(text, { steered = true, selections = content.labels(context) }))

  return session:steering():steer(text, context, session.history[#session.history])
end

function PromptQueue:unsteer(event, text, context)
  local session = self.session

  if event then event.steered = nil end
  if session.log then session.log:reindex() end
  session:notify({ kind = events.NOTICE.reset })

  if session:running() then
    self.items[#self.items + 1] = self:_item(text, context, { shown = true })
    self:_changed()
  else
    session:prompt(text, context, { shown = true })
  end
end

return PromptQueue
