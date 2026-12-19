local clock = require('ui.clock')
local Object = require('core.Object')
local list = require('core.utils.list')

local Animator = Object:extend()

local serial = 0

function Animator:constructor(on_error, visible)
  serial = serial + 1

  return {
    key = 'agent_ui.transcript.effects.Animator:' .. serial,
    animations = {},
    order = {},
    on_error = on_error,
    visible = visible,
  }
end

function Animator:count()
  return #self.order
end

function Animator:is_running()
  return clock.has(self.key)
end

function Animator:shown()
  if not self.visible then return true end

  local ok, visible = pcall(self.visible)

  return ok and visible == true
end

function Animator:fail(err)
  self.animations, self.order = {}, {}

  if self.on_error then self.on_error(err) end
end

function Animator:add(key, step)
  if self.animations[key] == nil then self.order[#self.order + 1] = key end

  self.animations[key] = step

  if not clock.has(self.key) then
    clock.add(self.key, function(now)
      self:step(self:shown() and now or math.huge)

      return #self.order > 0
    end, {
      on_error = function(err)
        self:fail(err)
      end,
    })
  end

  return self
end

function Animator:start(key, step, now)
  self:add(key, step)

  local ok, keep = pcall(step, now)

  if self.animations[key] ~= step then return self end

  if not ok then
    clock.remove(self.key)
    self:fail(keep)
  elseif not keep then
    self:cancel(key)
  end

  return self
end

function Animator:cancel(key)
  if self.animations[key] == nil then return end

  self.animations[key] = nil

  for i, name in ipairs(self.order) do
    if name == key then
      table.remove(self.order, i)
      break
    end
  end

  if #self.order == 0 then clock.remove(self.key) end
end

function Animator:step(now)
  for _, key in ipairs(list.slice(self.order)) do
    local animation = self.animations[key]

    if animation and not animation(now) and self.animations[key] == animation then self:cancel(key) end
  end
end

function Animator:close()
  self.animations, self.order = {}, {}
  clock.remove(self.key)
end

return Animator
