local text = require('core.text')
local breath = require('ui.breath')
local design = require('ui.design')
local shimmer = require('ui.shimmer')
local glyph = require('ui.design.glyph')
local layer = require('ui.design.layer')
local indicators = require('ui.pixel.indicators')
local meter = require('agent_ui.transcript.meter')
local settings = require('agent_ui.settings.theme')

local theme = {}

theme.GUTTER_PRIORITY = layer.of('gutter')
theme.SYNTAX_PRIORITY = layer.of('syntax')
theme.RULE_WIDTH = 400
theme.RUNNING = glyph.STATUS.current
theme.LOADER_GROUPS =
  { busy = 'UiToolDone', thinking = 'UiThought', waiting = 'UiWarn', loading = 'UiAccent', idle = 'UiMuted' }

local FROM_SETTINGS = {
  TOOL_ICONS = 'tool_icons',
  WAITING_ICON = 'waiting_icon',
  QUEUE_ICON = 'queue_icon',
  IDLE_ICON = 'idle_icon',
  CURRENT_ICON = 'current_icon',
  MODE_FORMAT = 'mode_format',
  PLAN_ICONS = 'plan_icons',
  PROMPT_ICON = 'prompt_icon',
  MAIL_ICON = 'mail_icon',
  PATH_ICON = 'path_icon',
  VERB_WIDTH = 'verb_width',
  GUTTER = 'gutter',
  SIGN = 'sign',
  BRANCH = 'branch',
  BRANCH_END = 'branch_end',
  RULE = 'rule',
  ARTIFACT_BORDER = 'artifact_border',
  ARTIFACT_RULE = 'artifact_rule',
  HUNK = 'hunk',
  COLLAPSED_ICON = 'collapsed_icon',
}

setmetatable(theme, {
  __index = function(_, key)
    local name = FROM_SETTINGS[key]

    if name then return settings:get(name) end
  end,
})

function theme.reduced()
  return settings:get('motion').reduced == true
end

function theme.beat()
  return design.motion.DURATION.deliberate
end

function theme.working(now, _, mood)
  local kind = mood == 'wait' and 'waiting' or 'busy'
  local clock = not theme.reduced() and now or nil

  if not theme.reduced() then
    local pixel = indicators.chunk(kind, mood == 'fail' and 'error' or nil)

    if pixel then return { pixel } end
  end

  if kind == 'busy' then
    local failed = mood == 'fail'
    local tint = failed and 'Error' or 'Running'
    local rest = failed and 'UiError' or theme.LOADER_GROUPS.busy

    return { { theme.RUNNING, theme.breath(tint, clock, rest) } }
  end

  return { { indicators.glyph(kind, clock), theme.LOADER_GROUPS[kind] } }
end

function theme.working_text()
  return theme.RUNNING
end

function theme.working_group(now)
  return theme.breath('Running', now, theme.LOADER_GROUPS.busy)
end

function theme.loader(kind, now, role)
  local clock = not theme.reduced() and now or nil

  if not theme.reduced() then
    local pixel = indicators.chunk(kind, role)

    if pixel then return pixel end
  end

  local group = theme.LOADER_GROUPS[kind]

  if kind == 'busy' or kind == 'thinking' then
    local tint = kind == 'busy' and 'Running' or 'Thought'

    return { theme.RUNNING .. ' ', theme.breath(tint, clock, group) }
  end

  return { indicators.glyph(kind, clock) .. ' ', group }
end

function theme.burst(key, finished, now, failed)
  if theme.reduced() then return nil end

  return indicators.finish(key, finished, now, failed)
end

function theme.shimmer(value, tint, now, base)
  if theme.reduced() or not now then return { { value, base } } end

  return shimmer.chunks(value, tint, now, base)
end

function theme.breath(tint, now, rest)
  if theme.reduced() or not now then return rest end

  return breath.group(tint, now)
end

function theme.rule_width(ctx)
  return ctx and ctx.width or theme.RULE_WIDTH
end

function theme.rule(ctx, glyph, group, inset)
  local width = theme.rule_width(ctx) - (inset or 0)

  return { { string.rep(glyph, width), group } }
end

function theme.diffstat(added, removed)
  local squares = meter.diffstat(added, removed)

  if not squares then return {} end

  return { { ' ' }, squares[1] }
end

function theme.context_ring(share, group)
  local chunks = meter.ring(share, group)

  return chunks and chunks[1] or nil
end

function theme.meter(done, total, width, group)
  local value = total > 0 and done / total or 0

  return meter.bar(value, width, group)
end

function theme.duration(ms)
  if not ms or ms < 1000 then return nil end

  local seconds = math.floor(ms / 1000)

  if seconds < 60 then return seconds .. 's' end

  return string.format('%dm %ds', math.floor(seconds / 60), seconds % 60)
end

theme.plural = text.plural

return theme
