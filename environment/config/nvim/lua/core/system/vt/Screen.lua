local Object = require('core.Object')
local sgr = require('core.system.vt.sgr')
local ghostty = require('core.system.vt.ghostty')

local Screen = Object:extend()

Screen.COLS = 240
Screen.ROWS = 24

function Screen:constructor(cols)
  return { handle = ghostty.terminal(cols or Screen.COLS, Screen.ROWS) }
end

function Screen:open()
  return self.handle ~= nil
end

function Screen:write(bytes)
  ghostty.write(self.handle, (bytes:gsub('\r?\n', '\r\n')))

  return self
end

function Screen:read()
  local text = ghostty.format(self.handle)

  if not text then return nil end

  return sgr.parse(text, ghostty.palette)
end

function Screen:close()
  if not self.handle then return end

  ghostty.free(self.handle)
  self.handle = nil
end

return Screen
