local notifier = require('ui.notifier')
local WaitingNotice = require('harness.asks.WaitingNotice')

local eq = assert.are.same

local function session(waiting)
  return {
    key = 'h7',
    waiting = function()
      return waiting
    end,
  }
end

describe('harness.asks.WaitingNotice:', function()
  local shown
  local original

  before_each(function()
    shown = {}
    original = notifier.notify
    notifier.notify = function(message, level, opts)
      shown[#shown + 1] = { message = message, level = level, opts = opts }
    end
  end)

  after_each(function()
    notifier.notify = original
  end)

  it('says nothing when nothing is waiting', function()
    WaitingNotice(session({}), -1):announce()

    eq({}, shown)
  end)

  it('names the session and the tool when a permission waits out of sight', function()
    WaitingNotice(session({ { title = 'Edit a.lua', kind = 'permission' } }), -1):announce()

    eq(1, #shown)
    eq('warn', shown[1].level)
    eq('Harness', shown[1].opts.title)
    assert.truthy(shown[1].opts.icon)
    assert.truthy(shown[1].message:find('h7', 1, true))
    assert.truthy(shown[1].message:find('waiting for permission', 1, true))
    assert.truthy(shown[1].message:find('Edit a.lua', 1, true))
  end)

  it('asks for the answer when it is a question, and stays quiet when the transcript is in sight', function()
    WaitingNotice(session({ { title = 'Which database?', kind = 'elicitation' } }), -1):announce()
    assert.truthy(shown[1].message:find('waiting for your answer', 1, true))

    local bufnr = vim.api.nvim_get_current_buf()

    WaitingNotice(session({ { title = 'x', kind = 'permission' } }), bufnr):announce()
    eq(1, #shown)
  end)
end)
