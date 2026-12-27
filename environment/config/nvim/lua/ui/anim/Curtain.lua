local Object = require('core.Object')
local Window = require('core.editor.Window')
local highlight = require('core.editor.highlight')
local Float = require('ui.anim.Float')

local Curtain = Object:extend()

Curtain.GROUP = 'UiAnimCurtain'
Curtain.Z = 260

function Curtain:constructor(spec, track)
  highlight.set(Curtain.GROUP, { bg = spec.color or '#000000' })

  local width, height = Window.screen_width(), Window.screen_height()

  local float = Float({ width = width, height = height - 1, z = Curtain.Z, normal = Curtain.GROUP, blend = 100 })

  return { float = float, track = track }
end

function Curtain:duration()
  return self.track:duration()
end

function Curtain:update(ms)
  self.float:set_blend(self.track:at(ms))
end

function Curtain:destroy()
  self.float:close()
end

return Curtain
