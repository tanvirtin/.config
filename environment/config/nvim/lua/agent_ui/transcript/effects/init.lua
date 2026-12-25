local Timer = require('core.Timer')
local list = require('core.utils.list')
local Fades = require('agent_ui.transcript.effects.Fades')
local Bursts = require('agent_ui.transcript.effects.Bursts')
local Scroll = require('agent_ui.transcript.effects.Scroll')
local Flashes = require('agent_ui.transcript.effects.Flashes')
local Collapse = require('agent_ui.transcript.effects.Collapse')

local transcript_motion = {}

local effects = {}

function transcript_motion.unregister(id)
  for index, existing in ipairs(effects) do
    if existing.id == id then
      table.remove(effects, index)
      break
    end
  end

  return transcript_motion
end

function transcript_motion.register(effect)
  transcript_motion.unregister(effect.id)
  effects[#effects + 1] = effect

  return transcript_motion
end

function transcript_motion.effects()
  return list.slice(effects)
end

local function run(view, id)
  view.animator:start(id, function(now)
    return view.buffer:is_valid() and view.effects[id]:step(now)
  end, Timer.now())
end

function transcript_motion.attach(view)
  view.effects = {}

  for _, effect in ipairs(effects) do
    view.effects[effect.id] = effect.create(view)
  end

  return view
end

function transcript_motion.before(view, state)
  for _, effect in ipairs(effects) do
    local instance = view.effects[effect.id]

    if instance.before and instance:before(state) then run(view, effect.id) end
  end
end

function transcript_motion.settle(view)
  for _, effect in ipairs(effects) do
    local instance = view.effects[effect.id]

    if instance.observe and instance:observe() then run(view, effect.id) end
  end
end

function transcript_motion.reveal(view, row)
  if view.effects.fade:reveal(row) then run(view, 'fade') end
end

function transcript_motion.scroll(view, window, delta)
  if view.effects.scroll and view.effects.scroll:scroll(window, delta) then run(view, 'scroll') end
end

function transcript_motion.cancel_scroll(view)
  if view.effects and view.effects.scroll then view.effects.scroll:cancel() end
  if view.animator then view.animator:cancel('scroll') end
end

for _, effect in ipairs({
  {
    id = 'collapse',
    create = function(view)
      return Collapse(view)
    end,
  },
  {
    id = 'fade',
    create = function(view)
      return Fades(view.buffer, view)
    end,
  },
  {
    id = 'flash',
    create = function(view)
      return Flashes(view.buffer, view)
    end,
  },
  {
    id = 'burst',
    create = function(view)
      return Bursts(view)
    end,
  },
  {
    id = 'scroll',
    create = function(view)
      return Scroll(view)
    end,
  },
}) do
  transcript_motion.register(effect)
end

return transcript_motion
