local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local Timer = lazy('core.Timer')
local tools = lazy('harness.tools')
local notifier = lazy('ui.notifier')
local hub = lazy('harness.session.hub')
local router = lazy('harness.cli.router')
local settings = lazy('harness.settings')
local composer = lazy('harness.composer')
local Window = lazy('core.editor.Window')
local actions = lazy('harness.ui.actions')
local display = lazy('harness.ui.display')
local Renderer = lazy('ui.markdown.Renderer')
local theme = lazy('harness.transcript.theme')
local transcript = lazy('harness.transcript.view')
local SkillSync = lazy('harness.features.SkillSync')
local instructions = lazy('harness.types.instructions')
local EditCheckTime = lazy('harness.features.EditCheckTime')
local StaleRunNotice = lazy('harness.features.StaleRunNotice')

require('harness.transcript.model.content.builtin')()

local harness = {}

harness.agent = require('harness.agent')
harness.hub = hub

harness.start = hub.start
harness.load = hub.load
harness.list = hub.list
harness.session = hub.session
harness.sessions = hub.sessions

harness.VERBS = {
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

for _, name in ipairs(harness.VERBS) do
  harness[name] = function(...)
    return actions[name](...)
  end
end

harness.WARM_MS = 1000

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
  hub.configure(vim.tbl_extend('force', { ask = ask, elicit = elicit }, rest))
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
  instructions.register('harness', instructions.HARNESS)
  router.setup()
end

local function register_events()
  for _, feature in ipairs(features) do
    feature:cleanup()
  end

  features = { EditCheckTime():register_events(), SkillSync():register_events(), StaleRunNotice():register_events() }
  composer.register_events()
end

function harness.setup(opts)
  configure_settings(opts)
  notifier.configure({
    reduced = function()
      return theme.reduced()
    end,
  })
  register_modules()
  register_events()
  Timer.defer(harness.WARM_MS, function()
    Renderer.warm()
  end)
end

return harness
