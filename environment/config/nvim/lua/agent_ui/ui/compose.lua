local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local surfaces = lazy('surfaces')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local context = lazy('agent_ui.context')
local notice = lazy('agent_ui.ui.notice')
local Window = lazy('core.editor.Window')
local keymap = lazy('core.editor.keymap')
local composer = lazy('agent_ui.composer')
local display = lazy('agent_ui.ui.display')
local target = lazy('agent_ui.composer.target')
local geometry = lazy('agent_ui.composer.geometry')
local transcript = lazy('agent_ui.transcript.view')
local excerpt = lazy('agent_ui.context.transcript')
local session_types = lazy('agent_ui.types.session')

local compose = {}

function compose._pick(sessions, title, current, on_pick, on_new)
  local items = {}

  for _, session in ipairs(sessions) do
    if session.state ~= 'closed' then
      items[#items + 1] = {
        label = session.key .. ' ' .. session_types.label(session),
        description = (session:running() and 'running' or 'idle') .. (session.key == current and ', current' or ''),
        session = session,
      }
    end
  end

  if on_new then items[#items + 1] = { label = 'New session', description = client.agent().name } end

  surfaces.pick({
    title = title,
    items = items,
    width = '50vw',
    max_height = 10,
    hints = { { '<CR>', 'choose' }, { '<C-n>/<C-p>', 'move' }, { '<Esc>', 'close' } },
    on_select = function(item)
      Timer.schedule(function()
        if item.session then return on_pick(item.session) end
        return on_new()
      end)
    end,
  })

  return true
end

function compose._open(session, request)
  local from, range = request.source, request.range
  display.select_session(session, from)

  if not range or request.inline or not composer.is_open(session) then
    local element = composer.open(session, {
      display = display,
      insert = true,
      source = from,
      items = request.items,
      inline = request.inline,
    })
    if not range then return element end
  end

  return composer.attach(from.buf, range, session)
end

function compose._start(request)
  async.detach(function()
    local session, err = async.await(client.start({}))

    if err then return notice.warn(tostring(err)) end

    local window = Window.find(request.source.win)
    if window and window:get_buffer().bufnr == request.source.buf then compose._open(session, request) end
  end)

  return true
end

function compose.open(from)
  local window = Window.get_current()
  local buffer = window:get_buffer()

  if composer.owns(buffer.bufnr) then return composer.view():focus(true) end

  local range = window:visual_lines()
  if range then
    local name = buffer:get_name()
    if name == '' or name:match('^%w+://') then
      return transcript.report(false, 'select lines in a file to reference them')
    end
  end

  local request = { source = from, range = range }
  local current = display.view()
  if current then
    request.items = context.get_items(from)
    request.items[#request.items + 1] = excerpt.capture(window, current)
  end
  if geometry.inline_fits(window) then
    request.inline = { win = window.win_id, line = range and range[1] or window:get_cursor()[1] }
  end

  local view, shown = display.target()
  if range and shown then
    local sessions = {}
    for _, candidate in ipairs(shown) do
      sessions[#sessions + 1] = candidate.session
    end
    keymap.feed('<Esc>', 'nx')
    return compose._pick(sessions, 'Attach the selection to', nil, function(session)
      compose._open(session, request)
    end)
  end

  local session, choices = target.resolve(view and view.session, client.sessions(client.dir()))
  if session then return compose._open(session, request) end

  if range then keymap.feed('<Esc>', 'nx') end
  if #choices == 0 then return compose._start(request) end

  return compose._pick(choices, 'Compose for', nil, function(selected)
    compose._open(selected, request)
  end, function()
    compose._start(request)
  end)
end

function compose.pick_destination(view, start)
  return compose._pick(client.sessions(client.dir()), 'Send this to', view.session.key, function(session)
    display.select_session(session)
    composer.retarget(view, session)
  end, function()
    local operation = start()
    async.detach(function()
      local session, err = async.await(operation)
      if not err and session then composer.retarget(view, session) end
    end)
  end)
end

return compose
