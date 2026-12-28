local pact = require('ui.pact')
local compact = require('compact')
local glyph = require('ui.design.glyph')
local events = require('agent_ui.types.events')
local theme = require('agent_ui.transcript.theme')
local keymaps = require('agent_ui.settings.keymaps')
local settings = require('agent_ui.settings.transcript')
local card = require('agent_ui.transcript.status_line.card')
local plan_summary = require('agent_ui.transcript.model.plan_summary')

local ask = { id = 'ask', order = 20, exclusive = true }

function ask._format_text(state, text, used)
  local width = state.width or settings:get('request_preview')

  return compact.line(text or '', math.max(width - used, 10))
end

function ask._build_base(state, request, kind)
  local keys = keymaps:get('transcript')
  local icon = theme.WAITING_ICON
  local session = request.session
  local show_asker = session ~= nil and state.key ~= nil and session.key ~= state.key
  local show_more = #(state.asks or {}) > 1

  return {
    id = tostring(request.id or kind),
    kind = kind,
    icon = icon[1],
    icon_hl = icon[2] or 'UiWarn',
    asker = show_asker and (session.key .. ' ') or nil,
    prompt_text = '',
    more_text = show_more and string.format('  (+%d more)', #state.asks - 1) or nil,
    decline_key = keys.decline,
    interrupt_key = keys.interrupt,
    choices = {},
  }
end

function ask._build_permission_model(state, request)
  local model = ask._build_base(state, request, 'permission')

  model.prompt_text = ask._format_text(state, request.text, 12)
  for _, choice in ipairs(request.choices or state.choices or {}) do
    local key_label = tostring(choice.key or '')

    model.choices[#model.choices + 1] = {
      id = events.build_choice_id(choice, request.step),
      key_label = key_label,
      label_text = ' ' .. ask._format_text(state, choice.label, 6),
    }
  end

  return model
end

function ask._build_elicitation_model(state, request)
  local view = request:view()
  local model = ask._build_base(state, request, 'elicitation')

  model.prompt_text = ask._format_text(state, view.message, 12)
  if view.count > 1 then
    model.step = {
      text = string.format('  %d/%d', view.step, view.count),
      bar = ' ' .. plan_summary.bar(view.step, view.count, 6),
    }
  end

  if view.label and (view.count > 1 or view.label ~= view.message) then
    model.label_text = ask._format_text(state, view.label, 3)
  end

  if view.url then model.url_text = ask._format_text(state, view.url, 3) end

  if view.writing then model.writing_text = ask._format_text(state, view.writing, 46) end

  for _, choice in ipairs(view.choices) do
    local key_label = tostring(choice.key or '')

    model.choices[#model.choices + 1] = {
      id = events.build_choice_id(choice, request.step),
      key_label = key_label,
      check_text = choice.checked ~= nil
          and ((choice.checked and glyph.STATUS.selected or glyph.STATUS.pending) .. ' ')
        or nil,
      label_text = ask._format_text(state, choice.label, 10),
      description_text = choice.description ~= nil
          and ('  ' .. ask._format_text(state, choice.description, 12 + #choice.label))
        or nil,
    }
  end

  if view.error then model.error_text = tostring(view.error) end

  return model
end

function ask._render_card(model)
  local projected, err = pact.render('ask_card', 'AskCard', {
    initial_ports = { ask = { card = model } },
  })
  if err then error(err) end

  return pact.build_chunks(projected.plan)
end

function ask.applies(state)
  return #(state.asks or {}) > 0
end

function ask.lines(state, now)
  local request = state.asks[1]
  local model = request.kind == events.ASK.elicitation and ask._build_elicitation_model(state, request)
    or ask._build_permission_model(state, request)

  return card.build(ask._render_card(model), now, state.card_pulse)
end

return ask
