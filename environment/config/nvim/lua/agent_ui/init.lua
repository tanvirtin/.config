local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local Timer = lazy('core.Timer')
local notifier = lazy('ui.notifier')
local hub = lazy('agent_ui.session.hub')
local object = lazy('core.utils.object')
local Window = lazy('core.editor.Window')
local tools = lazy('agent_ui.fleet.tools')
local router = lazy('agent_ui.cli.router')
local settings = lazy('agent_ui.settings')
local composer = lazy('agent_ui.composer')
local actions = lazy('agent_ui.ui.actions')
local display = lazy('agent_ui.ui.display')
local Renderer = lazy('ui.markdown.Renderer')
local theme = lazy('agent_ui.transcript.theme')
local transcript = lazy('agent_ui.transcript.view')
local SkillSync = lazy('agent_ui.features.SkillSync')
local instructions = lazy('agent_ui.types.instructions')
local EditCheckTime = lazy('agent_ui.features.EditCheckTime')
local StaleRunNotice = lazy('agent_ui.features.StaleRunNotice')

require('agent_ui.transcript.model.content.builtin')()

local agent_ui = {}

agent_ui.agent = require('agent_ui.agents')
agent_ui.hub = hub

agent_ui.start = hub.start
agent_ui.load = hub.load
agent_ui.list = hub.list
agent_ui.session = hub.session
agent_ui.sessions = hub.sessions

agent_ui.VERBS = {
  'ask',
  'compose',
  'new',
  'switch',
  'cancel',
  'fork',
  'changes',
  'revert',
  'quickfix',
  'permissions',
  'waiting',
}

for _, name in ipairs(agent_ui.VERBS) do
  agent_ui[name] = function(...)
    return actions[name](...)
  end
end

agent_ui.WARM_MS = 1000

local features = {}

local function ask(request)
  return transcript.ask(request)
end

local function elicit(request)
  return transcript.elicit(request)
end

local function configure_settings(opts)
  local rest = settings.assign(opts)

  hl.override(settings.theme:get('highlights'))
  hub.configure(object.extend({ ask = ask, elicit = elicit }, rest))
end

local function anchor(key)
  local session = hub.session(key)
  local view = session and display.view_of(session)
  local tab = Window.current_tab()

  for _, window in ipairs(view and view:windows() or {}) do
    if window:get_tab() == tab then return window.win_id end
  end
end

local function register_modules()
  tools.register(anchor)
  tools.on_show(function()
    return transcript.opener()
  end)
  instructions.register('agent_ui', instructions.AGENT)
  router.setup()
end

local function register_events()
  for _, feature in ipairs(features) do
    feature:cleanup()
  end

  features = { EditCheckTime():register_events(), SkillSync():register_events(), StaleRunNotice():register_events() }
  composer.register_events()
  display.register_events()
  actions.register_events()
end

function agent_ui.setup(opts)
  configure_settings(opts)
  notifier.configure({
    reduced = function()
      return theme.reduced()
    end,
  })
  register_modules()
  register_events()
  Timer.defer(agent_ui.WARM_MS, function()
    Renderer.warm()
  end)
end

return agent_ui
