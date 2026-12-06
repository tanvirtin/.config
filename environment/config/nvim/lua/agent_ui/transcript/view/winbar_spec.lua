local winbar = require('agent_ui.transcript.view.winbar')

local eq = assert.are.same

local function session(fields)
  local out = {
    history = {},
    state = 'idle',
    running = function(self)
      return self.state == 'running'
    end,
    mode = function()
      return fields.mode
    end,
    choice = function()
      return fields.model
    end,
    waiting = function()
      return fields.waiting or {}
    end,
  }

  for key, value in pairs(fields) do
    if key ~= 'mode' and key ~= 'model' and key ~= 'waiting' then out[key] = value end
  end

  return out
end

describe('agent_ui.transcript.view.winbar:', function()
  local Tile = require('ui.pixel.Tile')
  local pixels

  before_each(function()
    pixels = Tile.available
    Tile.available = function()
      return false
    end
  end)

  after_each(function()
    Tile.available = pixels
  end)

  it('counts the turns, and says which one the sticky prompt opens', function()
    local events = require('agent_ui.types.events')
    local history = {
      events.prompt('one'),
      events.new({ kind = events.KIND.message, text = 'hi' }),
      events.prompt('two'),
      events.prompt('steer', { steered = true }),
    }

    eq('2 turns', winbar.turns({ history = history }))
    eq('turn 2/2', winbar.turns({ history = history }, { first_event = 3, lines = { '> two' } }))
    eq('turn 1/2', winbar.turns({ history = history }, { first_event = 1, lines = { '> one' } }))
    assert.is_nil(winbar.turns({ history = {} }))
  end)

  it('says when the agent has edited without asking, once it has', function()
    assert.is_nil(winbar.transcript(session({})):find('edits unasked', 1, true))
    assert.truthy(winbar.transcript(session({ auto_edits = true })):find('edits unasked', 1, true))
  end)

  it('counts running agents, and says how long the quietest has been silent', function()
    local summary = { active = 2, quiet = 125000 }
    local text = winbar.transcript(session({
      state = 'running',
      subagents = {
        summary = function()
          return summary
        end,
      },
    }))

    assert.truthy(text:find('2 agents · quiet 2m', 1, true))

    summary = { active = 1, quiet = 1000 }
    text = winbar.transcript(session({
      subagents = {
        summary = function()
          return summary
        end,
      },
    }))

    assert.truthy(text:find('1 agent', 1, true))
    assert.is_nil(text:find('quiet', 1, true))
  end)

  it('flags a permission ask waiting for you', function()
    assert.truthy(winbar.transcript(session({ waiting = { { tool = 'Bash' } } })):find('waiting for you', 1, true))
    assert.is_nil(winbar.transcript(session({})):find('waiting for you', 1, true))
  end)

  it('shows the hints, the state, the mode and the model', function()
    local text = winbar.transcript(session({ mode = { id = 'plan', name = 'Plan' }, model = { name = 'Sonnet' } }))

    assert.truthy(text:find(winbar.hints(), 1, true))
    assert.truthy(text:find('○ idle', 1, true))
    assert.truthy(text:find('[Plan]', 1, true))
    assert.truthy(text:find('Sonnet', 1, true))
  end)

  it('shows running and closed states', function()
    local running = winbar.transcript(session({ state = 'running' }))
    local group, frame = running:match('%%#([^#]+)#([^%%]-) %%#UiAccent#running')

    eq(require('ui.design.glyph').STATUS.current, frame)
    assert.truthy(group:match('^UiBreathRunning%d$'))
    assert.truthy(winbar.transcript(session({ state = 'closed' })):find('○ closed', 1, true))
  end)

  it('shows context use and cost from the last usage event, escaping percent signs', function()
    local text = winbar.transcript(session({
      history = { { kind = 'usage', used = 50, size = 200, cost = 0.5 } },
      mode = { id = '100%' },
    }))

    assert.truthy(text:find('ctx 25%%', 1, true))
    assert.truthy(text:find('$0.50', 1, true))
    assert.truthy(text:find('100%%', 1, true))
  end)

  it('warns as the context fills, and draws a ring where there are pixels', function()
    local graphics = require('core.editor.graphics')
    local meter = require('agent_ui.transcript.meter')
    local available, upload, delete = Tile.available, graphics.upload, graphics.delete
    local function context(used)
      return winbar.context({ used = used, size = 100 })
    end

    assert.truthy(context(50):find('%#UiMuted#  ctx 50%%', 1, true))
    assert.truthy(context(75):find('%#UiWarn#  ctx 75%%', 1, true))
    assert.truthy(context(95):find('%#UiError#  ctx 95%%', 1, true))

    Tile.available = function()
      return true
    end
    graphics.upload = function() end
    graphics.delete = function() end
    require('ui.hl').define()

    local text = context(40)

    meter.stop()
    Tile.drain()
    Tile.available, graphics.upload, graphics.delete = available, upload, delete

    assert.is_nil(text:find('ctx', 1, true))
    assert.truthy(text:find('%#UiPixelTile', 1, true))
    assert.truthy(text:find(' 40%%', 1, true))
    eq(2 + 2 + 1 + 3, winbar.visible_width(text))
  end)

  it('shows the scrolled-past prompt in place of the hints', function()
    local text = winbar.transcript(session({}), { lines = { '> fix the 100% bug', '> please' } })

    assert.is_nil(text:find(winbar.hints(), 1, true))
    assert.truthy(text:find('❯ %#UiMuted#fix the 100%% bug', 1, true))
  end)

  it('fits the scrolled-past prompt into what the status leaves of the window', function()
    local text = winbar.transcript(session({ mode = { id = 'plan', name = 'Plan' } }), {
      lines = { '> ' .. string.rep('word ', 40) },
    }, 60)

    assert.is_true(winbar.visible_width(text) <= 60)
    assert.truthy(text:find('[Plan]', 1, true))
  end)

  it('measures what a winbar shows, without its highlight codes', function()
    eq(5, winbar.visible_width('%#UiMuted#a%%b%=cd'))
  end)
end)
