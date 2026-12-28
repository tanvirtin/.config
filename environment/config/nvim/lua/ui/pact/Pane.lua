local lazy = require('core.lazy')

require('ui.hl')

local event = lazy('core.event')
local Object = lazy('core.Object')
local list = lazy('core.utils.list')
local mouse = lazy('core.editor.mouse')
local object = lazy('core.utils.object')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local surface = lazy('ui.pixel.surface')
local Backdrop = lazy('ui.pixel.Backdrop')
local LayoutSpec = lazy('ui.layout.LayoutSpec')
local LayoutBounds = lazy('ui.layout.LayoutBounds')
local LayoutContext = lazy('ui.layout.LayoutContext')
local LayoutCalculator = lazy('ui.layout.LayoutCalculator')

local Pane = Object:extend()

function Pane:constructor(props)
  props = props or {}

  return {
    _buffer = nil,
    _window = nil,
    _mounted = false,
    _surface_prop = props.surface,
    _surface = nil,
    _backdrop = nil,
    _win_plot = object.assign({}, props.win_plot or {}),
    _config = {
      window_mode = props.window_mode,
      buf_options = props.buf_options or {
        modifiable = false,
        buflisted = false,
        bufhidden = 'wipe',
      },
      win_options = props.win_options or {
        winhl = 'Normal:UiNormal',
        signcolumn = 'auto',
        wrap = false,
        number = false,
        cursorline = false,
      },
    },
  }
end

function Pane:_is_float()
  local mode = self._config.window_mode

  return mode == 'floating' or mode == 'popup' or mode == 'lens'
end

function Pane:_is_split()
  local plot = self._win_plot or {}

  return not self:_is_float() and (plot.relative or '') == ''
end

function Pane:_resolve_surface()
  if not self._surface_prop or not Backdrop.available() then return nil end
  if not self:_is_float() and not self:_is_split() then return nil end

  return surface.resolve(self._surface_prop)
end

function Pane:_build_window_options()
  local options = self._config.win_options

  if not self._surface then return options end
  if self:_is_float() then return object.extend(options, { winhl = surface.winhl(options.winhl) }) end

  local extra = {}

  if options.winbar and options.winbar ~= '' then
    for _, group in ipairs(surface.winbar_groups) do
      extra[#extra + 1] = group .. ':' .. group
    end
  end

  local winhl = table.concat(list.extend({ options.winhl or '' }, extra), ',')

  return object.extend(options, { winhl = surface.winhl(winhl), statuscolumn = ' ' })
end

function Pane:_apply_win_options()
  if not self._window or not self._window:is_valid() then return self end

  for key, value in pairs(self:_build_window_options()) do
    self._window:set_option(key, value)
  end

  return self
end

function Pane:_mount_backdrop()
  if not self._surface then return self end

  local card = self._surface
  local window = self._window

  self._backdrop = Backdrop({
    window = window,
    key = card.focus and function()
      return tostring(window:is_focused())
    end or nil,
    draw = function(bitmap, size)
      surface.draw(bitmap, size, card, window:is_focused())
    end,
  })
  self._backdrop:refresh()

  return self
end

function Pane:_destroy_backdrop()
  if self._backdrop then self._backdrop:destroy() end
  self._backdrop = nil

  return self
end

function Pane:_refresh_backdrop()
  if self._backdrop then self._backdrop:refresh() end

  return self
end

function Pane:is_mounted()
  return self._mounted
end

function Pane:is_valid()
  return self._mounted and self._buffer and self._buffer:is_valid() and self._window and self._window:is_valid()
end

function Pane:set_window_mode(mode)
  self._config.window_mode = mode

  return self
end

function Pane:apply_layout(win_plot)
  local border = self._win_plot and self._win_plot.border
  local slot = win_plot.slot

  win_plot = object.assign({}, win_plot)
  win_plot.slot = nil

  if slot and border and win_plot.width and win_plot.height then
    local bounds = Window.border_sides(border)
    win_plot.width = math.max(1, win_plot.width - bounds.left - bounds.right)
    win_plot.height = math.max(1, win_plot.height - bounds.top - bounds.bottom)
  end

  local focusable = self._win_plot and self._win_plot.focusable
  self._win_plot = object.assign(self._win_plot or {}, win_plot)
  if focusable ~= nil then self._win_plot.focusable = focusable end

  return self
end

function Pane:mount()
  if self._mounted then return self end

  self._buffer = Buffer():create()
  self._buffer:assign_options(self._config.buf_options)

  local win_plot = object.assign({}, self._win_plot or {})
  local window_mode = self._config.window_mode or 'popup'

  if win_plot.width then win_plot.width = LayoutBounds.convert_dimension(win_plot.width) end
  if win_plot.height then win_plot.height = LayoutBounds.convert_dimension(win_plot.height) end

  if window_mode == 'screen' or window_mode == 'split' then
    win_plot = object.extend(win_plot, { win_options = self._config.win_options })
  end

  win_plot.mode = window_mode
  self._surface = self:_resolve_surface()

  if self._surface and self:_is_float() then win_plot.border = surface.window_border(self._surface) end

  self._window = Window:open(self._buffer, win_plot)
  self:_apply_win_options()
  self:_mount_backdrop()
  self._mounted = true

  return self
end

function Pane:forget()
  if not self._mounted then return self end

  self:_destroy_backdrop()
  if self._window and self._window:is_valid() then self._window:close() end
  self._window, self._buffer, self._surface = nil, nil, nil
  self._mounted = false

  return self
end

function Pane:unmount()
  if not self._mounted then return self end

  local buffer = self._buffer

  self:forget()
  if buffer and buffer:is_valid() then buffer:delete({ force = true }) end

  return self
end

function Pane:get_buffer()
  return self._buffer
end

function Pane:get_window()
  return self._window
end

function Pane:get_lines()
  if not self:is_valid() then return {} end

  return self._buffer:get_lines()
end

function Pane:set_lines(lines)
  if not self:is_valid() then return self end

  self._buffer:set_lines(lines)

  return self
end

function Pane:set_text(row, col, text, end_row, end_col)
  if not self:is_valid() then return self end

  self._buffer:set_text(row, col, text, end_row, end_col)

  return self
end

function Pane:get_line_count()
  if not self:is_valid() then return 0 end

  return self._buffer:get_line_count()
end

function Pane:get_cursor()
  if not self:is_valid() then return { 1, 0 } end

  return self._window:get_cursor()
end

function Pane:set_cursor(cursor)
  if not self:is_valid() then return self end

  self._window:set_cursor(cursor)

  return self
end

function Pane:get_lnum()
  if not self:is_valid() then return 1 end

  return self._window:get_lnum()
end

function Pane:set_lnum(lnum)
  if not self:is_valid() then return self end

  self._window:set_lnum(lnum)

  return self
end

function Pane:scroll_to(placement, offset)
  if not self:is_valid() then return self end

  self._window:scroll_to(placement, offset)

  return self
end

function Pane:get_width()
  if not self:is_valid() then return 0 end

  return self._window:get_width()
end

function Pane:set_width(width)
  if not self:is_valid() then return self end

  self._window:set_width(width)
  self:_refresh_backdrop()

  return self
end

function Pane:get_height()
  if not self:is_valid() then return 0 end

  return self._window:get_height()
end

function Pane:set_height(height)
  if not self:is_valid() then return self end

  self._window:set_height(height)
  self:_refresh_backdrop()

  return self
end

function Pane:focus()
  if not self:is_valid() then return self end

  self._window:focus()

  return self
end

function Pane:is_focused()
  if not self:is_valid() then return false end

  return self._window:is_focused()
end

function Pane:start_insert()
  if not self:is_valid() then return self end

  self._window:start_insert()

  return self
end

function Pane:stop_insert()
  if not self:is_valid() then return self end

  Window.stop_insert()

  return self
end

function Pane:set_name(name)
  if not self:is_valid() then return self end

  self._buffer:set_name(name)

  return self
end

function Pane:set_filetype(filetype)
  if not self:is_valid() then return self end

  self._buffer:set_option('filetype', filetype)
  self._buffer:set_option('syntax', filetype)

  return self
end

function Pane:set_footer(footer)
  if not self:is_valid() then return self end

  local config = self._window:get_config()

  if config.relative == '' or not config.border or config.border == 'none' then return self end

  config.footer = type(footer) == 'string' and { { footer, 'UiMuted' } } or footer
  config.footer_pos = 'center'
  self._window:set_config(config)
  self:_refresh_backdrop()

  return self
end

function Pane:set_buf_option(key, value)
  if not self:is_valid() then return self end

  self._buffer:set_option(key, value)

  return self
end

function Pane:set_buf_var(key, value)
  if not self:is_valid() then return self end

  self._buffer:set_var(key, value)

  return self
end

function Pane:set_win_option(key, value)
  if not self:is_valid() then return self end

  self._window:set_option(key, value)

  return self
end

function Pane:set_config(config)
  if not self:is_valid() then return self end

  if self._surface and self:_is_float() then
    config = object.extend(config, { border = surface.window_border(self._surface) })
  end

  self._window:set_config(config)
  self:_refresh_backdrop()

  return self
end

function Pane:place_extmark_text(opts)
  if not self:is_valid() then return nil end

  return self._buffer:place_extmark_text(opts)
end

function Pane:place_extmark_highlight(opts)
  if not self:is_valid() then return nil end

  return self._buffer:place_extmark_highlight(opts)
end

function Pane:place_extmark_virt_lines(opts)
  if not self:is_valid() then return nil end

  return self._buffer:place_extmark_virt_lines(opts)
end

function Pane:clear_extmarks()
  if not self:is_valid() then return self end

  self._buffer:clear_extmarks()

  return self
end

function Pane:clear_extmark_texts()
  if not self:is_valid() then return self end

  self._buffer:clear_extmark_texts()

  return self
end

function Pane:clear_extmark_highlights(from, to)
  if not self:is_valid() then return self end

  self._buffer:clear_extmark_highlights(from, to)

  return self
end

function Pane:set_keymap(opts_or_mode, callback_or_key, handler, desc)
  if not self:is_valid() then return self end

  if type(opts_or_mode) == 'table' then
    self._buffer:set_keymap(opts_or_mode, opts_or_mode.expr and callback_or_key or event.async(callback_or_key))
  else
    self._buffer:set_keymap({
      mode = opts_or_mode,
      key = callback_or_key,
      desc = desc or '',
    }, event.async(handler))
  end

  return self
end

function Pane:on_event(event_name, callback)
  if not self:is_valid() then return self end

  self._buffer:on(event_name, callback)

  return self
end

function Pane:on_click(clicks, opts)
  if not self:is_valid() then
    return function() end
  end

  return mouse.attach(self._buffer, object.extend(opts or {}, { clicks = clicks }))
end

function Pane:attach_to_changes(opts)
  if not self:is_valid() then return self end

  self._buffer:attach_to_changes(opts)

  return self
end

function Pane._mount_node(node, mode, zindex, panes, slotted)
  local spec = node.spec

  if spec.type == LayoutSpec.Type.VIEW then
    local pane = spec.view
    if not pane then return end

    pane:set_window_mode(mode)
    pane:apply_layout(object.extend(
      node.bounds:to_win_plot({
        relative = 'editor',
        zindex = spec.zindex or zindex,
      }),
      { slot = slotted or nil }
    ))
    pane:mount()
    panes[#panes + 1] = pane
    if spec.focus then pane:focus() end

    return
  end

  local flex = spec.type == LayoutSpec.Type.FLEX

  for _, child in ipairs(node.children or {}) do
    Pane._mount_node(child, mode, zindex, panes, flex or slotted)
  end
end

function Pane.open_group(layout_spec, opts)
  opts = opts or {}

  local mode = opts.mode or 'popup'
  local context = LayoutContext({
    zindex = opts.zindex or 2,
    mode = mode,
    width = opts.width or '80vw',
    height = opts.height or '60vh',
  })
  local layout = LayoutCalculator.calculate(layout_spec, context:create_parent_bounds(), context)
  local panes = {}

  Pane._mount_node(layout, mode, opts.zindex or 2, panes, false)

  local destroyed = false
  local cleanup
  local handle = {
    is_destroyed = function()
      return destroyed
    end,
    destroy = function()
      if destroyed then return end
      destroyed = true

      if cleanup then
        cleanup()
        cleanup = nil
      end

      if opts.before_destroy then opts.before_destroy() end

      for _, pane in ipairs(panes) do
        if pane:is_mounted() then pane:unmount() end
      end

      context:restore_window_options()

      if opts.on_destroy then opts.on_destroy() end
    end,
  }

  cleanup = event.disposable_on('WinLeave', function()
    event.defer(function()
      if destroyed then return end

      local current = Window.get_current()

      for _, pane in ipairs(panes) do
        if pane:is_valid() then
          local win = pane:get_window()
          if win and current:is_same(win) then return end
        end
      end

      handle:destroy()
    end, 50)
  end)

  return handle
end

return Pane
