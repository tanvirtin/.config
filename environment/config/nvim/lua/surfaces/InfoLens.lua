local lazy = require('core.lazy')

local fs = require('core.system.fs')
local Lens = require('ui.Lens')
local Timer = require('core.Timer')
local lsp = require('core.editor.lsp')
local Window = require('core.editor.Window')
local console = require('core.console')
local compact = require('compact')
local Surface = require('surfaces.Surface')
local surfaces = lazy('surfaces')
local Renderer = require('ui.markdown.Renderer')
local vex = require('ui.vex')
local object = require('core.utils.object')

local InfoLens = Surface:extend()

InfoLens.MAX_HOVER = 8

InfoLens.MAX_REFS = 5

InfoLens.MAX_ROWS = 15

InfoLens.WAIT_MS = 2000

function InfoLens:constructor(opts)
  local window = opts.window or Window.get_current()
  local instance = Surface.constructor(self, { kind = 'info', title = window:get_word(), owner = opts.owner })

  instance._window = window
  instance._line = opts.line or window:get_cursor()[1]
  instance._composed = nil
  instance._model = nil
  instance._refs = nil
  instance._lens = nil
  instance._element = nil
  instance._contained = nil
  instance._stop_requests = nil

  return instance
end

function InfoLens.build_model(hover, refs)
  local hover_lines = {}
  for index = 1, math.min(#hover, InfoLens.MAX_HOVER) do
    hover_lines[#hover_lines + 1] = tostring(hover[index] or '')
  end

  local ref_rows = {}
  for index = 1, math.min(#refs, InfoLens.MAX_REFS) do
    ref_rows[#ref_rows + 1] = {
      ref_index = index,
      line = string.format('- %s:%d', fs.display(refs[index].path), refs[index].line),
    }
  end

  return {
    has_hover = #hover > 0,
    hover_lines = hover_lines,
    hover_truncated = #hover > InfoLens.MAX_HOVER,
    has_refs = #refs > 0,
    refs_heading = string.format('**Used in %d place%s**', #refs, #refs == 1 and '' or 's'),
    refs = ref_rows,
    more_refs_text = #refs > InfoLens.MAX_REFS and string.format('… %d more', #refs - InfoLens.MAX_REFS) or nil,
  }
end

function InfoLens.compose(hover, refs)
  local model = InfoLens.build_model(hover, refs)
  local mod, err = vex.get_module('surfaces.info_lens')
  if err then error(err) end

  local plan = mod.build_info_lens(model)
  local targets = {}
  for _, hit in ipairs(plan.hits) do
    if hit.index and refs[hit.index] then targets[hit.row + 1] = refs[hit.index] end
  end

  return { lines = plan.lines, targets = targets, model = model, plan = plan }
end

function InfoLens._extract_hover(results)
  for _, response in pairs(results or {}) do
    local result = response.result

    if result and result.contents then return lsp.markdown_lines(result.contents) end
  end

  return {}
end

function InfoLens._collect_references(results)
  local seen, refs = {}, {}

  for client_id, response in pairs(results or {}) do
    local client = lsp.client(client_id)

    if response.result and client then
      for _, entry in ipairs(lsp.locations_to_items(response.result, client.offset_encoding)) do
        local key = entry.filename .. ':' .. entry.lnum

        if not seen[key] then
          seen[key] = true
          refs[#refs + 1] = { path = entry.filename, line = entry.lnum }
        end
      end
    end
  end

  table.sort(refs, function(a, b)
    if a.path ~= b.path then return a.path < b.path end

    return a.line < b.line
  end)

  return refs
end

function InfoLens._request_lsp(win, method, decode, done)
  local window = Window.find(tonumber(win))
  if not window then
    done({})
    return
  end

  local bufnr = window:get_buffer().bufnr
  local cancel
  window:call(function()
    cancel = lsp.request_all(bufnr, method, function(client)
      local params = lsp.position_params(client.offset_encoding)
      if method == 'textDocument/references' then params.context = { includeDeclaration = false } end
      return params
    end, function(results)
      done(decode(results))
    end)
  end)
  return cancel
end

function InfoLens.request_hover(win, done)
  return InfoLens._request_lsp(win, 'textDocument/hover', InfoLens._extract_hover, done)
end

function InfoLens.request_references(win, done)
  return InfoLens._request_lsp(win, 'textDocument/references', InfoLens._collect_references, done)
end

function InfoLens:_stop_loading()
  local stop = self._stop_requests
  self._stop_requests = nil
  if stop then stop() end
end

function InfoLens:is_open()
  return self._element ~= nil and self._element:is_valid()
end

function InfoLens:close()
  if self.state == 'closed' then return self end

  local was_open = self:is_open()
  self:set_state('closed')
  self:_stop_loading()

  if self._contained then self._contained.dispose() end
  if self._element then self._element:unmount() end

  self._contained, self._element, self._lens = nil, nil, nil

  if was_open and self._window:is_valid() then self._window:focus() end

  self:emit('close')

  return self
end

function InfoLens:_open_ref(ref_index)
  local target = self._refs and self._refs[ref_index]

  if not target then return end

  local origin = self._window.win_id

  self:close()
  surfaces.jump(target, 'edit', origin)
end

function InfoLens:open()
  local window = self._window
  local height = math.min(#self._composed.lines, InfoLens.MAX_ROWS)
  local lens = Lens(window, self._line)

  lens:reserve(height)

  local handle, err = vex.mount_plan(self._composed.plan, {
    window = object.extend({
      mode = 'popup',
      wrap = true,
      linebreak = true,
      conceallevel = 2,
      concealcursor = 'nc',
      number = false,
      relativenumber = false,
      signcolumn = 'no',
      cursorline = false,
      winhl = 'Normal:UiComposer,EndOfBuffer:UiComposer',
    }, lens:plot(height)),
    keys = {
      {
        lhs = 'q',
        desc = 'Close',
        fn = function()
          self:close()
        end,
      },
      {
        lhs = '<Esc>',
        desc = 'Close',
        fn = function()
          self:close()
        end,
      },
      { lhs = '<CR>', desc = 'Open the reference under the cursor', event = 'open' },
    },
    on_hit = function(hit)
      if hit.action == 'open_ref' then self:_open_ref(hit.index) end
    end,
    on_close = function()
      self:close()
    end,
  })
  if err then error(err) end

  self._lens, self._element = lens, handle
  Renderer(handle:get_bufnr()):render(0)

  lens:header(Lens.band({
    { ' ' .. self.title .. ' ', 'UiTitle' },
    { ' ', nil },
    { '<CR>', 'UiAccent' },
    { ' open  ', 'UiMuted' },
    { 'q', 'UiAccent' },
    { ' close ', 'UiMuted' },
  }))

  self._contained = lens:follow(self.id, handle, function()
    Timer.schedule(function()
      if self:is_open() then self:close() end
    end)
  end)

  handle:focus()
  Timer.schedule(function()
    if self:is_open() and not handle:is_focused() then handle:focus() end
  end)
  self:set_state('ready')

  return self
end

function InfoLens:_ready(hover, refs)
  if self.state ~= 'loading' then return end

  self:_stop_loading()

  if not self._window:is_valid() then return self:close() end

  self._refs = refs
  self._composed = InfoLens.compose(hover, refs)
  self._model = self._composed.model

  local height = math.min(#self._composed.lines, InfoLens.MAX_ROWS)

  if not Lens.fits(self._window, height + Lens.CHROME_ROWS) then
    surfaces.panel({ title = self.title, lines = self._composed.lines })

    return self:close()
  end

  return self:open()
end

function InfoLens:begin()
  local window = self._window

  if #lsp.clients({ bufnr = window:get_buffer().bufnr }) == 0 then
    console.notify_now('Info lens: no language server is attached to this buffer', 'info')

    return self:close()
  end

  local mod, err = vex.get_module('hosts.nvim.info_lens')
  if err then error(err) end
  local requests = mod.LensRequests(self.id)
  self:set_state('loading')
  self._stop_requests = requests.subscribe(function()
    if requests.ready then self:_ready(requests.hover or {}, requests.refs or {}) end
  end)
  requests.load(tostring(window.win_id), InfoLens.WAIT_MS)
  return self
end

function InfoLens:snapshot(budget)
  local lines = self._composed and self._composed.lines or {}

  return string.format('%s: info lens "%s" [%s]\n', self.id, self.title, self.state)
    .. compact.text(table.concat(lines, '\n'), budget or compact.BUDGET)
end

return InfoLens
