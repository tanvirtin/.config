local lazy = require('core.lazy')

local text = lazy('core.text')
local Timer = lazy('core.Timer')
local surfaces = lazy('surfaces')
local str = lazy('core.utils.str')
local client = lazy('agent_ui.client')
local Panel = require('surfaces.Panel')
local mail = lazy('agent_ui.types.mail')
local Window = lazy('core.editor.Window')
local format = lazy('agent_ui.picker.format')
local pact_render = require('ui.pact.render')
local threads = lazy('agent_ui.picker.threads')
local transcript = lazy('agent_ui.transcript.view')
local thread_view = require('ui.pact.gen.thread_panel')

local ThreadPanel = Panel:extend()

ThreadPanel.EMPTY = 'No mail yet. Sessions write to each other with session_message.'

ThreadPanel.WIDTH = 0.7

function ThreadPanel._count_wrapped_rows(line, width)
  if line == '' then return 1 end

  local rows, used = 1, 0

  for word in line:gmatch('%S+') do
    local length = text.width(word)

    if used > 0 and used + 1 + length > width then
      rows = rows + 1
      used = 0
    end

    if length > width then
      rows = rows + math.floor((length - 1) / width)
      length = ((length - 1) % width) + 1
      used = length
    elseif used > 0 then
      used = used + 1 + length
    else
      used = length
    end
  end

  return rows
end

function ThreadPanel._count_visual_rows(lines, width)
  local rows = 0

  for _, line in ipairs(lines) do
    rows = rows + ThreadPanel._count_wrapped_rows(line, width)
  end

  return rows
end

function ThreadPanel._get_height(lines)
  local width = math.max(20, math.floor(Window.screen_width() * ThreadPanel.WIDTH))
  local wanted = ThreadPanel._count_visual_rows(lines, width) + 2
  local room = math.max(10, Window.screen_height() - 2)

  return math.min(wanted, room)
end

function ThreadPanel.markdown(session, now)
  local found = threads.of(session)
  local thread_models = {}
  local target_by_key = {}

  for thread_index, thread in ipairs(found) do
    local count = #thread.messages
    local thread_id = tostring(thread_index) .. ':' .. tostring(thread.peer)
    local message_models = {}

    for msg_index, message in ipairs(thread.messages) do
      local msg_id = tostring(msg_index)
      local body_lines = {}
      for line_index, line in ipairs(str.split(message.text, '\n', { plain = true })) do
        body_lines[#body_lines + 1] = { id = tostring(line_index), line = line }
      end

      target_by_key[thread_id .. '/' .. msg_id] = message.to
      message_models[#message_models + 1] = {
        id = msg_id,
        heading = string.format('**%s → %s** · %s', message.from, message.to, format.ago(now - message.at)),
        target = tostring(message.to),
        body_lines = body_lines,
      }
    end

    thread_models[#thread_models + 1] = {
      id = thread_id,
      has_leading_gap = thread_index > 1,
      heading = string.format('## with %s · %d %s', thread.peer, count, count == 1 and 'message' or 'messages'),
      messages = message_models,
    }
  end

  local projected, err = pact_render.build_view(thread_view.ThreadPanel, {
    initial_ports = {
      panel = {
        model = {
          id = tostring(session.key),
          empty = #found == 0,
          empty_text = ThreadPanel.EMPTY,
          threads = thread_models,
        },
      },
    },
  })
  if err then error(err) end

  local targets = {}
  for _, hit in ipairs(projected.plan.hits) do
    local target = target_by_key[hit.key]
    if target then targets[hit.row_start + 1] = target end
  end

  return { lines = projected.plan.lines, targets = targets }
end

function ThreadPanel:constructor(opts)
  local session = opts.session
  local rendered = ThreadPanel.markdown(session, Timer.now())
  local lines, targets = rendered.lines, rendered.targets
  local instance = Panel.constructor(self, {
    title = 'Mail of ' .. session.key,
    owner = opts.owner,
    height = ThreadPanel._get_height(lines),
  })

  instance.session = session
  instance._lines, instance._targets = lines, targets

  return instance
end

function ThreadPanel:refresh()
  local rendered = ThreadPanel.markdown(self.session, Timer.now())
  local lines, targets = rendered.lines, rendered.targets

  self._targets = targets
  self:set_markdown(lines)

  return self
end

function ThreadPanel:target_at(lnum)
  local offset = #self:_content() - #self._lines

  for row = lnum - offset, 1, -1 do
    if self._targets[row] then return self._targets[row] end
  end
end

function ThreadPanel:get_bufnr()
  return self._body:get_bufnr()
end

function ThreadPanel:close()
  if self._unwatch then self._unwatch() end

  self._unwatch = nil

  if self.state == 'closed' then return self end

  return Panel.close(self)
end

function ThreadPanel:jump(lnum)
  local key = self:target_at(lnum or self._body:get_lnum())
  local session = key and client.session(key)

  if not session then return self end

  self:close()

  Timer.schedule(function()
    transcript.open(session)
  end)

  return self
end

function ThreadPanel:open()
  Panel.open(self)

  self._body:with_element(function(element)
    local win = element:get_window()

    if not (win and win:is_valid()) then return end

    local winhl = win:get_option('winhl') or ''

    if not winhl:find('NonText:', 1, true) then win:set_option('winhl', winhl .. ',NonText:UiMuted') end
  end)

  for _, key in ipairs({ '<CR>', 'gd' }) do
    self._body:set_keymap('n', key, function()
      self:jump()
    end, 'Open the transcript this message landed in')
  end

  self._unwatch = client.on({ 'event' }, function(_, update)
    if not self:is_open() then return self:close() end
    if update and update.kind == 'prompt' and mail.parse(update.text) then self:refresh() end
  end)

  return self
end

function ThreadPanel.launch(opts)
  local panel = surfaces.add(ThreadPanel(opts))
  local ok, err = pcall(panel.open, panel)

  if not ok then
    panel:close()
    error(err, 0)
  end

  return panel
end

return ThreadPanel
