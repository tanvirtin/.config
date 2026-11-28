local tokens = require('ui.design.motion')
local palette = require('ui.design.color')

local breath = {}

breath.STEPS = palette.RAMP.breath.steps
breath.PERIOD = tokens.PERIOD.breath

function breath.step(now)
  return math.floor((now or 0) / (breath.PERIOD / breath.STEPS)) % breath.STEPS + 1
end

function breath.group(tint, now)
  return 'UiBreath' .. tint .. breath.step(now)
end

return breath
