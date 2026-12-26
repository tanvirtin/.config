local sgr = require('core.system.vt.sgr')
local Screen = require('core.system.vt.Screen')
local ghostty = require('core.system.vt.ghostty')

local vt = {}

vt.COLS = Screen.COLS

function vt.available()
  return ghostty.load() ~= nil
end

function vt._reset(library)
  ghostty.reset(library)
end

function vt.open(opts)
  if not vt.available() then return nil end

  local screen = Screen((opts or {}).cols)

  return screen:open() and screen or nil
end

function vt.screen(bytes, opts)
  local screen = vt.open(opts)

  if not screen then return nil end

  local result = screen:write(bytes):read()

  screen:close()

  return result
end

function vt.plain(bytes)
  if not bytes:find('[\27\r\8]') then return bytes end

  local lines = (vt.screen(bytes) or {}).lines

  return lines and table.concat(lines, '\n') or sgr.strip(bytes)
end

return vt
