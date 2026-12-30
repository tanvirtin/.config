local lazy = require('core.lazy')

local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local Picker = lazy('surfaces.Picker')
local List = lazy('surfaces.List')
local InfoLens = lazy('hosts.nvim.info_popup')
local Scene = lazy('surfaces.Scene')
local Canvas = lazy('surfaces.Canvas')

local surfaces = require('surfaces.registry').create()
surfaces.Panel = require('hosts.nvim.panel').create_class()

function surfaces.jump(item, how, win)
  local origin = Window.find(win)

  if origin then origin:focus() end

  local bufnr = item.data and item.data.bufnr

  if Buffer.exists(bufnr) and (how or 'edit') == 'edit' then
    Window.get_current():set_buffer(Buffer(bufnr))
  elseif item.path then
    Window.open_path(item.path, how)
  else
    return
  end

  if item.line then
    local window = Window.get_current()
    local last = window:get_buffer():get_line_count()

    window:set_cursor({ math.min(item.line, last), math.max((item.col or 1) - 1, 0) })
    window:normal('zz')
  end
end

function surfaces.pick(opts)
  return surfaces.add(Picker(opts)):open()
end

function surfaces.list(opts)
  return surfaces.add(List(opts)):open()
end

function surfaces.panel(opts)
  return surfaces.add(surfaces.Panel(opts)):open()
end

function surfaces.info(opts)
  return surfaces.add(InfoLens.create(opts or {}, surfaces.panel)):begin()
end

function surfaces.scene(opts)
  local scene = surfaces.add(Scene(opts))
  local ok, err = pcall(scene.open, scene)

  if not ok then
    scene:close()
    error(err, 0)
  end

  return scene
end

function surfaces.canvas(opts)
  return surfaces.add(Canvas(opts)):open()
end

return surfaces
