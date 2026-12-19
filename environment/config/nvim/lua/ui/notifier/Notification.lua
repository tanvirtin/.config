local dataclass = require('core.dataclass')
local glyph = require('ui.design.glyph')
local object = require('core.utils.object')

local LEVEL = dataclass.enum({ 'debug', 'info', 'warn', 'error' })

local Notification = dataclass.define('Notification', {
  id = { type = 'number', required = true },
  message = { type = 'string', required = true },
  level = { type = 'string', required = true, enum = LEVEL },
  title = { type = 'string' },
  icon = { type = 'string' },
  key = { type = 'string' },
  count = { type = 'number', required = true },
  at = { type = 'number', required = true },
  timeout = { type = 'number', required = true },
})

Notification.LEVEL = LEVEL

Notification.STYLE = {
  debug = { icon = glyph.STATUS.hint, hl = 'UiMuted', echo = 'Comment' },
  info = { icon = glyph.STATUS.info, hl = 'UiInfo', echo = 'Normal' },
  warn = { icon = glyph.STATUS.warning, hl = 'UiWarn', echo = 'WarningMsg' },
  error = { icon = glyph.STATUS.failed, hl = 'UiError', echo = 'ErrorMsg' },
}

local BY_NUMBER = { [0] = 'debug', [1] = 'debug', [2] = 'info', [3] = 'warn', [4] = 'error' }

local BY_NAME = { trace = 'debug', warning = 'warn' }

function Notification.level_of(level)
  if type(level) == 'number' then return BY_NUMBER[level] end
  if type(level) ~= 'string' then return 'info' end

  local name = level:lower()

  name = BY_NAME[name] or name

  return dataclass.is_member(LEVEL, name) and name or 'info'
end

function Notification.text_of(message)
  if message == nil then return '' end
  if type(message) ~= 'string' then
    message = type(message) == 'table' and object.inspect(message) or tostring(message)
  end

  return (message:gsub('%s+$', ''))
end

function Notification:style()
  return Notification.STYLE[self.level]
end

function Notification:same(other)
  return other ~= nil and self.message == other.message and self.level == other.level and self.title == other.title
end

return Notification
