local Timer = require('core.Timer')
local Object = require('core.Object')

---@class core.TextBatch : core.Object
---@field chunks string[]
---@field timer? core.Timer
---@field deliver fun(text: string)
local TextBatch = Object:extend()
local FRAME_MS = 16

function TextBatch:constructor(deliver)
  return { chunks = {}, deliver = deliver }
end

function TextBatch:push(text)
  if text == '' then return end

  self.chunks[#self.chunks + 1] = text
  if self.timer then return end

  local timer = Timer()
  self.timer = timer
  timer:after(FRAME_MS, function()
    if self.timer == timer then self:flush() end
  end)
end

function TextBatch:flush()
  if not self.timer then return end

  self.timer:close()
  self.timer = nil

  local text = table.concat(self.chunks)
  self.chunks = {}
  self.deliver(text)
end

function TextBatch:close()
  if self.timer then
    self.timer:close()
    self.timer = nil
  end

  self.chunks = {}
end

return TextBatch
