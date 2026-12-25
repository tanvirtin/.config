local lazy = require('core.lazy')

local asks = lazy('agent_ui.asks')
local notifier = lazy('ui.notifier')
local Object = require('core.Object')
local Window = require('core.editor.Window')
local theme = lazy('agent_ui.transcript.theme')
local ASK = require('agent_ui.types.events').ASK

local WaitingNotice = Object:extend()

function WaitingNotice:constructor(session, bufnr, buffer_of)
  return { session = session, bufnr = bufnr, buffer_of = buffer_of, notice_id = nil }
end

function WaitingNotice:shown()
  local buffers = { [self.bufnr] = true }

  for _, holder in ipairs(asks.get_holders(self.session)) do
    local bufnr = self.buffer_of and self.buffer_of(holder)

    if bufnr then buffers[bufnr] = true end
  end

  for _, window in ipairs(Window.list_tab()) do
    if buffers[window:get_buffer().bufnr] then return true end
  end

  return false
end

function WaitingNotice:dismiss()
  if self.notice_id ~= nil then
    notifier.dismiss(self.notice_id)
    self.notice_id = nil
  end
end

function WaitingNotice:announce()
  local waiting = self.session:waiting()

  if #waiting == 0 or self:shown() then
    self:dismiss()
    return
  end

  local what = waiting[1].title or waiting[1].tool or 'a tool'
  local why = waiting[1].kind == ASK.elicitation and 'waiting for your answer' or 'waiting for permission'

  self.notice_id = notifier.notify(string.format('%s: %s: %s', self.session.key, why, what), 'warn', {
    id = 'agent_ui.waiting:' .. tostring(self.session.key),
    title = 'Agent',
    icon = theme.WAITING_ICON[1]:gsub('%s+$', ''),
  })
end

return WaitingNotice
