local eq = assert.are.same

local Buffer = require('core.editor.Buffer')
local fs = require('core.system.fs')
local pact = require('ui.pact')
local loader = require('ui.pact.loader')
local preview = require('ui.pact.preview')

local function fixture_path(name)
  return vim.fn.getcwd() .. '/lua/ui/pact/fixtures/' .. name
end

local function production_path(name)
  return vim.fn.getcwd() .. '/pact/' .. name
end

local function compile_pact_file(pact_path)
  local mod, err = loader.compile_file(pact_path, { target = 'nvim' })
  assert.is_nil(err)
  return mod
end

describe('ui.pact:', function()
  describe('direct Zig compiler to Neovim vim.api runtime:', function()
    it('compiles svg_panel.pact, renders text fallback and SVG RGBA pixels, and toggles reactive state', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local thread = {
        id = 'sess-1',
        tools = {
          { id = 't1', title = 'Edit a.lua', status = 'completed', diffs = { { path = '/a.lua' } } },
          { id = 't2', title = 'Bash', status = 'failed', diffs = { { path = '/b.lua' } } },
        },
      }

      local handle = mod.ToolPanel.mount({
        props = { thread = thread },
        pixels = false,
      })

      local text = table.concat(handle:get_lines(), '\n')
      assert.is_truthy(text:find('* completed Edit a.lua', 1, true))
      assert.is_truthy(text:find('x failed Bash', 1, true))
      assert.is_nil(text:find('/a.lua', 1, true))
      assert.is_true(#vim.api.nvim_buf_get_extmarks(handle.bufnr, handle.namespace, 0, -1, {}) > 0)

      assert.is_true(handle:dispatch('activate', 1))
      assert.is_truthy(table.concat(handle:get_lines(), '\n'):find('/a.lua', 1, true))

      assert.is_true(handle:dispatch('activate', 1))
      assert.is_nil(table.concat(handle:get_lines(), '\n'):find('/a.lua', 1, true))

      handle:unmount()
      eq({}, vim.api.nvim_buf_get_extmarks(handle.bufnr, handle.namespace, 0, -1, {}))

      local px_handle = mod.ToolPanel.mount({
        props = { thread = thread },
        pixels = true,
      })
      eq(2, #px_handle.bitmaps)
      assert.is_true(px_handle.bitmaps[1].bitmap:dirty())
      assert.is_true(px_handle.bitmaps[1].bitmap:pixel(16, 16).alpha > 0)
      px_handle:unmount()
    end)

    it('isolates extmarks between two mounts sharing one attached buffer', function()
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        'export view Overlay(color: Text) {',
        '  <buffer mode="attached">',
        '    <text fill={color}>local</text>',
        '  </buffer>',
        '}',
      })

      local mod = compile_pact_file(tmp)
      local buf = Buffer():create(false, true)
      buf:set_lines({ 'local x = 1', 'local y = 2' }, 0, -1)

      local first = mod.Overlay.mount({ bufnr = buf.bufnr, props = { color = '#7aa2f7' } })
      local second = mod.Overlay.mount({ bufnr = buf.bufnr, props = { color = '#9ece6a' } })

      eq({ 'local x = 1', 'local y = 2' }, buf:get_lines(0, -1))
      eq(2, #buf:get_extmarks(first.namespace, 0, -1, {}))

      first:unmount()
      eq(1, #buf:get_extmarks(second.namespace, 0, -1, {}))
      eq({ 'local x = 1', 'local y = 2' }, buf:get_lines(0, -1))

      second:unmount()
      eq(0, #buf:get_extmarks(second.namespace, 0, -1, {}))
      fs.remove_file(tmp)
    end)

    it('projects pixel placeholders when pixels capability is enabled', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local plan = mod.StatusBadge.project({ status = 'failed' }, { pixels = true })
      eq(1, #plan.surfaces)
      eq(1, #plan.surfaces[1].commands)
      eq('circle', plan.surfaces[1].commands[1].shape)
      assert.is_nil(plan.lines[1]:find('x', 1, true))
      assert.is_truthy(plan.lines[1]:find('failed', 1, true))
    end)

    it('auto-creates a validated streaming port, preserves local state across pushes, and emits intents', function()
      local mod = compile_pact_file(production_path('agent_feed.pact'))
      local received_intents = {}

      local initial_thread = {
        id = 'sess-live',
        tools = {
          { id = 't1', title = 'Edit a.lua', status = 'running', diffs = { { path = '/a.lua' } } },
        },
      }

      local handle = mod.LiveTranscript.mount({
        initial_ports = { session = { thread = initial_thread } },
        on_intent = function(envelope)
          received_intents[#received_intents + 1] = envelope
        end,
      })

      assert.is_truthy(table.concat(handle:get_lines(), '\n'):find('* running Edit a.lua', 1, true))

      assert.is_true(handle:dispatch('activate', 1))
      assert.is_truthy(table.concat(handle:get_lines(), '\n'):find('/a.lua', 1, true))

      local session_port = handle.ports.session
      local pushed, push_err = session_port:push('thread', {
        id = 'sess-live',
        tools = {
          { id = 't1', title = 'Edit a.lua', status = 'completed', diffs = { { path = '/a.lua' } } },
          { id = 't2', title = 'Run tests', status = 'failed', diffs = {} },
        },
      }, 2)
      assert.is_true(pushed, push_err)

      local streamed_text = table.concat(handle:get_lines(), '\n')
      assert.is_truthy(streamed_text:find('* completed Edit a.lua', 1, true))
      assert.is_truthy(streamed_text:find('/a.lua', 1, true))
      assert.is_truthy(streamed_text:find('x failed Run tests', 1, true))

      local stale_ok, stale_err = session_port:push('thread', initial_thread, 1)
      assert.is_false(stale_ok)
      assert.is_truthy(stale_err:find('stale revision', 1, true))

      local bad_ok, bad_err = session_port:push('thread', {
        id = 'sess-live',
        tools = { { id = 't1', title = 'Bad', status = 'bogus', diffs = {} } },
      }, 3)
      assert.is_false(bad_ok)
      assert.is_truthy(bad_err:find('expected one of', 1, true))

      local diff_row = nil
      for idx, line in ipairs(handle:get_lines()) do
        if line:find('/a.lua', 1, true) then diff_row = idx - 1 end
      end
      assert.is_not_nil(diff_row)
      assert.is_true(handle:dispatch('inspect', diff_row))

      eq(1, #received_intents)
      eq('AgentSession', received_intents[1].port)
      eq('inspect_diff', received_intents[1].intent)
      eq({ 't1', '/a.lua' }, received_intents[1].args)
      eq('user', received_intents[1].origin)

      local lines_before_unmount = handle:get_lines()
      handle:unmount()
      assert.is_true(session_port:push('thread', initial_thread, 4))
      eq(lines_before_unmount, handle:get_lines())
    end)

    it('resolves host-registered service ports and rejects missing ports in strict mode', function()
      local mod = compile_pact_file(production_path('agent_feed.pact'))

      assert.has_error(function()
        mod.LiveTranscript.mount({ strict_ports = true })
      end, 'unregistered port AgentSession')

      local port = assert(pact.get_port())
      local shared_channel = nil
      port.register_service('AgentSession', function(contract, models)
        shared_channel = port.create('AgentSession', contract, {
          models = models,
          initial = {
            thread = {
              id = 'svc-1',
              tools = { { id = 't9', title = 'Hosted Tool', status = 'completed', diffs = {} } },
            },
          },
        })
        return shared_channel
      end)

      local ok, err = pcall(function()
        local handle = mod.LiveTranscript.mount({ strict_ports = true })
        eq(shared_channel, handle.ports.session)
        assert.is_truthy(table.concat(handle:get_lines(), '\n'):find('Hosted Tool', 1, true))
        handle:unmount()
      end)
      port.unregister_service('AgentSession')
      assert.is_true(ok, err)
    end)

    it(
      'compiles all production pact views into one single-file bundle and rasterizes SVG path with clipPath',
      function()
        pact.clear_cache()
        local bundle, bundle_err = pact.load_bundle()
        assert.is_nil(bundle_err)
        assert.is_true(bundle.__bundle)

        local files = fs.glob(vim.fn.getcwd() .. '/pact/*.pact')
        assert.is_true(#files >= 19)
        for _, file in ipairs(files) do
          local name = loader.normalize_name(fs.basename(file))
          assert.is_table(bundle.modules[name], 'missing bundled module ' .. name)
          assert.is_table(bundle.modules[name].__manifest)
        end

        local paint_mod = compile_pact_file(fixture_path('paint.pact'))
        local handle = paint_mod.ActivityStrip.mount({
          props = {
            frame = {
              label = 'ok',
              path = 'M 0 8 L 32 8 Q 16 14 4 4',
              points = { { id = 'p1', x = 16, y = 8, radius = 2 } },
            },
          },
          pixels = true,
        })

        eq(1, #handle.bitmaps)
        local bmp = handle.bitmaps[1].bitmap
        assert.is_true(bmp:dirty())
        assert.is_true(bmp:pixel(32, 16).alpha > 0)
        handle:unmount()
      end
    )

    it('binds buffer keymaps safely and unbinds them on unmount', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local handle = mod.ToolPanel.mount({
        props = {
          thread = {
            id = 'keys-1',
            tools = {
              { id = 't1', title = 'Keymap Tool', status = 'completed', diffs = { { path = '/k.lua' } } },
            },
          },
        },
        keys = { ['<CR>'] = 'activate' },
      })

      local maps_before = vim.api.nvim_buf_get_keymap(handle.bufnr, 'n')
      assert.are.same(1, #maps_before)

      handle:unmount()
      local maps_after = vim.api.nvim_buf_get_keymap(handle.bufnr, 'n')
      assert.are.same(0, #maps_after)
    end)

    it('opens a live preview, preserves the previous view on invalid reload, and cleans up on close', function()
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        'export view Hello() {',
        '  <buffer mode="generated" key="hello">',
        '    <text fill="#9ece6a">Hello Pact</text>',
        '  </buffer>',
        '}',
      })

      local handle, err = preview.open(tmp, { pixels = false })
      assert.is_nil(err)
      eq({ 'Hello Pact' }, handle.buffer:get_lines(0, -1))

      fs.write_file(tmp, {
        'export view Hello() {',
        '  <bogus />',
        '}',
      })
      local bad_ok, bad_err = preview.reload(handle)
      assert.is_false(bad_ok)
      assert.is_truthy(bad_err:find('unknown SVG or Pact element', 1, true))
      eq({ 'Hello Pact' }, handle.buffer:get_lines(0, -1))

      fs.write_file(tmp, {
        'export view Hello() {',
        '  <buffer mode="generated" key="hello">',
        '    <text fill="#7aa2f7">Updated Pact</text>',
        '  </buffer>',
        '}',
      })
      local good_ok, good_err = preview.reload(handle)
      assert.is_true(good_ok, good_err)
      eq({ 'Updated Pact' }, handle.buffer:get_lines(0, -1))

      preview.close(handle)
      assert.is_true(handle.mount.unmounted)
      fs.remove_file(tmp)
    end)

    it('sanitizes embedded newlines and keeps rounded borders unbroken across inner gaps', function()
      local mod = compile_pact_file(fixture_path('surfaces.pact'))
      local handle = mod.TestRun.mount({
        initial_ports = {
          feed = {
            run = {
              id = 'r1',
              label = 'Line1\nLine2',
              summary = '1 / 2',
              completed = 1,
              total = 2,
              finished = false,
              failures = {},
            },
          },
        },
      })

      local lines = handle:get_lines()
      assert.is_true(#lines >= 5)
      assert.is_true(vim.startswith(lines[1], '╭─') and vim.endswith(lines[1], '─╮'))
      assert.is_truthy(lines[2]:find('Line1 Line2', 1, true))
      for i = 2, #lines - 1 do
        assert.is_true(vim.startswith(lines[i], '│') and vim.endswith(lines[i], '│'))
      end
      assert.is_true(vim.startswith(lines[#lines], '╰─') and vim.endswith(lines[#lines], '─╯'))
      handle:unmount()
    end)

    it('projects zero-gap rows into virt_line chunks and dispatches AskCard intents', function()
      local received = {}
      local handle, err = pact.mount('ask_card', 'AskCard', {
        initial_ports = {
          ask = {
            card = {
              id = 'ask-1',
              kind = 'permission',
              icon = '? ',
              icon_hl = 'UiWarn',
              prompt_text = 'Bash ls',
              more_text = '  (+1 more)',
              decline_key = '0',
              interrupt_key = '<C-c>',
              choices = {
                {
                  id = '1:1',
                  key_label = '1',
                  label_text = ' Allow once',
                },
              },
            },
          },
        },
        on_intent = function(envelope)
          received[#received + 1] = envelope
        end,
      })
      assert.is_nil(err)

      local chunks = pact.build_chunks(handle.plan)
      eq({
        { '? ', 'UiWarn' },
        { 'Allow ', 'UiWarn' },
        { 'Bash ls', 'UiPromptBar' },
        { '?', 'UiWarn' },
        { '  (+1 more)', 'UiMuted' },
      }, chunks[1])
      eq({ { '   ' }, { '1', 'UiAccent' }, { ' Allow once' } }, chunks[2])
      eq({ { '   ' }, { '<C-c>', 'UiAccent' }, { ' interrupt', 'UiMuted' } }, chunks[3])

      assert.is_true(handle:dispatch('activate', 1))
      eq(1, #received)
      eq('choose', received[1].intent)
      eq({ '1' }, received[1].args)
      handle:unmount()
    end)

    it('highlights every production .pact file cleanly with Tree-sitter', function()
      local parser_path = (vim.env.HOME or '') .. '/.local/share/nvim/site/parser/pact.so'
      assert.is_true(vim.treesitter.language.add('pact', { path = parser_path }))
      local hl = assert(vim.treesitter.query.get('pact', 'highlights'))
      local ind = assert(vim.treesitter.query.get('pact', 'indents'))
      local files = fs.glob(vim.fn.getcwd() .. '/pact/*.pact')
      assert.is_true(#files >= 19)

      for _, file in ipairs(files) do
        local src = table.concat(vim.fn.readfile(file), '\n')
        local root = vim.treesitter.get_string_parser(src, 'pact'):parse()[1]:root()
        assert.is_false(root:has_error(), 'tree-sitter parse error in ' .. file)
        local captures = 0
        for _ in hl:iter_captures(root, src) do
          captures = captures + 1
        end
        assert.is_true(captures > 0, 'expected highlight captures in ' .. file)
        for _ in ind:iter_captures(root, src) do
        end
      end
    end)

    it('loads cached single-file bundle seamlessly without gen/ files', function()
      pact.clear_cache()
      local first, err1 = pact.load('ask_card')
      assert.is_nil(err1)
      assert.is_table(first.AskCard)

      pact.clear_cache()
      local second, err2 = pact.load('ask_card')
      assert.is_nil(err2)
      assert.is_table(second.AskCard)
    end)

    it('compiles directly to pure vim.api Lua via --emit nvim and mounts a live floating window', function()
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        '<defs>',
        '  <rect id="box" stroke="#7aa2f7" rx={4} padding={1} />',
        '</defs>',
        'model TaskItem {',
        '  id: Id',
        '  title: Text',
        '}',
        'port TaskPort {',
        '  in items: List<TaskItem>',
        '  out pick(id: Id)',
        '}',
        'export view DirectTasks(feed: TaskPort) {',
        '  state picked: Id? = none',
        '  <window mode="popup" border="rounded" title="Direct Pact" width={40}>',
        '    <buffer mode="generated" key="direct-tasks">',
        '      <rect style="#box">',
        '        for item in feed.items key item.id {',
        '          <text fill={picked == item.id ? "#9ece6a" : "UiTitle"} on:activate={picked = item.id}>{item.title}</text>',
        '        }',
        '      </rect>',
        '    </buffer>',
        '  </window>',
        '}',
      })

      local mod, err = loader.compile_file(tmp, { target = 'nvim' })
      assert.is_nil(err)
      assert.is_true(mod.__direct)

      local handle = mod.DirectTasks.mount({
        initial_ports = {
          feed = {
            items = {
              { id = 'a', title = 'Compile IR' },
              { id = 'b', title = 'Emit pure vim.api' },
            },
          },
        },
        keys = { ['<CR>'] = 'activate' },
      })

      assert.is_true(vim.api.nvim_buf_is_valid(handle.bufnr))
      assert.is_true(vim.api.nvim_win_is_valid(handle.win))
      local text = table.concat(vim.api.nvim_buf_get_lines(handle.bufnr, 0, -1, false), '\n')
      assert.is_truthy(text:find('Compile IR', 1, true))
      assert.is_truthy(text:find('Emit pure vim.api', 1, true))
      assert.is_true(#vim.api.nvim_buf_get_extmarks(handle.bufnr, handle.namespace, 0, -1, {}) > 0)

      assert.is_true(handle.ports.feed:push('items', {
        { id = 'a', title = 'Compile IR' },
        { id = 'b', title = 'Emit pure vim.api' },
        { id = 'c', title = 'Zero scene tree' },
      }, 2))
      local updated = table.concat(vim.api.nvim_buf_get_lines(handle.bufnr, 0, -1, false), '\n')
      assert.is_truthy(updated:find('Zero scene tree', 1, true))

      assert.is_true(handle:dispatch('activate', 1))
      handle:unmount()
      assert.is_false(vim.api.nvim_win_is_valid(handle.win))
      fs.remove_file(tmp)
    end)

    it('exercises bundle.render with an actual bound port and rejects missing bindings in strict mode', function()
      local bundle, bundle_err = pact.load_bundle()
      assert.is_nil(bundle_err)

      local missing_res, missing_err = bundle.render('agent_feed', 'LiveTranscript', {
        strict_ports = true,
      })
      assert.is_nil(missing_res)
      assert.is_truthy(missing_err and missing_err:find('unregistered port AgentSession', 1, true))

      local manifest = bundle.modules.agent_feed.__manifest
      local channel = bundle.port.create('AgentSession', manifest.ports.AgentSession, {
        models = manifest.models,
        initial = {
          thread = {
            id = 'bound-1',
            tools = {
              { id = 't1', title = 'Bound Port Tool', status = 'completed', diffs = {} },
            },
          },
        },
      })

      local rendered, render_err = bundle.render('agent_feed', 'LiveTranscript', {
        ports = { session = channel },
        strict_ports = true,
      })
      assert.is_nil(render_err)
      eq(channel, rendered.ports.session)
      assert.is_truthy(table.concat(rendered.plan.lines, '\n'):find('Bound Port Tool', 1, true))
    end)

    it('preserves row spacing and activation in a keyed row after hiding a conditional icon', function()
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        'model Entry {',
        '  id: Id',
        '  label: Text',
        '  show_icon: Bool',
        '}',
        'port EntryFeed {',
        '  in entries: List<Entry>',
        '}',
        'export view ConditionalIconList(feed: EntryFeed) {',
        '  state picked: Id? = none',
        '  <buffer mode="generated" key="cond-icon-list">',
        '    for entry in feed.entries key entry.id {',
        '      <g direction="row" gap={1} on:activate={picked = entry.id}>',
        '        when entry.show_icon {',
        '          <svg width={2} height={1} viewBox="0 0 16 16" fallback="*">',
        '            <circle cx={8} cy={8} r={5} fill="#9ece6a" />',
        '          </svg>',
        '        }',
        '        <text fill={picked == entry.id ? "#9ece6a" : "#c0caf5"}>{entry.label}</text>',
        '        when picked == entry.id {',
        '          <text fill="#9ece6a">[active]</text>',
        '        }',
        '      </g>',
        '    }',
        '  </buffer>',
        '}',
      })

      local mod, err = loader.compile_file(tmp, { target = 'nvim' })
      assert.is_nil(err)

      local handle = mod.ConditionalIconList.mount({
        initial_ports = {
          feed = {
            entries = {
              { id = 'a', label = 'Alpha', show_icon = true },
              { id = 'b', label = 'Beta', show_icon = false },
            },
          },
        },
        pixels = false,
      })

      eq({ '* Alpha', 'Beta' }, handle:get_lines())
      assert.is_true(handle:dispatch('activate', 0))
      eq({ '* Alpha [active]', 'Beta' }, handle:get_lines())

      assert.is_true(handle.ports.feed:push('entries', {
        { id = 'a', label = 'Alpha', show_icon = false },
        { id = 'b', label = 'Beta', show_icon = false },
      }, 2))

      eq({ 'Alpha [active]', 'Beta' }, handle:get_lines())
      assert.is_true(handle:dispatch('activate', 1))
      eq({ 'Alpha', 'Beta [active]' }, handle:get_lines())
      assert.is_true(handle:dispatch('activate', 0))
      eq({ 'Alpha [active]', 'Beta' }, handle:get_lines())

      handle:unmount()
      fs.remove_file(tmp)
    end)

    it('runs Benchmark 1 statusline plugin with zero handwritten Lua, live updates, and reload safety', function()
      local prev_stl = vim.o.statusline
      local plugin, err = pact.load_plugin(production_path('statusline_plugin.pact'))
      assert.is_nil(err)
      assert.is_table(plugin.Statusline)

      local ok, test_err = pcall(function()
        local first_buf = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_name(first_buf, '/tmp/pact_stl_alpha.lua')
        vim.api.nvim_buf_set_lines(first_buf, 0, -1, false, { 'local a = 1', 'local b = 2', 'local c = 3' })
        vim.bo[first_buf].modified = false
        vim.api.nvim_set_current_buf(first_buf)
        vim.api.nvim_win_set_cursor(0, { 2, 4 })

        local clean_out = plugin.Statusline.render_statusline()
        assert.is_truthy(clean_out:find('pact_stl_alpha.lua', 1, true))
        assert.is_nil(clean_out:find('[+]', 1, true))
        assert.is_truthy(clean_out:find('2:5', 1, true))

        vim.bo[first_buf].modified = true
        vim.api.nvim_win_set_cursor(0, { 3, 6 })
        local dirty_out = plugin.Statusline.render_statusline()
        assert.is_truthy(dirty_out:find('[+]', 1, true))
        assert.is_truthy(dirty_out:find('3:7', 1, true))

        local second_buf = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_name(second_buf, '/tmp/pact_stl_beta.zig')
        vim.api.nvim_buf_set_lines(second_buf, 0, -1, false, { 'pub fn main() void {}' })
        vim.bo[second_buf].modified = false
        vim.api.nvim_set_current_buf(second_buf)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        local switched_out = plugin.Statusline.render_statusline()
        assert.is_truthy(switched_out:find('pact_stl_beta.zig', 1, true))
        assert.is_nil(switched_out:find('[+]', 1, true))
        assert.is_truthy(switched_out:find('1:1', 1, true))

        local initial_autocmds = #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' })
        assert.is_true(initial_autocmds > 0)

        local win_a = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win_a, first_buf)
        vim.api.nvim_win_set_cursor(win_a, { 1, 0 })
        vim.cmd('vsplit')
        local win_b = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win_b, first_buf)
        vim.api.nvim_win_set_cursor(win_b, { 3, 6 })

        local stl_a = vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win_a }).str
        local stl_b = vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win_b }).str
        assert.is_truthy(stl_a:find('1:1', 1, true))
        assert.is_truthy(stl_b:find('3:7', 1, true))
        vim.api.nvim_win_close(win_b, true)

        local reloaded1, err1 = pact.load_plugin(production_path('statusline_plugin.pact'))
        assert.is_nil(err1)
        local reloaded2, err2 = pact.load_plugin(production_path('statusline_plugin.pact'))
        assert.is_nil(err2)
        eq(initial_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))

        plugin.deactivate()
        reloaded1.deactivate()
        eq(initial_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))
        assert.is_truthy(vim.o.statusline:find('__PACT_STATUSLINES', 1, true))
        assert.is_truthy(reloaded2.Statusline.render_statusline():find('pact_stl_alpha.lua', 1, true))

        reloaded2.deactivate()
        vim.api.nvim_buf_delete(first_buf, { force = true })
        vim.api.nvim_buf_delete(second_buf, { force = true })
      end)

      plugin.deactivate()
      eq(prev_stl, vim.o.statusline)
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))
      assert.is_true(ok, test_err)
    end)

    it(
      'runs Benchmark 2 diagnostics popup plugin with zero handwritten Lua, live refresh, and jump-to-location',
      function()
        local plugin, err = pact.load_plugin(production_path('diagnostics_popup.pact'))
        assert.is_nil(err)
        assert.is_table(plugin.DiagnosticsPopup)

        local ns = vim.api.nvim_create_namespace('pact_bench2_test')
        local src_buf = vim.api.nvim_create_buf(true, false)
        local src_win = vim.api.nvim_get_current_win()

        local ok, test_err = pcall(function()
          vim.api.nvim_buf_set_lines(src_buf, 0, -1, false, {
            'local one = 1',
            'local two = 2',
            'local three = 3',
            'local four = 4',
          })
          vim.api.nvim_win_set_buf(src_win, src_buf)
          vim.api.nvim_win_set_cursor(src_win, { 1, 0 })

          vim.diagnostic.set(ns, src_buf, {
            { lnum = 1, col = 6, severity = vim.diagnostic.severity.WARN, message = 'unused variable two' },
            { lnum = 3, col = 6, severity = vim.diagnostic.severity.ERROR, message = 'undefined symbol four' },
          })

          assert.is_not_nil(vim.api.nvim_get_commands({})['PactDiagnostics'])

          local handle = plugin.DiagnosticsPopup.open()
          assert.is_true(vim.api.nvim_win_is_valid(handle.win))
          eq({
            '2:7 warn unused variable two',
            '4:7 error undefined symbol four',
          }, handle:get_lines())

          vim.diagnostic.set(ns, src_buf, {
            { lnum = 2, col = 6, severity = vim.diagnostic.severity.ERROR, message = 'updated diagnostic' },
          })
          vim.api.nvim_exec_autocmds('DiagnosticChanged', { buffer = src_buf })
          eq({ '3:7 error updated diagnostic' }, handle:get_lines())

          local other_buf = vim.api.nvim_create_buf(true, false)
          vim.api.nvim_buf_set_lines(other_buf, 0, -1, false, { 'unrelated buffer' })
          vim.cmd('vsplit')
          local other_win = vim.api.nvim_get_current_win()
          vim.api.nvim_win_set_buf(other_win, other_buf)

          assert.is_true(handle:dispatch('activate', 0))
          assert.is_false(vim.api.nvim_win_is_valid(handle.win))
          eq(src_win, vim.api.nvim_get_current_win())
          eq(src_buf, vim.api.nvim_get_current_buf())
          eq({ 3, 6 }, vim.api.nvim_win_get_cursor(src_win))

          vim.api.nvim_win_close(other_win, true)
          vim.api.nvim_buf_delete(other_buf, { force = true })

          local reloaded1, reload_err1 = pact.load_plugin(production_path('diagnostics_popup.pact'))
          assert.is_nil(reload_err1)
          local reloaded2, reload_err2 = pact.load_plugin(production_path('diagnostics_popup.pact'))
          assert.is_nil(reload_err2)
          plugin.deactivate()
          reloaded1.deactivate()
          assert.is_not_nil(vim.api.nvim_get_commands({})['PactDiagnostics'])
          reloaded2.deactivate()
        end)

        plugin.deactivate()
        vim.diagnostic.reset(ns, src_buf)
        if vim.api.nvim_buf_is_valid(src_buf) then vim.api.nvim_buf_delete(src_buf, { force = true }) end
        assert.is_nil(vim.api.nvim_get_commands({})['PactDiagnostics'])
        eq(0, #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' }))
        assert.is_true(ok, test_err)
      end
    )

    it(
      'keeps box borders, highlight byte offsets, and activation aligned across wide graphemes and ZWJ emoji',
      function()
        local sample = 'A界e\204\129\240\159\145\169\226\128\141\240\159\146\187'
        local tmp = fs.tmpname() .. '.pact'
        fs.write_file(tmp, {
          '<defs>',
          '  <rect id="box" stroke="#3b4261" rx={4} padding={1} />',
          '</defs>',
          'export view GraphemeView(prefix: Text) {',
          '  state activated: Bool = false',
          '  <buffer mode="generated" key="grapheme">',
          '    <rect style="#box">',
          '      <g direction="row" gap={1} on:activate={activated = true}>',
          '        <text fill="UiNormal">{prefix}</text>',
          '        <text fill="UiAccent">{activated ? "done" : "open"}</text>',
          '      </g>',
          '    </rect>',
          '  </buffer>',
          '}',
        })

        local mod, err = loader.compile_file(tmp, { target = 'nvim' })
        assert.is_nil(err)

        local handle = mod.GraphemeView.mount({ props = { prefix = sample } })
        local lines = handle:get_lines()
        eq(3, #lines)

        local top_width = vim.fn.strdisplaywidth(lines[1])
        eq(top_width, vim.fn.strdisplaywidth(lines[2]))
        eq(top_width, vim.fn.strdisplaywidth(lines[3]))

        local expected_byte_col = lines[2]:find('open', 1, true) - 1
        local found_action_hl = false
        for _, h in ipairs(handle.plan.highlights) do
          if h.row == 1 and h.fill == 'UiAccent' then
            eq(expected_byte_col, h.col_start)
            eq(expected_byte_col + #'open', h.col_end)
            found_action_hl = true
          end
        end
        assert.is_true(found_action_hl)

        assert.is_true(handle:dispatch('activate', 1))
        assert.is_truthy(handle:get_lines()[2]:find('done', 1, true))

        handle:unmount()
        fs.remove_file(tmp)
      end
    )

    it('narrows optional values with when let, entering on empty strings and skipping only nil', function()
      local tmp = fs.tmpname() .. '.pact'
      fs.write_file(tmp, {
        'model Card {',
        '  error: Text?',
        '}',
        'export view OptionalNotice(card: Card) {',
        '  <svg>',
        '    when let msg = card.error {',
        '      <text fill="UiError">present:[{msg}]</text>',
        '    } else {',
        '      <text fill="UiMuted">absent</text>',
        '    }',
        '  </svg>',
        '}',
      })

      local mod, err = loader.compile_file(tmp, { target = 'nvim' })
      assert.is_nil(err)

      local absent_plan = mod.OptionalNotice.project({ card = { error = nil } })
      eq({ 'absent' }, absent_plan.lines)

      local empty_plan = mod.OptionalNotice.project({ card = { error = '' } })
      eq({ 'present:[]' }, empty_plan.lines)

      local full_plan = mod.OptionalNotice.project({ card = { error = 'boom' } })
      eq({ 'present:[boom]' }, full_plan.lines)

      fs.remove_file(tmp)
    end)
  end)
end)
