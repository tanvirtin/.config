local lazy = require('core.lazy')

local event = lazy('core.event')
local client = lazy('agent_ui.client')
local context = lazy('agent_ui.context')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local composer = require('agent_ui.composer')
local TranscriptView = lazy('agent_ui.transcript.view.TranscriptView')

local display = {}

local views = {}
local current = {}
local mru = {}
local latest
local close_unwatch
local tab_group

function display._prune_mru(bufnr)
  for i = #mru, 1, -1 do
    if mru[i] == bufnr or not views[mru[i]] or not Buffer.exists(mru[i]) then table.remove(mru, i) end
  end

  if latest == bufnr then latest = mru[1] end
end

function display._touch_mru(bufnr)
  display._prune_mru(bufnr)
  table.insert(mru, 1, bufnr)
  latest = bufnr
end

function display.view(buf)
  return views[buf or Buffer.current_number()]
end

function display.shown()
  local out, seen = {}, {}

  for _, window in ipairs(Window.list_tab()) do
    local view = views[window:get_buffer().bufnr]

    if view and not seen[view] then
      seen[view] = true
      out[#out + 1] = view
    end
  end

  return out
end

function display.set_current(view)
  local tab = Window.current_tab()

  display._touch_mru(view.bufnr)

  if current[tab] == view.bufnr then return end

  current[tab] = view.bufnr

  for _, shown in ipairs(display.shown()) do
    for _, window in ipairs(shown:windows()) do
      shown:set_winbar(window)
    end
  end
end

function display.view_of(session)
  for buf, view in pairs(views) do
    if view.session == session and Buffer.exists(buf) then return view end
  end
end

function display.showing(session)
  local view = display.view_of(session)

  return view ~= nil and view:is_visible()
end

function display.buffer_of(session)
  local view = display.view_of(session)

  return view and view.bufnr or nil
end

function display.window()
  for _, window in ipairs(Window.list_tab()) do
    if views[window:get_buffer().bufnr] then return window.win_id end
  end
end

function display.last()
  local buf = current[Window.current_tab()]

  if buf and Buffer.exists(buf) and views[buf] then return views[buf] end

  local win_id = display.window()

  return win_id and views[Window(win_id):get_buffer().bufnr] or nil
end

function display._create(session, opts)
  local view = TranscriptView(session, {
    composer = composer,
    display = display,
    source = opts.source,
  })

  views[view.bufnr] = view
  view:bind(view:bindings())
  view:mount({
    on_enter = function()
      display.set_current(view)
    end,
    on_dispose = function()
      views[view.bufnr] = nil
      display._prune_mru(view.bufnr)

      for tab, buf in pairs(current) do
        if buf == view.bufnr then current[tab] = nil end
      end
    end,
  })

  return view
end

function display.get_source()
  local view = display.view()

  if view and (view.source.items or Buffer.exists(view.source.buf)) then return view.source end

  return context.get_source(Window.get_current())
end

function display.open(session, opts)
  opts = opts or {}

  local view = display.view_of(session)

  if not view then view = display._create(session, opts) end

  if opts.source then
    view.source = opts.source
  elseif opts.source_win then
    view.source = { win = opts.source_win, buf = opts.source_buf }
  end

  if not opts.background then
    local window = Window.get_current()

    if composer.owns(window:get_buffer().bufnr) then window = view:windows()[1] or Window.split_top() end

    view:show_in(window)
    display.set_current(view)
  end

  return view.bufnr
end

function display.select_session(session, source)
  local view = display.view_of(session)

  if source then
    local buf = display.open(session, { background = true, source = source })
    view = display.view(buf)
  end

  if view then display.set_current(view) end
end

function display._live()
  local out = {}

  for buf, view in pairs(views) do
    if Buffer.exists(buf) and view.session.state ~= 'closed' then out[#out + 1] = view end
  end

  table.sort(out, function(a, b)
    return a.bufnr < b.bufnr
  end)

  return out
end

function display._elsewhere()
  local live = display._live()

  for _, buf in ipairs(mru) do
    for _, view in ipairs(live) do
      if view.bufnr == buf then return { view = view } end
    end
  end

  for _, view in ipairs(live) do
    if view.bufnr == latest then return { view = view } end
  end

  if #live == 1 then return { view = live[1] } end
  if #live > 1 then return { choices = live } end
end

function display.target()
  local shown = display.shown()
  local view = display.last()

  if view then
    if #shown == 0 then return { view = view } end

    for _, candidate in ipairs(shown) do
      if candidate == view then return { view = view } end
    end
  end

  if #shown == 1 then return { view = shown[1] } end
  if #shown > 1 then return { choices = shown } end

  return display._elsewhere()
end

function display.is_target(view, window)
  if window:get_tab() ~= Window.current_tab() then return false end
  if display.last() ~= view then return false end

  return #display.shown() > 1
end

function display.forget(session)
  local view = display.view_of(session)

  if view then pcall(view.buffer.delete, view.buffer, { force = true }) end
end

function display.register_events()
  if close_unwatch then close_unwatch() end
  if tab_group then tab_group.dispose() end

  close_unwatch = client.on('close', function(session)
    local view = display.view_of(session)

    if view and not view:is_visible() then display.forget(session) end
  end)

  tab_group = event.augroup('agent_ui.display')
  tab_group.on('TabClosed', function(args)
    local tab = tonumber(args.match)

    if tab then current[tab] = nil end
  end)

  return display
end

function display.reveal(session, origin, source)
  local view = display.view_of(session)
  local window = Window.find(origin)

  if view and view:is_visible() then
    if not (window and window:get_buffer().bufnr == view.bufnr) then window = view:windows()[1] end

    view:land(window)

    return window.win_id
  end

  if window then
    window:focus()
  else
    window = Window.split_top()
    window:reset_options({ 'winfixheight', 'signcolumn', 'winbar' })
  end

  display.open(session, { source = source })

  return Window.get_current().win_id
end

return display
