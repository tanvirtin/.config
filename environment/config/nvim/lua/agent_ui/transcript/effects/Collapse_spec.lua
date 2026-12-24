local tone = require('ui.tone')
local translate = require('agent_ui.servers.acp.translate')
local Elicitation = require('agent_ui.asks.Elicitation')
local status_line = require('agent_ui.transcript.status_line')
local Collapse = require('agent_ui.transcript.effects.Collapse')

local eq = assert.are.same

local SPEC = {}

function SPEC.create_view()
  local document = {
    state = { asks = {} },
    status = nil,
    refresh_status = function() end,
  }
  local synced = 0

  return {
    document = document,
    session = {
      permissions = {
        decisions = function()
          return {}
        end,
      },
    },
    buffer = {
      is_valid = function()
        return true
      end,
    },
    windows = function()
      return {}
    end,
    following = {
      sync_all = function()
        synced = synced + 1
      end,
    },
    get_synced = function()
      return synced
    end,
  }
end

function SPEC.build_form()
  return assert(translate.elicitation_request({
    mode = 'form',
    message = 'Setup',
    requestedSchema = {
      properties = {
        q1 = { type = 'string', title = 'Step 1', enum = { 'A', 'B' } },
        q2 = { type = 'string', title = 'Step 2', enum = { 'X', 'Y' } },
      },
    },
  }))
end

describe('agent_ui.transcript.effects.Collapse:', function()
  it('stays quiet on open, pulses softly on step advance and error, and preserves the full card on accept', function()
    local view = SPEC.create_view()
    local collapse = Collapse(view)
    local prompt = Elicitation({ request = SPEC.build_form(), session = view.session })

    eq(false, collapse:before({ asks = { prompt } }))
    assert.is_nil(collapse.pulse)

    view.document.state.asks = { prompt }
    view.document.status = { lines = status_line.lines({ running = true, asks = { prompt } }, 100) }

    prompt:answer('1')
    eq(true, collapse:before({ asks = { prompt } }))
    eq(tone.ACCENT, collapse.pulse.tone)

    view.document.status = { lines = status_line.lines({ running = true, asks = { prompt } }, 200) }
    local rendered_rows = #status_line.card_of(view.document.status.lines)

    prompt.error = 'pick one'
    eq(true, collapse:before({ asks = { prompt } }))
    eq(tone.ERROR, collapse.pulse.tone)
    prompt.error = nil

    prompt:answer('1')
    eq(true, collapse:before({ asks = {} }))
    eq(tone.ACCENT, collapse.closing.tone)
    eq(rendered_rows, #collapse.closing.lines)

    collapse:step(collapse.closing.started + 10)
    assert.is_true(view.get_synced() > 0)
  end)

  it('collapses with Error tone when an elicitation is declined or cancelled', function()
    for _, finish in ipairs({
      function(prompt)
        prompt:decline()
      end,
      function(prompt)
        prompt:dismiss()
      end,
    }) do
      local view = SPEC.create_view()
      local collapse = Collapse(view)
      local prompt = Elicitation({ request = SPEC.build_form(), session = view.session })

      collapse:before({ asks = { prompt } })
      view.document.state.asks = { prompt }
      view.document.status = { lines = status_line.lines({ running = true, asks = { prompt } }, 100) }
      finish(prompt)

      eq(true, collapse:before({ asks = {} }))
      eq(tone.ERROR, collapse.closing.tone)
    end
  end)
end)
