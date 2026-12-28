local list = require('core.utils.list')
local str = require('core.utils.str')
local Window = require('core.editor.Window')
local Surface = require('surfaces.Surface')
local Renderer = require('ui.markdown.Renderer')
local pact = require('ui.pact')
local compact = require('compact')
local schema = require('core.schema')

local Panel = Surface:extend()

Panel.MARKDOWN = 'markdown_surface'
Panel.HEADER_LINES = 2

function Panel:constructor(opts)
  local instance = Surface.constructor(self, { kind = 'panel', title = opts.title or 'Panel', owner = opts.owner })

  instance._lines = opts.lines or str.split(opts.markdown or '', '\n', { plain = true })
  instance._filetype = opts.filetype or Panel.MARKDOWN
  instance._width = opts.width or '70vw'
  instance._height = opts.height
  instance._handle = nil

  return instance
end

function Panel:_build_model()
  local rows = {}

  for _, raw in ipairs(self._lines) do
    for _, piece in ipairs(str.split(tostring(raw or ''), '\n', { plain = true })) do
      rows[#rows + 1] = { id = tostring(#rows + 1), line = piece }
    end
  end

  return {
    id = tostring(self.id or 'panel'),
    title = self.title,
    lines = rows,
  }
end

function Panel:_render()
  if self._filetype ~= Panel.MARKDOWN or not (self._body and self._body:is_valid()) then return end

  Renderer(self._body:get_bufnr()):render(0)
end

function Panel:open()
  local model = self:_build_model()
  local total = #model.lines + 2
  local handle, err = pact.mount('surface_panel', 'PanelView', {
    filetype = self._filetype,
    initial_ports = { panel = { model = model } },
    window = {
      mode = 'popup',
      border = 'rounded',
      width = self._width,
      height = self._height or math.min(total + 2, math.floor(Window.screen_height() * 0.7)),
      win_options = {
        wrap = true,
        cursorline = false,
        conceallevel = 2,
        concealcursor = 'nc',
        linebreak = true,
      },
    },
    keys = {
      q = {
        function()
          self:close()
        end,
        desc = 'Close',
      },
      ['<Esc>'] = {
        function()
          self:close()
        end,
        desc = 'Close',
      },
    },
    on_close = function()
      self:close()
    end,
  })
  if err then error(err) end

  self._handle = handle
  self._view = handle
  self._body = handle

  self:_render()
  self:set_state('ready')

  return self
end

function Panel:set_markdown(lines)
  self._lines = lines

  if not (self._handle and self._handle:is_valid()) then return self end

  self._handle.ports.panel:push('model', self:_build_model())
  self:_render()

  return self
end

Panel.COMMANDS = {
  write = {
    summary = 'Replace the text with markdown, or add it at the end with append.',
    params = {
      { name = 'markdown', type = schema.str() },
      { name = 'append', type = schema.bool(), optional = true },
    },
    run = function(self, args)
      local lines = str.split(args.markdown, '\n', { plain = true })

      self:set_markdown(args.append and list.extend(self._lines, lines) or lines)
    end,
  },
}

function Panel:snapshot(budget)
  return string.format('%s: panel "%s" [%s]\n', self.id, self.title, self.state)
    .. compact.text(table.concat(self._lines, '\n'), budget or compact.BUDGET)
end

return Panel
