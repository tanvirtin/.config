local Screen = require('core.system.vt.Screen')
local ghostty = require('core.system.vt.ghostty')

local vt = {}

vt.COLS = Screen.COLS

function vt.available()
  return ghostty.load() ~= nil
end

function vt._reset(library)
  ghostty._reset(library)
end

function vt.open(opts)
  if not vt.available() then return nil end

  local screen = Screen((opts or {}).cols)

  return screen:open() and screen or nil
end

function vt.screen(bytes, opts)
  local screen = vt.open(opts)

  if not screen then return nil end

  local lines, runs = screen:write(bytes):read()

  screen:close()

  return lines, runs
end

return vt
