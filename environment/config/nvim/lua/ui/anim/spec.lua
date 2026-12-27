local list = require('core.utils.list')
local object = require('core.utils.object')
local Window = require('core.editor.Window')
local Camera = require('ui.anim.Camera')
local Curtain = require('ui.anim.Curtain')
local Layer = require('ui.anim.Layer')
local Particles = require('ui.anim.Particles')
local Shape = require('ui.anim.Shape')
local Sprite = require('ui.anim.Sprite')
local Stage = require('ui.anim.Stage')
local TextFx = require('ui.anim.TextFx')
local Track = require('ui.anim.Track')
local presets = require('ui.anim.presets')

local spec = {}

spec.MAX_ACTORS = 24
spec.TYPES = { 'sprite', 'emitter', 'shape', 'text', 'camera', 'curtain' }

function spec._fail_actor(index, message)
  error(string.format('actor %d: %s', index, message), 0)
end

function spec._get_axis_size(name)
  if name == 'y' then return Window.screen_height() - 1 end

  return Window.screen_width()
end

function spec._resolve_dimension(value, name)
  if type(value) == 'number' then return value end

  local percent = type(value) == 'string' and value:match('^(%-?%d+%.?%d*)%%$')

  if percent then return math.floor(spec._get_axis_size(name) * tonumber(percent) / 100 + 0.5) end

  error(string.format('%s is not a number or a percentage like "50%%"', object.inspect(value)), 0)
end

function spec._resolve_point(value, what)
  if type(value) ~= 'table' or #value ~= 2 then error(what .. ' must be [x, y]', 0) end

  return { spec._resolve_dimension(value[1], 'x'), spec._resolve_dimension(value[2], 'y') }
end

function spec._resolve_keyframes(raw, name)
  return object.map(function(key)
    if type(key) ~= 'table' then error('a keyframe is [ms, value] or [ms, value, ease]', 0) end

    return { key[1], spec._resolve_dimension(key[2], name), key[3] }
  end, raw)
end

function spec._build_tracks(actor, at)
  local tracks = {}

  for _, name in ipairs({ 'x', 'y' }) do
    if actor[name] then tracks[name] = Track(spec._resolve_keyframes(actor[name], name)) end
  end

  if actor.to then
    local to = spec._resolve_point(actor.to, 'to')
    local from_ms, ms = actor.from_ms or 0, actor.ms or 800
    local ease = actor.ease or 'in_out'

    tracks.x = tracks.x or Track({ { from_ms, at[1] }, { from_ms + ms, to[1], ease } })
    tracks.y = tracks.y or Track({ { from_ms, at[2] }, { from_ms + ms, to[2], ease } })
  end

  if type(actor.blend) == 'table' then tracks.blend = Track(actor.blend) end

  if actor.fade then
    local fade_ms = actor.fade_ms or 400
    local last = actor.ms and (actor.from_ms or 0) + actor.ms or actor.life_ms or 1500
    local frames

    if actor.fade == 'in' or actor.fade == 'inout' then
      frames = { { 0, 100 }, { fade_ms, 0 } }
    else
      frames = { { 0, 0 } }
    end

    if actor.fade == 'out' or actor.fade == 'inout' then
      list.extend(frames, { { math.max(last - fade_ms, fade_ms), 0 }, { last, 100 } })
    end

    tracks.blend = Track(frames)
  end

  return tracks
end

local BUILD = {}

function BUILD.sprite(actor)
  if not actor.lines and not actor.frames then error('a sprite needs lines or frames', 0) end

  local at = spec._resolve_point(actor.at or { '50%', '50%' }, 'at')
  local copy = object.extend(actor, { at = at, blend = type(actor.blend) == 'number' and actor.blend or nil })

  return Sprite(copy, spec._build_tracks(actor, at))
end

function BUILD.shape(actor, _, layer)
  if not layer then error('shapes need a terminal that speaks the kitty graphics protocol, outside tmux', 0) end

  local at = spec._resolve_point(actor.at or { '50%', '50%' }, 'at')
  local copy = object.extend(actor, { at = at })
  local tracks = spec._build_tracks(object.extend(actor, { blend = false, fade = false }), at)

  if actor['end'] then
    local last = spec._resolve_point(actor['end'], 'end')

    copy.x2, copy.y2 = copy.x2 or last[1], copy.y2 or last[2]
  end

  for _, name in ipairs({ 'x2', 'y2' }) do
    if type(copy[name]) == 'table' then copy[name] = spec._resolve_keyframes(copy[name], name:sub(1, 1)) end
  end

  return Shape(copy, tracks, layer)
end

function BUILD.emitter(actor, scene_ms, layer)
  local copy = object.extend(actor, { at = spec._resolve_point(actor.at or { '50%', '50%' }, 'at') })

  if copy.spread then copy.spread = spec._resolve_dimension(copy.spread, 'x') end
  if copy.rate and copy.rate > 0 and not copy.stop_ms then copy.stop_ms = scene_ms end

  return Particles(copy, layer)
end

function BUILD.text(actor)
  if not object.contains(TextFx.EFFECTS, actor.effect) then
    error(string.format('unknown text effect %s (%s)', tostring(actor.effect), table.concat(TextFx.EFFECTS, ', ')), 0)
  end

  return TextFx(actor, Window.get_current())
end

function BUILD.camera(actor)
  return Camera(actor, Window.get_current())
end

function BUILD.curtain(actor)
  local blend = actor.blend

  if type(blend) == 'number' then blend = { { 0, blend } } end
  if not blend then error('a curtain needs blend: [[ms, 0-100], ...] (100 is invisible)', 0) end

  return Curtain(actor, Track(blend))
end

function spec.expand(scene)
  if type(scene) ~= 'table' then error('a scene is an object: { preset } or { actors: [...] }', 0) end

  if not scene.preset then return scene end

  local base = presets[scene.preset]

  if type(base) ~= 'table' then
    error(string.format('unknown preset %s (%s)', tostring(scene.preset), table.concat(presets.names(), ', ')), 0)
  end

  local expanded = object.deep_copy(base)

  for key, value in pairs(scene) do
    if key ~= 'preset' and key ~= 'actors' then expanded[key] = value end
  end

  for _, extra in ipairs(scene.actors or {}) do
    expanded.actors[#expanded.actors + 1] = extra
  end

  if scene.at then
    for _, actor in ipairs(expanded.actors) do
      if actor.type == 'emitter' or actor.type == 'shape' then actor.at = scene.at end
    end
  end

  return expanded
end

function spec._build_stage(scene, opts, actors, layer)
  for index, actor in ipairs(scene.actors) do
    local build = BUILD[actor.type]
    if not build then
      spec._fail_actor(
        index,
        string.format('unknown type %s (%s)', tostring(actor.type), table.concat(spec.TYPES, ', '))
      )
    end
    local ok, instance = pcall(build, actor, scene.duration_ms or 2000, layer)
    if not ok then spec._fail_actor(index, tostring(instance)) end
    actors[#actors + 1] = instance
  end

  return Stage(actors, {
    fps = scene.fps,
    duration_ms = scene.duration_ms,
    loop = scene.loop,
    layer = layer,
    on_done = opts and opts.on_done,
  })
end

function spec.build(scene, opts)
  scene = spec.expand(scene)

  local list = scene.actors

  if type(list) ~= 'table' or #list == 0 then error('a scene needs actors: [...] or a preset', 0) end
  if #list > spec.MAX_ACTORS then error(string.format('at most %d actors', spec.MAX_ACTORS), 0) end

  local actors = {}
  local layer = scene.pixels ~= false and Layer.available() and Layer({ front = scene.front }) or nil
  local ok, stage = pcall(spec._build_stage, scene, opts, actors, layer)
  if ok then return stage end

  Stage.release(actors, layer)
  error(stage, 0)
end

return spec
