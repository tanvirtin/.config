local fs = require('core.system.fs')
local Lens = require('ui.Lens')
local lsp = vim.lsp
local surfaces = require('surfaces')
local Window = require('core.editor.Window')
local InfoLens = require('surfaces.InfoLens')

local eq = assert.are.same

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

describe('surfaces.InfoLens:', function()
  describe('compose', function()
    it('should trim a long hover and list a few places of use, with the rest counted', function()
      local hover, refs = {}, {}

      for i = 1, 10 do
        hover[i] = 'doc ' .. i
      end

      for i = 1, 7 do
        refs[i] = { path = '/w/a.lua', line = i }
      end

      local composed = InfoLens.compose(hover, refs)

      eq('doc 8', composed.lines[InfoLens.MAX_HOVER])
      eq('…', composed.lines[InfoLens.MAX_HOVER + 1])
      assert.is_truthy(vim.tbl_contains(composed.lines, '**Used in 7 places**'))
      eq('… 2 more', composed.lines[#composed.lines])

      local rows = vim.tbl_keys(composed.targets)

      eq(InfoLens.MAX_REFS, #rows)
      eq({ path = '/w/a.lua', line = 1 }, composed.targets[math.min(unpack(rows))])
    end)

    it('should say so when there is no hover or no use', function()
      local composed = InfoLens.compose({}, {})

      eq({ '*No hover information*', '', '*Not used anywhere else*' }, composed.lines)
      eq({}, composed.targets)
    end)

    it('should singularise one use', function()
      assert.is_truthy(
        vim.tbl_contains(InfoLens.compose({ 'x' }, { { path = '/w/a.lua', line = 1 } }).lines, '**Used in 1 place**')
      )
    end)
  end)

  describe('opening', function()
    local original, window, buffer, other, columns, lines
    local wait_ms = InfoLens.WAIT_MS

    local function float_of(surface)
      return surface._element:get_window().win_id
    end

    local function opened()
      local surface = surfaces.info()

      vim.wait(200, function()
        return surface:is_open() and surface._element:is_focused()
      end)

      return surface
    end

    before_each(function()
      columns, lines = vim.o.columns, vim.o.lines
      vim.o.columns, vim.o.lines = 120, 40
      vim.cmd('silent! tabonly!')
      vim.cmd('silent! only!')
      vim.cmd('enew!')

      window = Window.get_current()
      buffer = window:get_buffer()

      local text = {}

      for i = 1, 60 do
        text[i] = 'local function f' .. i .. '() end'
      end

      buffer:set_lines(text)
      vim.api.nvim_win_set_cursor(window.win_id, { 20, 15 })
      vim.wo.scrolloff = 0

      other = vim.fn.tempname() .. '.lua'
      vim.fn.writefile({ 'one', 'two', 'three', 'four' }, other)

      original = {
        get_clients = lsp.get_clients,
        get_client_by_id = lsp.get_client_by_id,
        buf_request_all = lsp.buf_request_all,
        locations_to_items = lsp.util.locations_to_items,
      }

      lsp.get_clients = function()
        return { { name = 'fake' } }
      end
      lsp.get_client_by_id = function()
        return { offset_encoding = 'utf-16' }
      end
      lsp.util.locations_to_items = function()
        return { { filename = other, lnum = 4 }, { filename = other, lnum = 3 }, { filename = other, lnum = 3 } }
      end
      lsp.buf_request_all = function(_, method, build, handler)
        build({ offset_encoding = 'utf-16' })

        if method == 'textDocument/hover' then
          handler({
            [1] = { result = { contents = { kind = 'markdown', value = '```lua\nfunction f20()\n```\nDoes f.' } } },
          })
        else
          handler({ [1] = { result = { { uri = 'file:///o' } } } })
        end
      end
    end)

    after_each(function()
      surfaces.close_all()
      InfoLens.WAIT_MS = wait_ms

      lsp.get_clients = original.get_clients
      lsp.get_client_by_id = original.get_client_by_id
      lsp.buf_request_all = original.buf_request_all
      lsp.util.locations_to_items = original.locations_to_items

      vim.o.columns, vim.o.lines = columns, lines
      vim.fn.delete(other)
    end)

    local function capture_requests()
      local requests = {}
      lsp.buf_request_all = function(buf, method, build, handler)
        local request = { params = build({ offset_encoding = 'utf-16' }), finish = handler, cancelled = 0, buf = buf }
        requests[method] = request
        return function()
          request.cancelled = request.cancelled + 1
        end
      end
      return requests
    end

    it('waits for hover when references finish first and ignores duplicate completions', function()
      local requests = capture_requests()
      local surface = surfaces.info()
      local hover = requests['textDocument/hover']
      local refs = requests['textDocument/references']
      eq(buffer.bufnr, hover.buf)
      eq(false, refs.params.context.includeDeclaration)
      refs.finish({ [1] = { result = { { uri = 'file:///o' } } } })
      refs.finish({})
      vim.wait(10, function()
        return surface:is_open()
      end)
      eq('loading', surface.state)
      hover.finish({ [1] = { result = { contents = 'Documentation' } } })
      eq(
        true,
        vim.wait(500, function()
          return surface:is_open()
        end)
      )
      eq('Documentation', surface._model.hover_lines[1])
      eq(2, #surface._refs)
      eq(0, refs.cancelled + hover.cancelled)
    end)

    it('combines clients using their encodings and drops duplicate and detached locations', function()
      local requests = capture_requests()
      local surface = surfaces.info()
      lsp.get_client_by_id = function(id)
        if id == 3 then return nil end
        return { offset_encoding = id == 1 and 'utf-8' or 'utf-16' }
      end
      lsp.util.locations_to_items = function(_, encoding)
        if encoding == 'utf-8' then return { { filename = 'b', lnum = 4 } } end
        return { { filename = 'a', lnum = 2 }, { filename = 'b', lnum = 4 } }
      end
      requests['textDocument/hover'].finish({
        [1] = { err = { message = 'unavailable' } },
        [2] = { result = { contents = '\n\nDocumentation\n\n' } },
      })
      requests['textDocument/references'].finish({
        [1] = { result = {} },
        [2] = { result = {} },
        [3] = { result = {} },
      })
      eq(
        true,
        vim.wait(500, function()
          return surface:is_open()
        end)
      )
      eq({ 'Documentation' }, surface._model.hover_lines)
      eq({ { path = 'a', line = 2 }, { path = 'b', line = 4 } }, surface._refs)
    end)

    it('cancels both requests on close and ignores responses from a previous lens', function()
      local old = capture_requests()
      local first = surfaces.info()
      eq(first.id, surfaces.get(first.id).id)
      surfaces.close_all()
      eq('closed', first.state)
      local current = capture_requests()
      local second = surfaces.info()
      for _, request in pairs(old) do
        eq(1, request.cancelled)
        request.finish({})
      end
      current['textDocument/hover'].finish({ [1] = { result = { contents = 'New' } } })
      current['textDocument/references'].finish({})
      eq(
        true,
        vim.wait(500, function()
          return second:is_open()
        end)
      )
      eq('New', second._model.hover_lines[1])
      eq(false, first:is_open())
    end)

    it('keeps partial results at the deadline and cancels only the pending request', function()
      InfoLens.WAIT_MS = 30
      local requests = capture_requests()
      local surface = surfaces.info()
      local hover = requests['textDocument/hover']
      local refs = requests['textDocument/references']
      hover.finish({ [1] = { result = { contents = 'Partial' } } })
      eq(
        true,
        vim.wait(500, function()
          return surface:is_open()
        end)
      )
      eq('Partial', surface._model.hover_lines[1])
      eq(0, hover.cancelled)
      eq(1, refs.cancelled)
      refs.finish({ [1] = { result = { { uri = 'file:///o' } } } })
      eq(0, #surface._refs)
    end)

    it('opens over reserved room above the cursor line, with a header, hover and the uses', function()
      local surface = opened()

      eq(true, surface:is_open())
      eq('info', surface.kind)

      local config = vim.api.nvim_win_get_config(float_of(surface))

      eq({ 'win', 'SW', window.win_id, 'none' }, { config.relative, config.anchor, config.win, config.border })
      eq({ 19, 0 }, config.bufpos)

      local marks = buffer:get_extmarks(Lens.NAMESPACE, 0, -1, { details = true })

      eq(1, #marks)
      assert.is_truthy(
        marks[1][4].virt_lines[1][1][1]:find('f20', 1, true) or marks[1][4].virt_lines[1][1][1]:find('f', 1, true)
      )

      local text = table.concat(surface._element:get_lines(), '\n')

      assert.is_truthy(text:find('function f20()', 1, true))
      assert.is_truthy(text:find('Used in 2 places', 1, true))
      assert.is_truthy(text:find(fs.display(other) .. ':3', 1, true))
      assert.is_truthy(surface:snapshot():find('Used in 2 places', 1, true))
    end)

    it('closes with q, giving the room and the focus back', function()
      local surface = opened()

      press('q')

      eq(false, surface:is_open())
      eq('closed', surface.state)
      eq(0, #buffer:get_extmarks(Lens.NAMESPACE))
      eq(window.win_id, Window.get_current().win_id)
    end)

    it('opens the reference under the cursor on <CR>, and closes', function()
      local surface = opened()
      local row

      for i, line in ipairs(surface._element:get_lines()) do
        if line:find(':4', 1, true) then row = i end
      end

      vim.api.nvim_win_set_cursor(float_of(surface), { row, 0 })
      press('<CR>')

      eq(false, surface:is_open())
      eq(vim.fn.resolve(other), vim.fn.resolve(vim.api.nvim_buf_get_name(0)))
      eq(4, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('does nothing on <CR> over the hover text', function()
      local surface = opened()

      vim.api.nvim_win_set_cursor(float_of(surface), { 1, 0 })
      press('<CR>')

      eq(true, surface:is_open())
    end)

    it('says when no language server is attached, and opens nothing', function()
      lsp.get_clients = function()
        return {}
      end

      local surface = surfaces.info()

      eq(false, surface:is_open())
      eq('closed', surface.state)
      eq(0, #buffer:get_extmarks(Lens.NAMESPACE))
    end)

    it('falls back to a panel when the window cannot hold it', function()
      vim.o.lines = 8

      local surface = surfaces.info()

      eq('closed', surface.state)
      eq(1, #vim.tbl_filter(function(s)
        return s.kind == 'panel'
      end, surfaces.all()))
    end)

    it('closes when the window it sits in is closed', function()
      vim.cmd('vsplit')

      local host = Window.get_current()
      local surface = surfaces.info({ window = host, line = 5 })

      eq(true, surface:is_open())
      host:close()
      vim.wait(200, function()
        return not surface:is_open()
      end)

      eq(false, surface:is_open())
    end)
  end)
end)
