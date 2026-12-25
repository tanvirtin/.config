local hl = require('ui.hl')
local tone = require('ui.tone')
local text = require('core.text')
local motion = require('ui.motion')
local glyph = require('ui.design.glyph')
local tokens = require('ui.design.motion')
local settings = require('agent_ui.settings.transcript')
local card = require('agent_ui.transcript.status_line.card')

local closing = { id = 'closing', order = 10, exclusive = false }

closing.FLASH = 0.3
closing.SQUASH = 0.75
closing.DOT = 0.9

function closing.ms()
  return math.min(settings:get('flash_ms'), tokens.DURATION.moderate)
end

function closing.applies(state)
  return state.closing ~= nil and #(state.asks or {}) == 0
end

local function width(line)
  if not line or #line == 0 then return 1 end

  local first = line[1]
  local total = 1

  if type(first) == 'table' and type(first[1]) == 'string' and first[1]:sub(1, #card.RAIL) == card.RAIL then
    total = text.width(first[1])
  end

  for index = 2, #line do
    local chunk = line[index]
    if chunk and type(chunk[1]) == 'string' and chunk[1] ~= '' then total = total + text.width(chunk[1]) end
  end

  return math.max(1, total)
end

function closing._paint_row(source, rail_group, surface_group, dim)
  local row = {}

  for index, chunk in ipairs(source) do
    if index == 1 then
      local is_plain_rail = type(chunk[1]) == 'string' and chunk[1]:sub(1, #card.RAIL) == card.RAIL
      local rail_text = is_plain_rail and chunk[1] or card.RAIL
      row[1] = { rail_text, { rail_group, surface_group } }
    elseif dim and chunk[1] ~= '' then
      row[#row + 1] = { chunk[1], { 'UiMuted', surface_group } }
    else
      row[#row + 1] = { chunk[1], card.retint(chunk[2], surface_group) }
    end
  end

  return row
end

function closing._resolve_glow(tone_name, t)
  local step = math.min(5, math.max(3, motion.steps(5, 0.5 + 0.5 * motion.clamp(t))))
  return 'UiBreath' .. tone_name .. step
end

local function flash(shown, progress)
  local eased = motion.ease.out_cubic(progress / closing.FLASH)
  local floor = math.ceil(hl.FLASH_STEPS * 0.3)
  local step = math.min(hl.FLASH_STEPS, math.max(floor, motion.steps(hl.FLASH_STEPS, 0.3 + 0.7 * eased)))
  local surface = tone.flash(shown.tone, step)
  local rail = closing._resolve_glow(shown.tone, 0.2 * eased)
  local rows = {}

  for _, source in ipairs(shown.lines) do
    rows[#rows + 1] = closing._paint_row(source, rail, surface, false)
  end

  return rows
end

local function squash(shown, progress)
  local t = (progress - closing.FLASH) / (closing.SQUASH - closing.FLASH)
  local eased = motion.ease.in_out(t)
  local count = math.max(1, math.ceil(#shown.lines * (1 - eased)))
  local floor = math.ceil(hl.FLASH_STEPS * 0.7)
  local step = math.min(hl.FLASH_STEPS, math.max(floor, motion.steps(hl.FLASH_STEPS, 0.7 + 0.3 * eased)))
  local surface = tone.flash(shown.tone, step)
  local rail = closing._resolve_glow(shown.tone, 0.4 + 0.5 * eased)
  local rows = {}

  for index = 1, count do
    local fading_edge = count > 1 and index == count
    rows[#rows + 1] = closing._paint_row(shown.lines[index], rail, surface, fading_edge)
  end

  return rows
end

local function line(shown, progress)
  local full = width(shown.lines[1] or {})

  if progress >= closing.DOT then
    local dot_group = closing._resolve_glow(shown.tone, 1)
    return { { { string.rep(' ', math.floor(full / 2)) .. glyph.DOT, dot_group } } }
  end

  local t = (progress - closing.SQUASH) / (closing.DOT - closing.SQUASH)
  local eased = motion.ease.in_out(t)
  local length = math.max(1, math.floor(full * (1 - eased)))
  local rule_group = closing._resolve_glow(shown.tone, 0.3 + 0.6 * eased)

  return { { { string.rep(' ', math.floor((full - length) / 2)) .. string.rep(glyph.LINE.rule, length), rule_group } } }
end

function closing.rows(shown, now)
  local ms = closing.ms()
  local progress = ms > 0 and (now - shown.started) / ms or 1

  if progress >= 1 then return {} end
  if progress < closing.FLASH then return flash(shown, progress) end
  if progress < closing.SQUASH then return squash(shown, progress) end

  return line(shown, progress)
end

function closing.lines(state, now)
  return closing.rows(state.closing, now or 0)
end

return closing
