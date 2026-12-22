local View = require('ui.View')
local Component = require('ui.Component')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local LayoutSpec = require('ui.layout.LayoutSpec')

local M = {}

local TestComponent = Component({})

function TestComponent:constructor(props)
  local Base = getmetatable(TestComponent)
  local instance = Base.constructor(self, props)
  instance._log = {}
  return instance
end

function TestComponent:on_mount()
  table.insert(self._log, 'did_mount')
end

function TestComponent:get_layout_spec()
  return LayoutSpec.view(self._element, { flex = 1 })
end

M.TestComponent = TestComponent

function M.mount(config)
  local view = View()
  view:render(config)
  return view
end

function M.cleanup_ui()
  pcall(function()
    for _, window in ipairs(Window.list()) do
      if window:is_floating() then pcall(window.close, window) end
    end
  end)
  pcall(function()
    for _, buffer in ipairs(Buffer.get_all()) do
      if buffer:is_valid() then pcall(buffer.delete, buffer, { force = true }) end
    end
  end)
end

function M.count_floating_windows()
  local count = 0
  for _, window in ipairs(Window.list()) do
    if window:is_floating() then count = count + 1 end
  end
  return count
end

return M
