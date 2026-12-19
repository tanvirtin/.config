local hl = require('ui.hl')
local compact = require('compact')
local motion = require('ui.motion')
local list = require('core.utils.list')
local glyph = require('ui.design.glyph')
local tokens = require('ui.design.motion')
local object = require('core.utils.object')
local theme = require('agent_ui.transcript.theme')
local keymaps = require('agent_ui.settings.keymaps')
local settings = require('agent_ui.settings.transcript')

local working = { id = 'working', order = 50, exclusive = true }

local moods = setmetatable({}, { __mode = 'k' })

local function changed(state, mood, now)
  local owner = state.owner or working
  local seen = moods[owner]

  if not seen or seen.mood ~= mood then
    seen = { mood = mood, since = seen and now or nil }
    moods[owner] = seen
  end

  return seen.since
end

local function crossfade(chunks, since, now)
  if theme.reduced() or not since or not now then return chunks end

  local progress = (now - since) / tokens.DURATION.fast

  if progress >= 1 then return chunks end

  local group = 'UiFade' .. motion.steps(hl.FADE_STEPS, progress)

  return object.map(function(chunk)
    return { chunk[1], group }
  end, chunks)
end

function working.applies(state)
  return state.running == true
end

function working.lines(state, now)
  local request = (state.waiting or {})[1]
  local mood = request and 'wait' or state.failed and 'fail' or 'work'
  local since = changed(state, mood == 'wait' and 'wait' or 'work', now)

  if request then
    local line = { { ' ' } }

    list.extend(line, theme.working(now, state.started, 'wait', state.owner))
    line[#line + 1] = { ' ' }
    list.extend(line, crossfade({ { 'waiting for you: ', theme.breath('Warn', now, 'UiWarn') } }, since, now))

    return {
      list.extend(line, {
        { compact.line(request.title or request.tool or 'a tool', settings:get('request_preview')), 'UiPromptBar' },
        { ' · answer the prompt, or ', 'UiMuted' },
        { keymaps:get('transcript').interrupt, 'UiAccent' },
        { ' to interrupt', 'UiMuted' },
      }),
    }
  end

  local elapsed = state.started and now and theme.duration(now - state.started)
  local line = { { ' ' } }

  list.extend(line, theme.working(now, state.started, mood, state.owner))

  if mood == 'work' then
    line[#line + 1] = { ' ' }
    list.extend(line, crossfade(theme.shimmer('working', 'Accent', now, 'UiMuted'), since, now))
  end

  return {
    list.extend(line, {
      { elapsed and glyph.SEPARATOR .. elapsed or '', 'UiMuted' },
      { glyph.SEPARATOR, 'UiMuted' },
      { keymaps:get('transcript').interrupt, 'UiAccent' },
      { ' interrupt', 'UiMuted' },
    }),
  }
end

return working
