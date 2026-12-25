local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local surfaces = lazy('surfaces')
local async = lazy('agent_ui.async')
local tools = lazy('nvim_mcp.tools')
local client = lazy('agent_ui.client')
local context = lazy('agent_ui.context')
local object = lazy('core.utils.object')
local notice = lazy('agent_ui.ui.notice')
local status = lazy('agent_ui.ui.status')
local composer = lazy('agent_ui.composer')
local compose = lazy('agent_ui.ui.compose')
local inbox = lazy('agent_ui.picker.inbox')
local display = lazy('agent_ui.ui.display')
local transcript = lazy('agent_ui.transcript.view')
local edits = lazy('agent_ui.transcript.view.edits')
local SessionPicker = lazy('agent_ui.picker.SessionPicker')

local actions = {}

local function choice_hints(action)
  return { { '<CR>', action }, { '<C-n>/<C-p>', 'move' }, { '<Esc>', 'close' } }
end

local function warn(message)
  notice.warn(message)
end

local function current_view()
  local view = transcript.view() or transcript.last()

  if not view or view.session.state == 'closed' or view.session.dir ~= client.dir() then return nil end

  return view
end

function actions.ask(prompt, opts)
  opts = opts or {}

  local view = current_view()
  local from = display.get_source()

  local where = context.capture_source(from, opts.range)

  local task = async.run(function()
    local session, err = view and view.session, nil

    if not session then
      session, err = async.await(client.start({ agent = opts.agent }))
    end
    if err then return nil, err end

    tools.set_focus(from.win, from.buf)
    transcript.open(session, { source = from })

    local sent, send_err = client.send(session, prompt, where)

    if send_err then return nil, send_err end
    if not sent.task then return nil end

    return async.await(sent.task)
  end)

  async.detach(function()
    local _, err = async.await(task)
    if err and not (view and display.showing(view.session)) then warn(tostring(err)) end
  end)

  return task
end

local function start(agent_name)
  local from = display.get_source()
  local task = async.run(function()
    local session, err = async.await(client.start({ agent = agent_name }))

    if err then return nil, err end

    transcript.open(session, { source = from })

    return session
  end)

  async.detach(function()
    local _, err = async.await(task)
    if err then warn(tostring(err)) end
  end)

  return task
end

function actions.cancel()
  local view = transcript.view()
  local session = view and view.session

  if not (session and session:running()) then
    for _, candidate in ipairs(client.sessions()) do
      if candidate:running() then session = candidate end
    end
  end

  if session then composer.interrupt(session) end
end

function actions.fork()
  local view = transcript.view()

  if not view then return transcript.report(false, 'no session here') end

  return transcript.report(view:fork())
end

function actions.changes()
  return transcript.report(edits.show_changes(transcript.view() or display.last()))
end

local function scoped(action, scope)
  scope = scope ~= '' and scope or nil

  if scope and not edits.SCOPE[scope] then return false, 'choose edit, turn or session' end

  local here = transcript.view()

  if here then return edits[action](here, scope) end
  if scope and scope ~= edits.SCOPE.session then return false, scope .. ' needs the cursor in a transcript' end

  return edits[action](display.last(), edits.SCOPE.session)
end

function actions.revert(scope)
  return transcript.report(scoped('revert', scope))
end

function actions.quickfix(scope)
  return transcript.report(scoped('quickfix', scope))
end

function actions.permissions()
  local view = transcript.view() or display.last()

  if not view then return transcript.report(false, 'no session here') end

  return view:show_permissions()
end

local function choose_agent()
  local default = client.agent().name
  local names = client.agents()

  if #names <= 1 then return start(default) end

  table.sort(names, function(a, b)
    if a == default or b == default then return a == default end

    return a < b
  end)

  surfaces.pick({
    title = 'New session with',
    hints = choice_hints('start'),
    items = object.map(function(name)
      return { label = name, description = client.agent(name).description, agent = name }
    end, names),
    width = '50vw',
    max_height = 10,
    on_select = function(item)
      Timer.schedule(function()
        start(item.agent)
      end)
    end,
  })

  return true
end

function actions.waiting()
  return status.to_waiting()
end

function actions.new(opts)
  opts = opts or {}

  if opts.choose then return choose_agent() end

  return start(opts.agent)
end

function actions.compose(opts)
  local source = display.get_source()
  if opts and opts.picker then
    opts.picker:close()
    local origin = display.get_source()
    source.win, source.buf = origin.win, origin.buf
  end
  return compose.open(source)
end

function actions.retarget(view)
  return compose.pick_destination(view, start)
end

function actions.switch()
  return SessionPicker.launch({ dir = client.dir() })
end

local start_unwatch

function actions.register_events()
  composer.set_chooser(actions.retarget)
  inbox.watch()

  if start_unwatch then start_unwatch() end
  start_unwatch = client.on('start', function(session)
    if session.parent then
      Timer.defer(0, function()
        if session.state ~= 'closed' then transcript.open(session, { background = true }) end
      end)
    end
  end)

  return actions
end

return actions
