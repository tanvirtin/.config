local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local client = lazy('harness.client')
local Panel = require('surfaces.Panel')
local mail = lazy('harness.types.mail')
local Window = lazy('core.editor.Window')
local format = lazy('harness.picker.format')
local threads = lazy('harness.picker.threads')
local transcript = lazy('harness.transcript.view')

local ThreadPanel = Panel:extend()

ThreadPanel.EMPTY = 'No mail yet. Sessions write to each other with session_message.'

function ThreadPanel.markdown(session, now)
  local lines, targets = {}, {}
  local found = threads.of(session)

  if #found == 0 then return { ThreadPanel.EMPTY }, targets end

  for t, thread in ipairs(found) do
    if t > 1 then lines[#lines + 1] = '' end

    local count = #thread.messages

    lines[#lines + 1] = string.format('## with %s · %d %s', thread.peer, count, count == 1 and 'message' or 'messages')

    for _, message in ipairs(thread.messages) do
      lines[#lines + 1] = ''
      lines[#lines + 1] = string.format('**%s → %s** · %s', message.from, message.to, format.ago(now - message.at))
      targets[#lines] = message.to
      lines[#lines + 1] = ''

      vim.list_extend(lines, vim.split(message.text, '\n', { plain = true }))
    end
  end

  return lines, targets
end

function ThreadPanel:constructor(opts)
  local session = opts.session
  local instance = Panel.constructor(self, {
    title = 'Mail of ' .. session.key,
    owner = opts.owner,
    height = math.max(10, math.floor(Window.screen_height() * 0.7)),
  })

  instance.session = session
  instance._lines, instance._targets = ThreadPanel.markdown(session, Timer.now())

  return instance
end

function ThreadPanel:refresh()
  local lines, targets = ThreadPanel.markdown(self.session, Timer.now())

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

function ThreadPanel:close()
  if self._unwatch then self._unwatch() end

  self._unwatch = nil

  if self.state == 'closed' then return self end

  return Panel.close(self)
end

function ThreadPanel.launch(opts)
  local panel = require('surfaces').add(ThreadPanel(opts))
  local ok, err = pcall(panel.open, panel)

  if not ok then
    panel:close()
    error(err, 0)
  end

  return panel
end

return ThreadPanel
