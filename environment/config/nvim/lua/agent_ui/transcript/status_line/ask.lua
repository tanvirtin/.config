local compact = require('compact')
local glyph = require('ui.design.glyph')
local pact_port = require('ui.pact.port')
local pact_state = require('ui.pact.state')
local pact_project = require('ui.pact.project')
local ask_card = require('ui.pact.gen.ask_card')
local ASK = require('agent_ui.types.events').ASK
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
  local has_asker = session ~= nil and state.key ~= nil and session.key ~= state.key
  local has_more = #(state.asks or {}) > 1

  return {
    id = tostring(request.id or kind),
    kind = kind,
    icon = icon[1],
    icon_hl = icon[2] or 'UiWarn',
    has_asker = has_asker,
    asker = has_asker and (session.key .. ' ') or '',
    prompt_text = '',
    has_step = false,
    step_text = '',
    step_bar = '',
    has_more = has_more,
    more_text = has_more and string.format('  (+%d more)', #state.asks - 1) or '',
    has_label = false,
    label_text = '',
    has_url = false,
    url_text = '',
    has_writing = false,
    writing_text = '',
    has_error = false,
    error_text = '',
    decline_key = keys.decline,
    interrupt_key = keys.interrupt,
    choices = {},
  }
end

function ask._build_permission_model(state, request)
  local model = ask._build_base(state, request, 'permission')

  model.prompt_text = ask._format_text(state, request.text, 12)
  for index, choice in ipairs(request.choices or state.choices or {}) do
    local key_label = tostring(choice.key or '')

    model.choices[#model.choices + 1] = {
      id = tostring(index) .. ':' .. key_label,
      key_label = key_label,
      has_check = false,
      check_text = '',
      label_text = ' ' .. ask._format_text(state, choice.label, 6),
      has_description = false,
      description_text = '',
    }
  end

  return model
end

function ask._build_elicitation_model(state, request)
  local view = request:view()
  local model = ask._build_base(state, request, 'elicitation')

  model.prompt_text = ask._format_text(state, view.message, 12)
  if view.count > 1 then
    model.has_step = true
    model.step_text = string.format('  %d/%d', view.step, view.count)
    model.step_bar = ' ' .. plan_summary.bar(view.step, view.count, 6)
  end

  if view.label and (view.count > 1 or view.label ~= view.message) then
    model.has_label = true
    model.label_text = ask._format_text(state, view.label, 3)
  end

  if view.url then
    model.has_url = true
    model.url_text = ask._format_text(state, view.url, 3)
  end

  if view.writing then
    model.has_writing = true
    model.writing_text = ask._format_text(state, view.writing, 46)
  end

  for index, choice in ipairs(view.choices) do
    local key_label = tostring(choice.key or '')
    local has_check = choice.checked ~= nil
    local has_description = choice.description ~= nil

    model.choices[#model.choices + 1] = {
      id = tostring(index) .. ':' .. key_label,
      key_label = key_label,
      has_check = has_check,
      check_text = has_check and ((choice.checked and glyph.STATUS.selected or glyph.STATUS.pending) .. ' ') or '',
      label_text = ask._format_text(state, choice.label, 10),
      has_description = has_description,
      description_text = has_description and ('  ' .. ask._format_text(state, choice.description, 12 + #choice.label))
        or '',
    }
  end

  if view.error then
    model.has_error = true
    model.error_text = tostring(view.error)
  end

  return model
end

function ask._render_card(model)
  local manifest = ask_card.__manifest
  local channel = pact_port.create('AskCardPort', manifest.ports.AskCardPort, {
    models = manifest.models,
    initial = { card = model },
  })
  local instance = pact_state.create_instance(ask_card.AskCard, { capability = { pixels = false } })
  local resolved, err = instance:render({ ask = channel })

  if err then error(err) end

  return pact_project.build_chunks(pact_project.build_plan(resolved, { pixels = false }))
end

function ask.applies(state)
  return #(state.asks or {}) > 0
end

function ask.lines(state, now)
  local request = state.asks[1]
  local model = request.kind == ASK.elicitation and ask._build_elicitation_model(state, request)
    or ask._build_permission_model(state, request)

  return card.build(ask._render_card(model), now, state.card_pulse)
end

return ask
