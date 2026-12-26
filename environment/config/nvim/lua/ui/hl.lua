local tone = require('ui.tone')
local object = require('core.utils.object')
local highlight = require('core.editor.highlight')
local palette = require('ui.design.color')

local hl = {}

hl.FLASH_STEPS = palette.RAMP.pulse.steps
hl.SHIMMER_STEPS = palette.RAMP.shimmer.steps
hl.BREATH_STEPS = palette.RAMP.breath.steps
hl.BREATH_FLOOR = palette.RAMP.breath.floor
hl.EASE_STEPS = palette.RAMP.tint.steps
hl.FADE_STEPS = palette.RAMP.fade.steps
hl.FADE_FLOOR = palette.MIX.fade
hl.THOUGHT = palette.MIX.thought
hl.THOUGHT_STREAM_FLOOR = palette.MIX.thought_stream
hl.FLASH_PEAK = palette.MIX.flash
hl.RULE = palette.MIX.rule
hl.LEGIBLE = palette.CONTRAST
hl.LIFT_STEP = 0.1
hl.THOUGHT_FADE = palette.THOUGHT_FADE

local role = palette.source

hl.GROUPS = {
  UiNormal = role('surface.background'),
  UiBorder = role('border'),
  UiTitle = role('text.title'),
  UiSelected = role('element.selected'),
  UiMuted = role('text.muted'),
  UiAccent = role('text.accent'),
  UiMatch = role('text.match'),
  UiPath = role('text.path'),
  UiLineNr = role('line_number'),
  UiAdded = role('created'),
  UiRemoved = role('deleted'),
  UiError = role('error'),
  UiWarn = role('warning'),
  UiInfo = role('info'),
  UiHint = role('hint'),
  UiMarkdownHeading1 = '@markup.heading.1.markdown',
  UiMarkdownHeading2 = '@markup.heading.2.markdown',
  UiMarkdownHeading3 = '@markup.heading.3.markdown',
  UiMarkdownHeading4 = '@markup.heading.4.markdown',
  UiMarkdownHeading5 = '@markup.heading.5.markdown',
  UiMarkdownHeading6 = '@markup.heading.6.markdown',
  UiMarkdownBullet = role('text.accent'),
  UiMarkdownQuote = role('text.muted'),
  UiMarkdownLink = role('text.link'),
  UiMarkdownChecked = role('success'),
  UiMarkdownUnchecked = role('text.muted'),
  UiMarkdownTableHeader = '@markup.heading.markdown',
  UiMarkdownTableCell = role('text'),
  UiToolName = role('text.function'),
  UiToolPending = role('info'),
  UiToolDone = role('success'),
  UiToolFailed = role('error'),
}

local function color(group, key)
  local ok, spec = pcall(highlight.get_hl_by_name, group)

  return ok and spec[key] or nil
end

function hl.blend(fg, bg, alpha)
  local function channel(value, shift)
    return math.floor(value / 2 ^ shift) % 256
  end

  local out = 0

  for _, shift in ipairs({ 16, 8, 0 }) do
    local mixed = math.floor(channel(fg, shift) * alpha + channel(bg, shift) * (1 - alpha) + 0.5)
    out = out + mixed * 2 ^ shift
  end

  return out
end

local function thought_tint()
  local foreground, background = color('Normal', 'fg'), color('Normal', 'bg')

  return foreground and background and hl.blend(foreground, background, hl.THOUGHT) or nil
end

local function luminance(rgb)
  local total = 0

  for shift, weight in pairs({ [16] = 0.2126, [8] = 0.7152, [0] = 0.0722 }) do
    local value = (math.floor(rgb / 2 ^ shift) % 256) / 255

    total = total + weight * (value <= 0.03928 and value / 12.92 or ((value + 0.055) / 1.055) ^ 2.4)
  end

  return total
end

function hl.contrast(a, b)
  local x, y = luminance(a), luminance(b)

  if x < y then
    x, y = y, x
  end

  return (x + 0.05) / (y + 0.05)
end

local function shade(strength, fallback)
  return function()
    local background = color('Normal', 'bg')

    if not background then return { link = fallback } end

    return { bg = hl.blend(0x000000, background, strength) }
  end
end

hl.ANSI = {
  [0] = 'Comment',
  'DiagnosticError',
  'DiagnosticOk',
  'DiagnosticWarn',
  'DiagnosticInfo',
  'Constant',
  'DiagnosticHint',
  'Normal',
  'Comment',
  'DiagnosticError',
  'DiagnosticOk',
  'DiagnosticWarn',
  'DiagnosticInfo',
  'Constant',
  'DiagnosticHint',
  'Normal',
}

local function ansi(n)
  return function()
    local terminal = highlight.terminal_color(n)

    if type(terminal) == 'string' and terminal ~= '' then return { fg = terminal } end

    return { fg = color(hl.ANSI[n], 'fg') or color('Normal', 'fg') }
  end
end

local SURFACE = palette.MIX.code

local function number(group, fallback)
  return function()
    return { fg = color(group, 'fg') or color(fallback, 'fg') }
  end
end

local function surface(strength, tint, fallback)
  return function()
    local background, foreground = color('Normal', 'bg'), color(tint, 'fg') or color('Normal', 'fg')

    if not background or not foreground then return { link = fallback } end

    return { bg = hl.blend(foreground, background, strength) }
  end
end

local function rail(tint, fallback)
  return function()
    local foreground = color(tint, 'fg')

    if not foreground then return { link = fallback } end

    return { fg = foreground }
  end
end

hl.SURFACE_BASE = palette.MIX.surface
hl.SURFACE_RAISED = palette.MIX.elevated
hl.SURFACE_TINT = palette.MIX.tint
hl.SELECTED_LIFT = palette.MIX.selected
hl.SELECTED_CONTRAST = palette.SELECTED_CONTRAST

local function selected_bg()
  local cursor = color(role('element.selected'), 'bg')
  local background = color(role('surface.background'), 'bg') or color('Normal', 'bg')
  local foreground = color('Normal', 'fg')

  if not background or not foreground then return { color = cursor, adjusted = false } end
  if cursor and hl.contrast(cursor, background) >= hl.SELECTED_CONTRAST then
    return { color = cursor, adjusted = false }
  end

  return { color = hl.blend(foreground, background, hl.SELECTED_LIFT), adjusted = true }
end

hl.COMPUTED = {
  UiSurface = surface(hl.SURFACE_BASE, 'Normal', 'ColorColumn'),
  UiSurfaceRaised = surface(hl.SURFACE_RAISED, 'Normal', 'CursorLine'),
  UiSelected = function()
    local selection = selected_bg()
    local bg, lifted = selection.color, selection.adjusted

    return lifted and { bg = bg } or { link = role('element.selected') }
  end,
  UiBackdropNormal = function()
    local foreground = color('Normal', 'fg')

    if not foreground then return { link = 'Normal' } end

    return { fg = foreground, bg = 'NONE' }
  end,
  UiComposer = function()
    local foreground, background = color('Normal', 'fg'), color('Normal', 'bg')

    if not foreground or not background then return { link = 'Normal' } end

    return { fg = foreground, bg = hl.blend(foreground, background, hl.SURFACE_BASE) }
  end,
  UiChip = function()
    local foreground, background = color('UiPath', 'fg') or color('Directory', 'fg'), color('Normal', 'bg')
    local text = color('Normal', 'fg')

    if not foreground or not background or not text then return { link = 'UiPath' } end

    return { fg = foreground, bg = hl.blend(text, background, hl.SURFACE_RAISED) }
  end,
  UiRailMuted = rail('UiMuted', 'Comment'),
  UiThought = function()
    local tint = thought_tint()

    if not tint then return { link = 'Comment' } end

    return { fg = tint }
  end,
  UiMarkdownCode = shade(SURFACE, 'ColorColumn'),
  UiToolOutput = function()
    return { bg = color('Normal', 'bg') }
  end,
  UiTerminal = shade(SURFACE, 'ColorColumn'),
  UiTurnSeparator = function()
    local foreground, background = color('Normal', 'fg'), color('Normal', 'bg')

    if not foreground or not background then return { link = 'WinSeparator' } end

    return { fg = hl.blend(foreground, background, hl.RULE) }
  end,
  UiMarkdownRule = function()
    return { link = 'UiTurnSeparator' }
  end,
  UiArtifactBorder = function()
    local foreground, background = color('Normal', 'fg'), color('Normal', 'bg')

    if not foreground or not background then return { link = 'WinSeparator' } end

    return { fg = hl.blend(foreground, background, palette.MIX.border) }
  end,
  UiGuide = function()
    local foreground, background = color('Comment', 'fg'), color('Normal', 'bg')

    if not foreground or not background then return { link = 'Comment' } end

    return { fg = foreground, bg = hl.blend(foreground, background, palette.MIX.border), bold = true, italic = true }
  end,
  UiBorder = function()
    local border, separator, text = color('FloatBorder', 'fg'), color('WinSeparator', 'fg'), color('Normal', 'fg')
    local fg = border or separator or text

    if not fg then return { link = role('border') } end

    return { fg = fg }
  end,
  UiDiffNumber = number('GitLineNr', 'LineNr'),
  UiDiffAddNumber = number('GitSignsAdd', 'Added'),
  UiDiffDeleteNumber = number('GitSignsDelete', 'Removed'),
  UiPromptBar = function()
    return { fg = color('UiAccent', 'fg'), bold = true }
  end,
  UiPromptText = function()
    return { fg = color('Normal', 'fg'), bold = true }
  end,
  UiAnsiBold = function()
    return { bold = true }
  end,
  UiAnsiItalic = function()
    return { italic = true }
  end,
  UiAnsiUnderline = function()
    return { underline = true }
  end,
  UiAnsiStrike = function()
    return { strikethrough = true }
  end,
  UiAnsiFaint = function()
    return { link = 'UiMuted' }
  end,
  UiGlint = function()
    local accent = color('UiAccent', 'fg')

    if not accent then return { link = 'UiAccent' } end

    return { fg = accent, bold = true }
  end,
  UiGlintSoft = function()
    local accent, text = color('UiAccent', 'fg'), color('Normal', 'fg')

    if not accent or not text then return { link = 'UiAccent' } end

    return { fg = hl.blend(accent, text, palette.MIX.glint) }
  end,
}

local function along(i, count)
  return (i - 1) / (count - 1)
end

local function ramp(prefix, count, tint, alpha_at, fallback)
  for i = 1, count do
    hl.COMPUTED[prefix .. i] = function()
      local from, background = tint(), color('Normal', 'bg')

      if not from or not background then return { link = fallback(i) } end

      return { fg = hl.blend(from, background, alpha_at(i)) }
    end
  end
end

local function foreground_of(group, ...)
  local rest = { ... }

  return function()
    local found = color(group, 'fg')

    for _, other in ipairs(rest) do
      found = found or color(other, 'fg')
    end

    return found
  end
end

ramp('UiFade', hl.FADE_STEPS, foreground_of('Normal'), function(i)
  return hl.FADE_FLOOR + (1 - hl.FADE_FLOOR) * along(i, hl.FADE_STEPS)
end, function()
  return 'UiMuted'
end)

ramp('UiThoughtStream', hl.FADE_STEPS - 1, foreground_of('Normal'), function(i)
  return hl.THOUGHT_STREAM_FLOOR + (hl.THOUGHT - hl.THOUGHT_STREAM_FLOOR) * along(i, hl.FADE_STEPS - 1)
end, function()
  return 'UiThought'
end)

for step, alpha in ipairs(hl.THOUGHT_FADE) do
  hl.COMPUTED['UiThoughtFade' .. step] = function()
    local foreground, background = color('Normal', 'fg'), color('Normal', 'bg')

    if not foreground or not background then return { link = 'UiThought' } end

    return { fg = hl.blend(hl.blend(foreground, background, hl.THOUGHT), background, alpha) }
  end
end

for _, name in ipairs(tone.ALL) do
  local source = tone.SOURCE[name]

  hl.COMPUTED[tone.surface(name)] = surface(hl.SURFACE_TINT, source, 'ColorColumn')
  hl.COMPUTED[tone.rail(name)] = rail(source, source)

  for i = 1, hl.FLASH_STEPS do
    hl.COMPUTED[tone.flash(name, i)] = function()
      local tint, foreground, background = color(source, 'fg'), color('Normal', 'fg'), color('Normal', 'bg')

      if not tint or not foreground or not background then return { link = tone.surface(name) } end

      local peak = hl.blend(tint, background, hl.FLASH_PEAK)
      local rest = hl.blend(foreground, background, hl.SURFACE_BASE)

      return { bg = hl.blend(peak, rest, 1 - along(i, hl.FLASH_STEPS)) }
    end
  end
end

hl.SHIMMER_TINTS = {}

for _, name in ipairs(tone.ALL) do
  hl.SHIMMER_TINTS[name] = foreground_of(tone.SOURCE[name], role(palette.RAMP.shimmer.to))
end

hl.SHIMMER_TINTS.Thought = function()
  return color('Normal', 'fg')
end

local function shimmer_rest(tint)
  if tint ~= 'Thought' then return color(role(palette.RAMP.shimmer.from), 'fg') end

  return thought_tint()
end

for tint, peak_of in pairs(hl.SHIMMER_TINTS) do
  local middle = (hl.SHIMMER_STEPS + 1) / 2

  for i = 1, hl.SHIMMER_STEPS do
    hl.COMPUTED['UiShimmer' .. tint .. i] = function()
      local peak, rest = peak_of(), shimmer_rest(tint)

      if not peak or not rest then return { link = tint == 'Thought' and 'UiThought' or 'UiMuted' } end

      return { fg = hl.blend(peak, rest, 1 - math.abs(i - middle) / (middle - 1)) }
    end
  end
end

hl.BREATH_TINTS = {}

for _, name in ipairs(tone.ALL) do
  hl.BREATH_TINTS[name] = foreground_of(tone.SOURCE[name])
end

hl.BREATH_TINTS.Thought = thought_tint

local function breath_link(tint)
  return tone.SOURCE[tint] or (tint == 'Thought' and 'UiThought') or 'UiMuted'
end

for tint, peak_of in pairs(hl.BREATH_TINTS) do
  for i = 1, hl.BREATH_STEPS do
    hl.COMPUTED['UiBreath' .. tint .. i] = function()
      local peak, background = peak_of(), color('Normal', 'bg')

      if not peak or not background then return { link = breath_link(tint) } end

      local wave = 0.5 + 0.5 * math.cos(2 * math.pi * (i - 1) / hl.BREATH_STEPS)

      return { fg = hl.blend(peak, background, hl.BREATH_FLOOR + (1 - hl.BREATH_FLOOR) * wave) }
    end
  end
end

for i = 1, hl.BREATH_STEPS do
  hl.COMPUTED['UiBreathRunning' .. i] = function()
    local peak, rest = color('UiToolDone', 'fg'), color('UiMuted', 'fg')

    if not peak or not rest then return { link = 'UiToolDone' } end

    local wave = 0.5 + 0.5 * math.cos(2 * math.pi * (i - 1) / hl.BREATH_STEPS)

    return { fg = hl.blend(peak, rest, wave) }
  end
end

for i = 1, hl.EASE_STEPS do
  hl.COMPUTED['UiSelectedEase' .. i] = function()
    local selected = selected_bg().color
    local background = color(role('surface.background'), 'bg') or color('Normal', 'bg')

    if not selected or not background then return { link = 'UiSelected' } end

    return { bg = hl.blend(selected, background, i / (hl.EASE_STEPS + 1)) }
  end
end

for n = 0, 15 do
  hl.COMPUTED['UiAnsi' .. n] = ansi(n)
  hl.COMPUTED['UiAnsiBg' .. n] = function()
    return { bg = ansi(n)().fg }
  end
end

hl.ANSI_RGB_CAP = 256

local ansi_rgb_specs = {}
local ansi_rgb_order = {}

function hl.ansi_rgb(kind, hex)
  local group = (kind == 'bg' and 'UiAnsiBg' or 'UiAnsiFg') .. hex:gsub('^#', '')

  if not ansi_rgb_specs[group] then
    if #ansi_rgb_order >= hl.ANSI_RGB_CAP then
      local oldest = table.remove(ansi_rgb_order, 1)
      ansi_rgb_specs[oldest] = nil
    end

    local spec = { [kind == 'bg' and 'bg' or 'fg'] = hex }

    ansi_rgb_specs[group] = spec
    ansi_rgb_order[#ansi_rgb_order + 1] = group
    highlight.set(group, spec)
  end

  return group
end

local overrides = {}

local function apply(group, spec)
  if spec == false then
    highlight.set(group, {})
  elseif type(spec) == 'string' then
    highlight.set(group, { link = spec })
  elseif type(spec) == 'function' then
    highlight.set(group, spec())
  elseif type(spec) == 'table' then
    highlight.set(group, spec)
  end
end

hl.LIFTED = {
  'UiMuted',
  'UiAccent',
  'UiPath',
  'UiAdded',
  'UiRemoved',
  'UiError',
  'UiWarn',
  'UiInfo',
  'UiHint',
  'UiToolName',
  'UiToolPending',
  'UiToolDone',
  'UiToolFailed',
  'UiMarkdownBullet',
  'UiMarkdownLink',
  'UiMarkdownChecked',
}

local lifted = {}

local function lift_surfaces(text, background)
  local surfaces = { background, color('NormalFloat', 'bg') or background }

  for _, strength in ipairs({ hl.SURFACE_BASE, hl.SURFACE_RAISED, hl.SURFACE_TINT, SURFACE }) do
    surfaces[#surfaces + 1] = hl.blend(text, background, strength)
  end

  local selection = selected_bg()
  local selected, computed = selection.color, selection.adjusted

  if computed then surfaces[#surfaces + 1] = selected end

  return surfaces
end

local function worst_contrast(fg, surfaces)
  local found, ratio = nil, math.huge

  for _, background in ipairs(surfaces) do
    local value = hl.contrast(fg, background)

    if value < ratio then
      found, ratio = background, value
    end
  end

  return { color = found, ratio = ratio }
end

local function legible_on(fg, surfaces, text)
  local selection = worst_contrast(fg, surfaces)
  local initial = selection.ratio
  local best, best_ratio = fg, initial
  local mix = 0

  while mix < 1 do
    mix = math.min(1, mix + hl.LIFT_STEP)

    local candidate = hl.blend(text, fg, mix)
    local contrast = worst_contrast(candidate, surfaces)
    local ratio = contrast.ratio

    if ratio > best_ratio then
      best, best_ratio = candidate, ratio
    end

    if best_ratio >= hl.LEGIBLE then break end
  end

  return best
end

local function lift()
  local text, background = color('Normal', 'fg'), color('Normal', 'bg')

  if not text or not background then return end

  local surfaces = lift_surfaces(text, background)

  for _, group in ipairs(hl.LIFTED) do
    local ok, spec = pcall(highlight.get_hl_by_name, group)
    local fg = ok and spec.fg

    if fg then
      local selection = worst_contrast(fg, surfaces)
      local ratio = selection.ratio

      if ratio < hl.LEGIBLE then
        highlight.set(group, object.extend(spec, { fg = legible_on(fg, surfaces, text) }))
        lifted[group] = true
      end
    end
  end
end

function hl.define()
  for group in pairs(lifted) do
    if hl.GROUPS[group] then highlight.set(group, { link = hl.GROUPS[group] }) end
  end

  lifted = {}

  for group, link in pairs(hl.GROUPS) do
    highlight.set(group, { link = link, default = true })
  end

  lift()

  for group, spec in pairs(overrides) do
    if hl.GROUPS[group] then apply(group, spec) end
  end

  for group, compute in pairs(hl.COMPUTED) do
    highlight.set(group, compute())
  end

  for group, spec in pairs(ansi_rgb_specs) do
    highlight.set(group, spec)
  end

  for group, spec in pairs(overrides) do
    apply(group, spec)
  end
end

function hl.override(groups)
  overrides = object.extend(overrides, groups or {})
  hl.define()
end

function hl.clear_overrides()
  overrides = {}
  hl.define()
end

hl.define()

highlight.on_colorscheme('ui.hl', hl.define)

return hl
