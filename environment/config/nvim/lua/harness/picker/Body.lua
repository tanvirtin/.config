local lazy = require('core.lazy')

local Component = lazy('ui.Component')
local Element = lazy('ui.elements.Element')
local LayoutSpec = lazy('ui.layout.LayoutSpec')

local SessionPickerBody = Component:extend()

function SessionPickerBody:constructor(props)
  local instance = Component.constructor(self, props)

  instance.picker = props.picker
  instance.elements = {}
  instance._drawing = false

  return instance
end

function SessionPickerBody:mount()
  if self._mounted then return end

  self.elements.title = Element({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal',
    },
    win_plot = { focusable = false },
  })

  self.elements.input = Element({
    buf_options = { modifiable = true, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal',
    },
    win_plot = { focusable = true },
  })

  self.elements.list = Element({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = true,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal,FloatBorder:UiBorder,CursorLine:UiSelected',
    },
    win_plot = { focusable = true, border = 'rounded' },
    surface = { elevation = 'raised' },
  })

  self.elements.detail = Element({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = true,
      linebreak = true,
      winhl = 'Normal:UiNormal,FloatBorder:UiBorder',
    },
    win_plot = { focusable = false, border = 'rounded', title = ' Details ', title_pos = 'left' },
    surface = { elevation = 'raised' },
  })

  self.elements.preview = Element({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe', filetype = 'harness' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = true,
      linebreak = true,
      breakindent = true,
      list = false,
      conceallevel = 2,
      concealcursor = 'nvic',
      fillchars = 'eob: ',
      winhl = 'Normal:UiNormal,FloatBorder:UiBorder',
    },
    win_plot = { focusable = false, border = 'rounded', title = ' Transcript ', title_pos = 'left' },
    surface = { elevation = 'raised' },
  })

  self.elements.footer = Element({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal',
    },
    win_plot = { focusable = false },
  })

  self._mounted = true
end

function SessionPickerBody:get_layout_spec()
  return LayoutSpec.absolute(
    LayoutSpec.vertical({
      LayoutSpec.view(self.elements.title, { height = 1 }),
      LayoutSpec.view(self.elements.input, { height = 1 }),
      LayoutSpec.horizontal({
        LayoutSpec.view(self.elements.list, { flex = 4 }),
        LayoutSpec.vertical({
          LayoutSpec.view(self.elements.detail, { flex = 2 }),
          LayoutSpec.view(self.elements.preview, { flex = 3 }),
        }, { flex = 3 }),
      }, { flex = 1 }),
      LayoutSpec.view(self.elements.footer, { height = 1 }),
    }),
    {
      anchor = LayoutSpec.Anchor.CENTER,
      width = self.picker:width(),
      height = self.picker:height(),
    }
  )
end

function SessionPickerBody:on_mount()
  self.elements.input:set_buf_var('completion', false)
  self.picker:_bind(self)
  self.picker:_draw_input()
  self.picker:refresh()
  self.elements.input:focus()
  self.elements.input:start_insert()
end

function SessionPickerBody:unmount()
  if not self._mounted then return end

  if self.elements.input then self.elements.input:stop_insert() end

  for _, element in pairs(self.elements) do
    element:unmount()
  end

  self.elements = {}
  self._mounted = false
end

return SessionPickerBody
