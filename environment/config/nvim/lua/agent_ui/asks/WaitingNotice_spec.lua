local notifier = require('ui.notifier')
local WaitingNotice = require('agent_ui.asks.WaitingNotice')

local eq = assert.are.same

local function session(waiting)
  return {
    key = 'h7',
    waiting = function()
      return waiting
    end,
  }
end

describe('agent_ui.asks.WaitingNotice:', function()
  local shown, dismissed
  local original, original_dismiss

  before_each(function()
    shown, dismissed = {}, {}
    original, original_dismiss = notifier.notify, notifier.dismiss
    notifier.notify = function(message, level, opts)
      shown[#shown + 1] = { message = message, level = level, opts = opts }
      return #shown
    end
    notifier.dismiss = function(id)
      dismissed[#dismissed + 1] = id
    end
  end)

  after_each(function()
    notifier.notify, notifier.dismiss = original, original_dismiss
  end)

  it('says nothing when nothing is waiting', function()
    WaitingNotice(session({}), -1):announce()

    eq({}, shown)
  end)

  it('names the session and the tool when a permission waits out of sight, and dismisses once settled', function()
    local waiting = { { title = 'Edit a.lua', kind = 'permission' } }
    local notice = WaitingNotice(session(waiting), -1)

    notice:announce()

    eq(1, #shown)
    eq('warn', shown[1].level)
    eq('Agent', shown[1].opts.title)
    eq('agent_ui.waiting:h7', shown[1].opts.id)
    assert.truthy(shown[1].opts.icon)
    assert.truthy(shown[1].message:find('h7', 1, true))
    assert.truthy(shown[1].message:find('waiting for permission', 1, true))
    assert.truthy(shown[1].message:find('Edit a.lua', 1, true))

    waiting[1] = nil
    notice:announce()
    eq({ 1 }, dismissed)
  end)

  it('asks for the answer when it is a question, and stays quiet when the transcript is in sight', function()
    WaitingNotice(session({ { title = 'Which database?', kind = 'elicitation' } }), -1):announce()
    assert.truthy(shown[1].message:find('waiting for your answer', 1, true))

    local bufnr = vim.api.nvim_get_current_buf()

    WaitingNotice(session({ { title = 'x', kind = 'permission' } }), bufnr):announce()
    eq(1, #shown)
  end)
end)
