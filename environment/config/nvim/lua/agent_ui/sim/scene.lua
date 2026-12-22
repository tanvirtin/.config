local hl = require('ui.hl')
local asks = require('agent_ui.asks')
local str = require('core.utils.str')
local async = require('agent_ui.async')
local hub = require('agent_ui.session.hub')
local servers = require('agent_ui.servers')
local Window = require('core.editor.Window')
local composer = require('agent_ui.composer')
local display = require('agent_ui.ui.display')
local transcript = require('agent_ui.transcript.view')
local VirtualClock = require('core.testing.VirtualClock')
local register_content = require('agent_ui.transcript.model.content.builtin')

local Scene = {}

local driver, session, time

Scene.BEAT_MS = 150

local function beat()
  async.drain()
  time:advance(Scene.BEAT_MS)
  async.drain()
end

function Scene.start()
  register_content()

  time = VirtualClock.install()

  local Driver

  for _, candidate in ipairs(servers.simulators()) do
    if candidate.NAME == 'acp' then Driver = candidate end
  end

  hub.configure({
    ask = transcript.ask,
    elicit = transcript.elicit,
    auto_allow = false,
    spawn = function()
      driver = Driver.new()

      return driver.agent
    end,
  })

  hl.define()

  session = hub.start({ dir = '/w' }):wait()
  local window = Window.get_current()

  display.open(session, { source_win = window.win_id, source_buf = window:get_buffer().bufnr })
  beat()

  return session.id
end

function Scene.send(text)
  session:prompt(text)
  beat()
end

function Scene.say(text)
  driver:say(text)
  beat()
end

function Scene.think(text)
  driver:think(text)
  beat()
end

function Scene.ask(tool)
  driver:ask(tool)
  beat()
end

function Scene.tool(id, title, kind)
  driver:tool(id, title, kind)
  beat()
end

function Scene.tool_done(id, output, status)
  driver:tool_done(id, output, status)
  beat()
end

function Scene.elicit()
  driver:elicit()
  beat()
end

function Scene.crash()
  driver:crash()
  beat()
end

function Scene.compose(text)
  composer.open(session, { display = display, insert = text ~= nil })
  beat()

  if text then
    local view = composer.view(session)
    local lines = str.split(text, '\n', { plain = true })

    view.element:set_lines(lines)
    view.element:set_cursor({ #lines, #lines[#lines] })
    beat()
  end
end

function Scene.answer(key)
  asks.answer(session, key)
  beat()
end

function Scene.unfold()
  local view = display.view_of(session)

  for _, window in ipairs(view and view:windows() or {}) do
    window:focus()
    window:normal('zR')
  end

  beat()
end

function Scene.finish()
  driver:finish()
  beat()
end

function Scene.advance(ms)
  time:advance(ms)
end

function Scene.state()
  return session.state
end

return Scene
