local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local async = lazy('harness.async')
local client = lazy('harness.client')
local notice = lazy('harness.ui.notice')
local inbox = lazy('harness.picker.inbox')
local format = require('harness.picker.format')

local PROMPT = format.PROMPT

local composer = {}

function composer:mail()
  if self._mode ~= 'sessions' or self._loading or self._compose then return self end

  local row = self._filtered[self._selected]

  if not row or not row.session then return self end

  local session = row.session

  self:close()

  Timer.schedule(function()
    require('harness.picker.ThreadPanel').launch({ session = session })
  end)

  return self
end

composer.SENT = { started = 'sent to', steered = 'steered', queued = 'queued for' }

function composer:_prompt()
  if self._compose then return string.format(format.COMPOSE, self._compose.session.key) end

  return PROMPT
end

function composer:compose()
  if self._mode ~= 'sessions' or self._loading then return self end

  local row = self._filtered[self._selected]

  if not row or not row.session then
    if row and row.stored then notice.info('resume this session to message it') end

    return self
  end

  self._compose = { session = row.session, draft = '' }
  self:_draw_input()
  self:_draw_footer()
  self:_focus_input()

  return self
end

function composer:_end_compose()
  self._compose = nil
  self:_draw_input()
  self:_draw_footer()
  self:_focus_input()

  return self
end

function composer:send(text)
  local compose = self._compose

  if not compose then return self end

  text = vim.trim(text or compose.draft)

  if text == '' then return self end

  local session = compose.session
  local sent, err = client.send(session, text, nil, { steer = true })

  if err then
    notice.warn('could not message ' .. session.key .. ': ' .. tostring(err))

    return self
  end

  if sent.task then sent.task:on_complete(function() end) end

  notice.info(composer.SENT[sent.how] .. ' ' .. session.key)
  inbox.read(session)
  self:_end_compose()
  self:refresh()
  async.drain()

  return self
end

return composer
