local hl = require('ui.hl')
local tone = require('ui.tone')
local motion = require('ui.motion')
local list = require('core.utils.list')
local glyph = require('ui.design.glyph')
local indicators = require('ui.pixel.indicators')
local theme = require('agent_ui.transcript.theme')

local card = {}

card.RAIL = glyph.LINE.rail

local SURFACE = tone.surface(tone.WARN)
local rows = setmetatable({}, { __mode = 'k' })

local function shaded(group, surface)
  local bg = surface or SURFACE
  if type(group) == 'table' then return list.extend(list.slice(group), { bg }) end

  return { group or 'UiMuted', bg }
end

function card._resolve_pulse(pulse, now)
  if not pulse or not now or theme.reduced() then return nil, nil end

  local ms = pulse.ms or 0
  if ms <= 0 then return nil, nil end

  local progress = (now - pulse.started) / ms
  if progress < 0 or progress >= 1 then return nil, nil end

  local floor = math.min(math.ceil(hl.FLASH_STEPS * 0.5), hl.FLASH_STEPS)
  local span = math.max(1, hl.FLASH_STEPS - floor)
  local step = floor + math.min(span, math.floor(motion.ease.out_cubic(progress) * span))
  local surface = step < hl.FLASH_STEPS and tone.flash(pulse.tone, step) or SURFACE

  return surface, nil
end

function card.build(lines, now, pulse)
  local out = {}
  local surface, pulse_rail = card._resolve_pulse(pulse, now)
  local bg = surface or SURFACE
  local pixels = now and not pulse_rail and not theme.reduced()

  for index = 1, #lines do
    local line, card_line = lines[index], {}
    local indent = line[1] and line[1][1] == '   '
    local pixel = pixels and indicators.chunk('rail', 'warn', index, #lines)

    if pixel then
      card_line[1], card_line[2] = pixel, { indent and '  ' or '', bg }
    else
      local rail = pulse_rail or theme.breath(tone.WARN, now, tone.rail(tone.WARN))

      card_line[1] = { indent and card.RAIL .. '  ' or card.RAIL, { rail, bg } }
    end

    for chunk_index = indent and 2 or 1, #line do
      local chunk = line[chunk_index]

      if chunk then card_line[#card_line + 1] = { chunk[1], shaded(chunk[2], bg) } end
    end

    card_line[#card_line + 1] = { '', bg }

    rows[card_line] = true
    out[#out + 1] = card_line
  end

  return out
end

function card.of(lines)
  local found = {}

  for _, line in ipairs(lines or {}) do
    local first = line[1] and line[1][1]

    if rows[line] or (type(first) == 'string' and first:sub(1, #card.RAIL) == card.RAIL) then
      found[#found + 1] = line
    end
  end

  return found
end

function card.retint(group, flash)
  if group == SURFACE or (type(group) == 'string' and group:match('^UiFlash%a+%d+$')) then return flash end
  if type(group) ~= 'table' then return group end

  local out = {}

  for _, name in ipairs(group) do
    local is_surface = name == SURFACE or (type(name) == 'string' and name:match('^UiFlash%a+%d+$'))
    out[#out + 1] = is_surface and flash or name
  end

  return out
end

return card
