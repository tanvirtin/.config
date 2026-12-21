local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local str = lazy('core.utils.str')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local notice = lazy('agent_ui.ui.notice')
local inbox = lazy('agent_ui.picker.inbox')
local format = require('agent_ui.picker.format')

local PROMPT = format.PROMPT

local composer = {}

function composer:mail()
  if self._mode ~= 'sessions' or self._loading or self._compose then return self end

  local row = self._filtered[self._selected]

  if not row or not row.session then return self end

  local session = row.session

  self:close()

  Timer.schedule(function()
    require('agent_ui.picker.ThreadPanel').launch({ session = session })
  end)

  return self
end

composer.SENT = { started = 'sent to', steered = 'steered', queued = 'queued for' }

function composer:_prompt()
  if self._compose then return string.format(format.COMPOSE, self._compose.session.key) end

  return PROMPT
end

function composer:get_message()
  local line = self._body.elements.input:get_lines()[1] or ''
  local prompt = self:_prompt()

  return str.starts_with(line, prompt) and line:sub(#prompt + 1) or ''
end

function composer:compose()
  if self._compose then return self end
  if self._mode ~= 'sessions' or self._loading then return self end

  local row = self._filtered[self._selected]

  if not row or not row.session then
    if row and row.stored then notice.info('resume this session to message it') end

    return self
  end

  self._pending_delete = nil
  self._compose = { session = row.session, draft = self._messages[row.session] or '' }
  self:draw_input()
  self:_draw_footer()
  self:_focus_input()

  return self
end

function composer:_end_compose(sent)
  self._messages[self._compose.session] = not sent and self:get_message() or nil
  self._compose = nil
  self:draw_input()
  self:_draw_footer()
  self:_focus_input()

  return self
end

function composer:send(text)
  local compose = self._compose

  if not compose then return self end

  text = str.trim(text or self:get_message())

  if text == '' then return self end

  local session = compose.session
  local sent, err = client.send(session, text, nil, { steer = true })

  if err then
    notice.warn('could not message ' .. session.key .. ': ' .. tostring(err))

    return self
  end

  notice.info(composer.SENT[sent.how] .. ' ' .. session.key)
  inbox.read(session)
  self:_end_compose(true)
  self:refresh()
  async.drain()

  return self
end

return composer
