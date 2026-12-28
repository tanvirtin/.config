local hl = require('ui.hl')
local compact = require('compact')
local motion = require('ui.motion')
local glyph = require('ui.design.glyph')
local tokens = require('ui.design.motion')
local object = require('core.utils.object')
local pact_render = require('ui.pact.render')
local theme = require('agent_ui.transcript.theme')
local keymaps = require('agent_ui.settings.keymaps')
local status_view = require('ui.pact.gen.status_line')
local settings = require('agent_ui.settings.transcript')

local working = { id = 'working', order = 50, exclusive = true }

local moods = setmetatable({}, { __mode = 'k' })

function working._track_mood(state, mood, now)
  local owner = state.owner or working
  local seen = moods[owner]

  if not seen or seen.mood ~= mood then
    seen = { mood = mood, since = seen and now or nil }
    moods[owner] = seen
  end

  return seen.since
end

function working._fade_chunks(chunks, since, now)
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
  local since = working._track_mood(state, mood == 'wait' and 'wait' or 'work', now)
  local interrupt_key = keymaps:get('transcript').interrupt
  local model

  if request then
    local waiting_chunks =
      working._fade_chunks({ { 'waiting for you: ', theme.breath('Warn', now, 'UiWarn') } }, since, now)
    model = {
      id = 'status-waiting',
      kind = 'waiting',
      icon = '',
      icon_hl = '',
      lead_spans = pact_render.build_spans(theme.working(now, state.started, 'wait', state.owner)),
      has_mid_space = false,
      mid_spans = pact_render.build_spans(waiting_chunks),
      prompt_text = compact.line(request.title or request.tool or 'a tool', settings:get('request_preview')),
      has_elapsed = false,
      elapsed_text = '',
      separator = '',
      interrupt_key = interrupt_key,
      tail_text = '',
    }
  else
    local elapsed = state.started and now and theme.duration(now - state.started)
    local mid_chunks = mood == 'work'
        and working._fade_chunks(theme.shimmer('working', 'Accent', now, 'UiMuted'), since, now)
      or {}
    model = {
      id = 'status-working',
      kind = 'working',
      icon = '',
      icon_hl = '',
      lead_spans = pact_render.build_spans(theme.working(now, state.started, mood, state.owner)),
      has_mid_space = mood == 'work',
      mid_spans = pact_render.build_spans(mid_chunks),
      prompt_text = '',
      has_elapsed = elapsed ~= nil,
      elapsed_text = elapsed and (glyph.SEPARATOR .. elapsed) or '',
      separator = glyph.SEPARATOR,
      interrupt_key = interrupt_key,
      tail_text = '',
    }
  end

  local projected, err = pact_render.build_view(status_view.StatusLine, {
    initial_ports = { status = { model = model } },
  })
  if err then error(err) end

  return pact_render.build_chunks(projected.plan)
end

return working
