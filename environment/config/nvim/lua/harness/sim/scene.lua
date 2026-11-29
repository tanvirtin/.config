local hl = require('ui.hl')
local asks = require('harness.asks')
local async = require('harness.async')
local hub = require('harness.session.hub')
local servers = require('harness.servers')
local Window = require('core.editor.Window')
local composer = require('harness.composer')
local display = require('harness.ui.display')
local transcript = require('harness.transcript.view')
local VirtualClock = require('core.testing.VirtualClock')

local Scene = {}

local driver, session, time

Scene.BEAT_MS = 150

local function beat()
  async.drain()
  time:advance(Scene.BEAT_MS)
  async.drain()
end

function Scene.start()
  require('harness.transcript.model.content.builtin')()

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
    local lines = vim.split(text, '\n', { plain = true })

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
    vim.cmd('normal! zR')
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
