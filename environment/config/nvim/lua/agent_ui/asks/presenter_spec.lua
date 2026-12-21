local asks = require('agent_ui.asks')
local async = require('agent_ui.async')
local client = require('agent_ui.client')
local display = require('agent_ui.ui.display')
local presenter = require('agent_ui.asks.presenter')
local events = require('agent_ui.types.events')

local eq = assert.are.same

describe('agent_ui.asks.presenter:', function()
  local sessions, notified, opened
  local originals = {}

  local function session(key, parent)
    local found = { key = key, parent = parent }

    sessions[key] = found

    return found
  end

  local function prompt()
    return {
      future = async.Future(),
      is_open = function(self)
        return not self.future.done
      end,
      dismiss = function() end,
    }
  end

  local function open_table()
    for i = 1, 10 do
      local name, value = debug.getupvalue(asks.asks_of, i)

      if name == 'open' then return value end
    end
  end

  before_each(function()
    sessions, notified, opened = {}, {}, false
    originals.session = client.session
    originals.notify = client.notify
    originals.buffer_of = display.buffer_of
    originals.open = display.open

    client.session = function(key)
      return sessions[key]
    end
    client.notify = function(target, update)
      notified[#notified + 1] = { session = target, kind = update.kind }
    end
    display.buffer_of = function()
      return 1
    end
    display.open = function()
      opened = true
    end
  end)

  after_each(function()
    vim.wait(20)
    client.session = originals.session
    client.notify = originals.notify
    display.buffer_of = originals.buffer_of
    display.open = originals.open
  end)

  it('recognizes a child prompt displayed in the parent transcript', function()
    local WaitingNotice = require('agent_ui.asks.WaitingNotice')
    local child = session('child', 'parent')
    local parent = session('parent')
    local notice = WaitingNotice(child, -1, function(holder)
      if holder == parent then return vim.api.nvim_get_current_buf() end
    end)
    eq(true, notice:shown())
  end)

  it('lists only the session itself when it has no parent', function()
    local child = session('a')

    eq({ child }, asks.get_holders(child))
  end)

  it('lists the session and then each ancestor in order', function()
    local child = session('a', 'b')
    local parent = session('b', 'c')
    local grand = session('c')

    eq({ child, parent, grand }, asks.get_holders(child))
  end)

  it('stops walking when a parent key does not resolve to a session', function()
    local child = session('a', 'gone')

    eq({ child }, asks.get_holders(child))
  end)

  it('stops walking when the ancestors loop back on themselves', function()
    local child = session('a', 'b')
    local parent = session('b', 'a')

    eq({ child, parent }, asks.get_holders(child))
  end)

  it('stops walking after MAX_HOPS ancestors', function()
    for i = 0, asks.MAX_HOPS + 2 do
      session('n' .. i, 'n' .. (i + 1))
    end

    local holders = asks.get_holders(sessions.n0)

    eq(asks.MAX_HOPS + 1, #holders)
    eq(sessions['n' .. asks.MAX_HOPS], holders[#holders])
  end)

  it('adds the prompt to the session and every ancestor', function()
    local child = session('a', 'b')
    local parent = session('b')
    local item = prompt()

    presenter.present(child, item)

    eq({ item }, asks.asks_of(child))
    eq({ item }, asks.asks_of(parent))
  end)

  it('leaves unrelated sessions without the prompt', function()
    local child = session('a', 'b')
    local other = session('c')

    presenter.present(child, prompt())

    eq({}, asks.asks_of(other))
  end)

  it('returns the future the prompt carries', function()
    local child = session('a')
    local item = prompt()

    eq(item.future, presenter.present(child, item))
  end)

  it('removes the prompt from every holder once its future completes', function()
    local child = session('a', 'b')
    local parent = session('b')
    local item = prompt()
    local open = open_table()

    presenter.present(child, item)
    item.future:set_result('done')
    async.drain()

    eq({}, asks.asks_of(child))
    eq({}, asks.asks_of(parent))
    eq(nil, open[child])
    eq(nil, open[parent])
  end)

  it('notifies the session and its ancestors that they are waiting', function()
    local child = session('a', 'b')
    local parent = session('b')

    presenter.present(child, prompt())
    vim.wait(20)

    eq({
      { session = child, kind = events.NOTICE.waiting },
      { session = parent, kind = events.NOTICE.waiting },
    }, notified)
  end)

  it('opens the transcript in the background when nothing shows the session', function()
    display.buffer_of = function()
      return nil
    end

    presenter.present(session('a'), prompt())
    vim.wait(20)

    assert.is_true(opened)
  end)

  it('does not open the transcript when it is already shown', function()
    presenter.present(session('a'), prompt())
    vim.wait(20)

    assert.is_false(opened)
  end)
end)
