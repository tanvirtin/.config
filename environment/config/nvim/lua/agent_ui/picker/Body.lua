local lazy = require('core.lazy')

local pact = require('ui.pact')
local Object = lazy('core.Object')

local SessionPickerBody = Object:extend()

function SessionPickerBody:constructor(props)
  return {
    picker = props.picker,
    elements = {},
    drawing = false,
    _mounted = false,
    _handle = nil,
  }
end

function SessionPickerBody:is_mounted()
  return self._mounted
end

function SessionPickerBody:unmount()
  if not self._mounted then return end

  if self.elements.input then self.elements.input:stop_insert() end

  self.elements = {}
  self._mounted = false
end

function SessionPickerBody:open(on_destroy)
  local handle, err = pact.mount('session_picker_layout', 'SessionPickerLayout', {
    props = {
      width = self.picker:width(),
      height = self.picker:height(),
    },
    before_destroy = function()
      self:unmount()
    end,
    on_close = on_destroy,
  })
  if err then error(err) end

  self._handle = handle
  self.elements = handle.panes
  self._mounted = true

  return handle
end

function SessionPickerBody:activate()
  self.elements.input:set_buf_var('completion', false)
  self.picker:bind_keys(self)
  self.picker:draw_input()
  self.picker:refresh()
  self.elements.input:focus()
  self.elements.input:start_insert()
end

return SessionPickerBody
