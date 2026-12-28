local lazy = require('core.lazy')

local Pane = lazy('ui.pact.Pane')
local Object = lazy('core.Object')
local glyph = lazy('ui.design.glyph')
local LayoutSpec = lazy('ui.layout.LayoutSpec')

local SessionPickerBody = Object:extend()

function SessionPickerBody:constructor(props)
  return {
    picker = props.picker,
    elements = {},
    drawing = false,
    _mounted = false,
  }
end

function SessionPickerBody:is_mounted()
  return self._mounted
end

function SessionPickerBody:mount()
  if self._mounted then return end

  self.elements.title = Pane({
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

  self.elements.input = Pane({
    buf_options = { modifiable = true, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = false,
      statuscolumn = ' ',
      winhl = 'Normal:UiNormal,LineNr:UiNormal,FloatBorder:UiArtifactBorder',
    },
    win_plot = {
      focusable = true,
      border = { '', '', '', '', '', glyph.LINE.rule, '', '' },
    },
  })

  self.elements.list = Pane({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = true,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal,CursorLine:UiSelected',
    },
    win_plot = { focusable = true },
  })

  self.elements.preview = Pane({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe', filetype = 'agent_ui' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = true,
      linebreak = true,
      breakindent = true,
      breakindentopt = 'list:-1',
      list = false,
      conceallevel = 2,
      concealcursor = 'nvic',
      fillchars = 'fold: ,eob: ',
      statuscolumn = ' ',
      winhl = 'Normal:UiNormal,LineNr:UiNormal,EndOfBuffer:UiNormal,FloatBorder:UiArtifactBorder',
    },
    win_plot = {
      focusable = false,
      border = { '', '', '', '', '', '', '', glyph.LINE.bar },
    },
  })

  self.elements.footer = Pane({
    buf_options = { modifiable = false, buflisted = false, bufhidden = 'wipe' },
    win_options = {
      cursorline = false,
      number = false,
      relativenumber = false,
      wrap = false,
      winhl = 'Normal:UiNormal,FloatBorder:UiArtifactBorder',
    },
    win_plot = {
      focusable = false,
      border = { '', glyph.LINE.rule, '', '', '', '', '', '' },
    },
  })

  self._mounted = true
end

function SessionPickerBody:get_layout_spec()
  return LayoutSpec.absolute(
    LayoutSpec.vertical({
      LayoutSpec.view(self.elements.title, { height = 1 }),
      LayoutSpec.view(self.elements.input, { height = 2 }),
      LayoutSpec.horizontal({
        LayoutSpec.view(self.elements.list, { flex = 3 }),
        LayoutSpec.view(self.elements.preview, { flex = 2 }),
      }, { flex = 1 }),
      LayoutSpec.view(self.elements.footer, { height = 2 }),
    }),
    {
      anchor = LayoutSpec.Anchor.CENTER,
      width = self.picker:width(),
      height = self.picker:height(),
    }
  )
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

function SessionPickerBody:open(on_destroy)
  self:mount()

  return Pane.open_group(self:get_layout_spec(), {
    mode = 'popup',
    before_destroy = function()
      self:unmount()
    end,
    on_destroy = on_destroy,
  })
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
