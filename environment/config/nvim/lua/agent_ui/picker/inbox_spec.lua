local object = require('core.utils.object')
local inbox = require('agent_ui.picker.inbox')
local display = require('agent_ui.ui.display')

local eq = assert.are.same

describe('agent_ui.picker.inbox:', function()
  local showing

  local function session(fields)
    return object.extend({
      key = 'h9',
      turn_ended = 100,
      running = function(self)
        return self.state == 'running'
      end,
      state = 'idle',
    }, fields or {})
  end

  before_each(function()
    inbox.seen = {}
    showing = display.showing
    display.showing = function()
      return false
    end
  end)

  after_each(function()
    display.showing = showing
  end)

  it('holds a finished turn nobody looked at as unread, until it is read', function()
    local s = session()

    eq(true, inbox.unread(s))

    inbox.read(s)

    eq(false, inbox.unread(s))

    s.turn_ended = inbox.seen[s.key] + 1

    eq(true, inbox.unread(s))
  end)

  it('counts nothing unread while a turn runs, before any turn ends, or while its transcript is on screen', function()
    eq(false, inbox.unread(session({ state = 'running' })))
    eq(false, inbox.unread(session({ turn_ended = false })))

    display.showing = function()
      return true
    end

    local s = session()

    eq(false, inbox.unread(s))

    display.showing = function()
      return false
    end

    eq(false, inbox.unread(s))
  end)
end)
