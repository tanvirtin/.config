local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local surfaces = lazy('surfaces')
local async = lazy('agent_ui.async')
local tools = lazy('nvim_mcp.tools')
local client = lazy('agent_ui.client')
local context = lazy('agent_ui.context')
local notice = lazy('agent_ui.ui.notice')
local status = lazy('agent_ui.ui.status')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local keymap = lazy('core.editor.keymap')
local composer = lazy('agent_ui.composer')
local display = lazy('agent_ui.ui.display')
local geometry = lazy('agent_ui.composer.geometry')
local transcript = lazy('agent_ui.transcript.view')
local global_keys = lazy('agent_ui.ui.global_keys')
local edits = lazy('agent_ui.transcript.view.edits')
local session_types = lazy('agent_ui.types.session')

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

local function source()
  local view = transcript.view()

  if view and Buffer.exists(view.source_buf) then return { win = view.source_win, buf = view.source_buf } end

  local window = Window.get_current()

  return { win = window.win_id, buf = window:get_buffer().bufnr }
end

function actions.ask(prompt, opts)
  opts = opts or {}

  local view = current_view()
  local from = source()

  local where = context.capture_buffer(from.buf, opts.range)

  local task = async.run(function()
    local session, err = view and view.session, nil

    if not session then
      session, err = async.await(client.start({ agent = opts.agent }))
    end
    if err then return nil, err end

    tools.set_focus(from.win, from.buf)
    transcript.open(session, { source_win = from.win, source_buf = from.buf })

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
  local from = source()
  local task = async.run(function()
    local session, err = async.await(client.start({ agent = agent_name }))

    if err then return nil, err end

    transcript.open(session, { source_win = from.win, source_buf = from.buf })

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

local function referenceable(buf)
  local name = Buffer(buf):get_name()

  return name ~= '' and not name:match('^%w+://')
end

local function inline_request(line)
  local window = Window.get_current()

  if not geometry.inline_fits(window) then return nil end

  return { win = window.win_id, line = line or window:get_cursor()[1] }
end

local function attach_to(session, buf, range, inline)
  if inline or not composer.is_open(session) then
    composer.open(session, {
      display = display,
      insert = true,
      source = inline and { win = inline.win, buf = Window(inline.win):get_buffer().bufnr } or nil,
      inline = inline,
    })
  end

  return composer.attach(buf, range, session)
end

local function choose_session(shown, buf, range, inline)
  local items = {}

  for _, view in ipairs(shown) do
    if view.session.state ~= 'closed' then
      items[#items + 1] = {
        label = view.session.key .. ' ' .. session_types.label(view.session),
        description = view.session:running() and 'running' or 'idle',
        view = view,
      }
    end
  end

  if #items == 0 then
    return transcript.report(false, 'no session to attach this to; start one with ' .. global_keys.sessions())
  end

  keymap.feed('<Esc>', 'nx')

  surfaces.pick({
    title = 'Attach the selection to',
    items = items,
    width = '50vw',
    max_height = 10,
    hints = choice_hints('attach'),
    on_select = function(item)
      Timer.schedule(function()
        display.set_current(item.view)
        attach_to(item.view.session, buf, range, inline)
      end)
    end,
  })

  return true
end

local function attach_range(buf, range, inline)
  if not referenceable(buf) then return transcript.report(false, 'select lines in a file to reference them') end

  local view, shown = display.target()

  if shown then return choose_session(shown, buf, range, inline) end

  if not view or view.session.state == 'closed' then
    return transcript.report(false, 'no session to attach this to; start one with ' .. global_keys.sessions())
  end

  return attach_to(view.session, buf, range, inline)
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
    items = vim.tbl_map(function(name)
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

local function pick_session(title, current, on_pick)
  local items = {}

  for _, session in ipairs(client.sessions(client.dir())) do
    if session.state ~= 'closed' then
      items[#items + 1] = {
        label = session.key .. ' ' .. session_types.label(session),
        description = (session:running() and 'running' or 'idle') .. (session.key == current and ', current' or ''),
        session = session,
      }
    end
  end

  items[#items + 1] = { label = 'New session', description = client.agent().name, new = true }

  surfaces.pick({
    title = title,
    items = items,
    width = '50vw',
    max_height = 10,
    hints = choice_hints('choose'),
    on_select = function(item)
      Timer.schedule(function()
        if not item.new then return on_pick(item.session) end

        local operation = start()
        async.detach(function()
          local session, err = async.await(operation)
          if not err and session then on_pick(session) end
        end)
      end)
    end,
  })

  return true
end

local function compose_for(session, from, inline)
  local view = display.view_of(session)

  if view then display.set_current(view) end

  return composer.open(session, { display = display, insert = true, source = from, inline = inline })
end

function actions.compose()
  local window = Window.get_current()
  local range = window:visual_lines()

  if range then return attach_range(window:get_buffer().bufnr, range, inline_request(range[1])) end

  local from = source()
  local inline = inline_request()
  local view = display.target()

  if view and view.session.state ~= 'closed' then return compose_for(view.session, from, inline) end

  return pick_session('Compose for', nil, function(session)
    compose_for(session, from, inline)
  end)
end

function actions.retarget(view)
  return pick_session('Send this to', view.session.key, function(session)
    local shown = display.view_of(session)

    if shown then display.set_current(shown) end

    composer.retarget(view, session)
  end)
end

function actions.switch()
  return require('agent_ui.picker.SessionPicker').launch({ dir = client.dir() })
end

composer.set_chooser(actions.retarget)

require('agent_ui.picker.inbox').watch()

client.on('start', function(session)
  if session.parent then Timer.defer(0, function()
    transcript.open(session, { background = true })
  end) end
end)

return actions
