local Object = require('core.Object')
local EVENT = require('agent_ui.types.events').KIND

local TurnIndex = Object:extend()

function TurnIndex:constructor()
  return {
    starts = { 1 },
    prompts = {},
    updates = {},
    homes = {},
    kids = {},
    late = {},
    usage = nil,
    plan = nil,
    count = 0,
    epoch = 0,
  }
end

TurnIndex.NESTED = { [EVENT.message] = true, [EVENT.thought] = true }

function TurnIndex:_home_of(event)
  return event.parent and self.homes[event.parent] or self.starts[#self.starts]
end

function TurnIndex:_adopt(event, i)
  local home = event.parent and self.homes[event.parent]

  if not home then return end

  local kids = self.kids[event.parent]

  if not kids then
    kids = {}
    self.kids[event.parent] = kids
  end

  kids[#kids + 1] = i

  if home ~= self.starts[#self.starts] then self.late[#self.late + 1] = home end
end

function TurnIndex:add(list, i)
  local event = list[i]
  local kind = event.kind

  if (kind == EVENT.prompt or kind == EVENT.user) and not event.steered then
    self.prompts[#self.prompts + 1] = i
    if i > 1 then self.starts[#self.starts + 1] = i end
  elseif kind == EVENT.usage and not event.parent then
    self.usage = event
  elseif kind == EVENT.plan then
    self.plan = { index = i, turn = #self.starts, entries = event.entries or {} }
  elseif kind == EVENT.tool_call then
    self.homes[event.id] = self:_home_of(event)
    self:_adopt(event, i)
  elseif kind == EVENT.tool_update then
    local updates = self.updates[event.id]

    if not updates then
      updates = {}
      self.updates[event.id] = updates
    end

    updates[#updates + 1] = i

    local home = self.homes[event.id]

    if home and home ~= self.starts[#self.starts] then self.late[#self.late + 1] = home end

    self:_adopt(event, i)
  elseif TurnIndex.NESTED[kind] then
    self:_adopt(event, i)
  end

  self.count = i

  return self
end

function TurnIndex:rebuild(list)
  self.starts, self.prompts, self.updates, self.homes, self.kids, self.late = { 1 }, {}, {}, {}, {}, {}
  self.usage, self.plan = nil, nil
  self.epoch = self.epoch + 1

  for i = 1, #list do
    self:add(list, i)
  end

  self.count = #list

  return self
end

function TurnIndex:get_turn_start()
  return self.prompts[#self.prompts] or 1
end

function TurnIndex:fresh(list)
  return self.count == #list
end

function TurnIndex.of(list, index)
  if index and index:fresh(list) then return index end

  return TurnIndex():rebuild(list)
end

return TurnIndex
