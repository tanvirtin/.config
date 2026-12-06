local lazy = require('core.lazy')

local notifier = lazy('ui.notifier')
local Object = require('core.Object')
local display = lazy('agent_ui.ui.display')
local Window = require('core.editor.Window')
local theme = lazy('agent_ui.transcript.theme')
local ASK = require('agent_ui.types.events').ASK
local presenter = lazy('agent_ui.asks.presenter')

local WaitingNotice = Object:extend()

function WaitingNotice:constructor(session, bufnr)
  return { session = session, bufnr = bufnr }
end

function WaitingNotice:shown()
  local buffers = { [self.bufnr] = true }

  for _, holder in ipairs(presenter.holders(self.session)) do
    local bufnr = display.buffer_of(holder)

    if bufnr then buffers[bufnr] = true end
  end

  for _, window in ipairs(Window.list_tab()) do
    if buffers[window:get_buffer().bufnr] then return true end
  end

  return false
end

function WaitingNotice:announce()
  local waiting = self.session:waiting()

  if #waiting == 0 or self:shown() then return end

  local what = waiting[1].title or waiting[1].tool or 'a tool'
  local why = waiting[1].kind == ASK.elicitation and 'waiting for your answer' or 'waiting for permission'

  notifier.notify(
    string.format('%s: %s: %s', self.session.key, why, what),
    'warn',
    { title = 'Agent', icon = theme.WAITING_ICON[1]:gsub('%s+$', '') }
  )
end

return WaitingNotice
