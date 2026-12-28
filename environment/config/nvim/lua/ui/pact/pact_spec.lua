local eq = assert.are.same

local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local fs = require('core.system.fs')
local Mount = require('ui.pact.Mount')
local loader = require('ui.pact.loader')
local port = require('ui.pact.port')
local preview = require('ui.pact.preview')
local project = require('ui.pact.project')
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local function fixture_path(name)
  return vim.fn.getcwd() .. '/lua/ui/pact/fixtures/' .. name
end

local function production_path(name)
  return vim.fn.getcwd() .. '/pact/' .. name
end

local function compile_pact_file(pact_path)
  local mod, err = loader.compile_file(pact_path)
  assert.is_nil(err)
  return mod
end

describe('ui.pact:', function()
  describe('scene SVG semantics:', function()
    it('inherits presentation attributes down groups and applies <defs> styles', function()
      local defs = {
        card = scene.build_element('rect', {
          attrs = { id = 'card', stroke = '#444444', fill = '#111111', rx = 4 },
        }),
      }
      local parent = scene.resolve_style({ fill = '#7aa2f7', ['font-weight'] = 'bold' }, {}, defs)
      local child = scene.resolve_style({ style = '#card', fill = '#9ece6a' }, parent.inherited, defs)

      eq('#9ece6a', child.attrs.fill)
      eq('#444444', child.attrs.stroke)
      eq('bold', child.attrs['font-weight'])
      eq(4, child.attrs.rx)
    end)

    it('expands <use href="#id"> with local attribute overrides', function()
      local defs = {
        dot = scene.build_element('circle', {
          attrs = { id = 'dot', cx = 8, cy = 8, r = 5, fill = '#111111' },
        }),
      }
      local use_node = scene.build_element('use_ref', {
        attrs = { href = '#dot', fill = '#f7768e', opacity = 0.8 },
      })

      local expanded, err = scene.expand_use(use_node, defs)
      assert.is_nil(err)
      eq('circle', expanded.kind)
      eq(8, expanded.attrs.cx)
      eq('#f7768e', expanded.attrs.fill)
      eq(0.8, expanded.attrs.opacity)
      assert.is_nil(expanded.attrs.id)
    end)

    it('rejects duplicate and empty keys in repeat lists', function()
      local dup = scene.build_repeat({ { id = 'a' }, { id = 'a' } }, function(item)
        return scene.build_keyed(item.id, {})
      end)
      eq('error', dup.node_type)
      assert.is_truthy(dup.message:find('duplicate key', 1, true))

      local empty = scene.build_repeat({ { id = '' } }, function(item)
        return scene.build_keyed(item.id, {})
      end)
      eq('error', empty.node_type)
    end)
  end)

  describe('end-to-end Zig compiler to Neovim Mount:', function()
    it('compiles svg_panel.pact, renders text fallback and SVG pixels, and toggles reactive state', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local thread = {
        id = 'sess-1',
        tools = {
          { id = 't1', title = 'Edit a.lua', status = 'completed', diffs = { { path = '/a.lua' } } },
          { id = 't2', title = 'Bash', status = 'failed', diffs = { { path = '/b.lua' } } },
        },
      }

      local mount = Mount(mod.ToolPanel, {
        props = { thread = thread },
        host = { capability = { pixels = false } },
      })

      local ok, err = mount:render()
      assert.is_true(ok, err)

      local lines = mount.buffer:get_lines(0, -1)
      assert.is_truthy(table.concat(lines, '\n'):find('* completed Edit a.lua', 1, true))
      assert.is_truthy(table.concat(lines, '\n'):find('x failed Bash', 1, true))
      assert.is_nil(table.concat(lines, '\n'):find('/a.lua', 1, true))
      assert.is_true(#mount.mark_ids > 0)
      assert.is_true(#mount.bitmaps == 2)
      assert.is_true(mount.bitmaps[1].bitmap:dirty())

      local center = mount.bitmaps[1].bitmap:pixel(16, 16)
      assert.is_true(center.alpha > 0)

      local toggled, toggle_err = mount:dispatch('activate', 1)
      assert.is_true(toggled, toggle_err)

      local expanded_lines = mount.buffer:get_lines(0, -1)
      assert.is_truthy(table.concat(expanded_lines, '\n'):find('/a.lua', 1, true))

      local collapsed, collapse_err = mount:dispatch('activate', 1)
      assert.is_true(collapsed, collapse_err)
      assert.is_nil(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('/a.lua', 1, true))

      mount:unmount()
      eq({}, mount.buffer:get_extmarks(mount.namespace, 0, -1, {}))
    end)

    it('isolates extmarks between two mounts sharing one attached buffer', function()
      local buf = Buffer():create(false, true)
      buf:set_lines({ 'local x = 1', 'local y = 2' }, 0, -1)

      local overlay = state.define({
        name = 'Overlay',
        is_view = true,
        params = { 'color' },
        init_state = function()
          return {}
        end,
        compute_derives = function()
          return {}
        end,
        collect_defs = function()
          return {}
        end,
        render = function(props)
          return scene.build_element('buffer', {
            attrs = { mode = 'attached' },
            children = {
              scene.build_element('text', {
                attrs = { fill = props.color },
                children = { scene.build_text('local') },
              }),
            },
          })
        end,
      })

      local first = Mount(overlay, { buffer = buf, props = { color = '#7aa2f7' } })
      local second = Mount(overlay, { buffer = buf, props = { color = '#9ece6a' } })
      assert.is_true(first:render())
      assert.is_true(second:render())

      eq({ 'local x = 1', 'local y = 2' }, buf:get_lines(0, -1))
      eq(2, #buf:get_extmarks(first.namespace, 0, -1, {}))

      first:unmount()
      eq(1, #buf:get_extmarks(second.namespace, 0, -1, {}))
      eq({ 'local x = 1', 'local y = 2' }, buf:get_lines(0, -1))

      second:unmount()
      eq(0, #buf:get_extmarks(second.namespace, 0, -1, {}))
    end)

    it('projects pixel placeholders when pixels capability is enabled', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local instance = state.create_instance(mod.StatusBadge, { capability = { pixels = true } })
      local resolved, err = instance:render({ status = 'failed' })
      assert.is_nil(err)

      local plan = project.build_plan(resolved, { pixels = true })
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

      local mount = Mount(mod.LiveTranscript, {
        initial_ports = { session = { thread = initial_thread } },
        on_intent = function(envelope)
          received_intents[#received_intents + 1] = envelope
        end,
      })

      assert.is_true(mount:render())
      assert.is_truthy(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('* running Edit a.lua', 1, true))

      assert.is_true(mount:dispatch('activate', 1))
      assert.is_truthy(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('/a.lua', 1, true))

      local session_port = mount:get_port('session')
      local pushed, push_err = session_port:push('thread', {
        id = 'sess-live',
        tools = {
          { id = 't1', title = 'Edit a.lua', status = 'completed', diffs = { { path = '/a.lua' } } },
          { id = 't2', title = 'Run tests', status = 'failed', diffs = {} },
        },
      }, 2)
      assert.is_true(pushed, push_err)

      local streamed_text = table.concat(mount.buffer:get_lines(0, -1), '\n')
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
      for idx, line in ipairs(mount.buffer:get_lines(0, -1)) do
        if line:find('/a.lua', 1, true) then diff_row = idx - 1 end
      end
      assert.is_not_nil(diff_row)
      assert.is_true(mount:dispatch('inspect', diff_row))

      eq(1, #received_intents)
      eq('AgentSession', received_intents[1].port)
      eq('inspect_diff', received_intents[1].intent)
      eq({ 't1', '/a.lua' }, received_intents[1].args)
      eq('user', received_intents[1].origin)

      local rev_before_unmount = mount.revision
      mount:unmount()
      assert.is_true(session_port:push('thread', initial_thread, 4))
      eq(rev_before_unmount, mount.revision)
    end)

    it('resolves host-registered service ports and rejects missing ports in strict mode', function()
      local mod = compile_pact_file(production_path('agent_feed.pact'))

      assert.has_error(function()
        Mount(mod.LiveTranscript, { strict_ports = true })
      end, 'unregistered port AgentSession')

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
        local mount = Mount(mod.LiveTranscript, { strict_ports = true })
        assert.is_true(mount:render())
        eq(shared_channel, mount:get_port('session'))
        assert.is_truthy(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('Hosted Tool', 1, true))
        mount:unmount()
      end)
      port.unregister_service('AgentSession')
      assert.is_true(ok, err)
    end)

    it('compiles all production pact views and rasterizes SVG path with clipPath', function()
      local files = fs.glob(vim.fn.getcwd() .. '/pact/*.pact')
      assert.is_true(#files >= 7)
      for _, file in ipairs(files) do
        local mod = compile_pact_file(file)
        assert.is_table(mod.__manifest)
      end

      local paint_mod = compile_pact_file(fixture_path('paint.pact'))
      local mount = Mount(paint_mod.ActivityStrip, {
        props = {
          frame = {
            label = 'ok',
            path = 'M 0 8 L 32 8 Q 16 14 4 4',
            points = { { id = 'p1', x = 16, y = 8, radius = 2 } },
          },
        },
        host = { capability = { pixels = false } },
      })

      assert.is_true(mount:render())
      eq(1, #mount.bitmaps)
      local bmp = mount.bitmaps[1].bitmap
      assert.is_true(bmp:dirty())
      assert.is_true(bmp:pixel(32, 16).alpha > 0)
      mount:unmount()
    end)

    it('binds buffer keymaps safely and unbinds them on unmount', function()
      local mod = compile_pact_file(fixture_path('svg_panel.pact'))
      local mount = Mount(mod.ToolPanel, {
        props = {
          thread = {
            id = 'keys-1',
            tools = {
              { id = 't1', title = 'Keymap Tool', status = 'completed', diffs = { { path = '/k.lua' } } },
            },
          },
        },
        host = { capability = { pixels = false } },
      })

      assert.is_true(mount:render())
      mount:bind_keys({ ['<CR>'] = 'activate' })

      local maps_before = vim.api.nvim_buf_get_keymap(mount.buffer.bufnr, 'n')
      assert.are.same(1, #maps_before)

      mount:unmount()
      local maps_after = vim.api.nvim_buf_get_keymap(mount.buffer.bufnr, 'n')
      assert.are.same(0, #maps_after)
    end)

    it('keeps a scrolled-up reader anchored while a second split follows streaming updates', function()
      local mod = compile_pact_file(production_path('agent_feed.pact'))
      local tools = {}
      for i = 1, 10 do
        tools[i] = { id = 't' .. i, title = 'Tool ' .. i, status = 'completed', diffs = {} }
      end

      vim.o.lines = 10
      local reader = Window.get_current()
      vim.cmd('vsplit')
      local tail = Window.get_current()

      local mount = Mount(mod.LiveTranscript, {
        follow = true,
        initial_ports = { session = { thread = { id = 'follow-1', tools = tools } } },
        host = { capability = { pixels = false } },
      })
      vim.api.nvim_win_set_buf(reader.win_id, mount.buffer.bufnr)
      vim.api.nvim_win_set_buf(tail.win_id, mount.buffer.bufnr)

      assert.is_true(mount:render())
      mount:land_windows({ reader, tail })

      reader:set_cursor({ 2, 0 })
      mount.follow:observe(reader)
      assert.is_true(mount.follow:is_holding(reader))
      local reader_before = reader:get_view()

      tools[11] = { id = 't11', title = 'Tool 11', status = 'failed', diffs = {} }
      assert.is_true(mount:get_port('session'):push('thread', { id = 'follow-1', tools = tools }, 2))

      local reader_after = reader:get_view()
      eq(reader_before.lnum, reader_after.lnum)
      eq(reader_before.topline, reader_after.topline)
      eq(#mount.buffer:get_lines(0, -1), tail:get_cursor()[1])

      mount:unmount()
      tail:close()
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

      local handle, err = preview.open(tmp, { host = { capability = { pixels = false } } })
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
      local mount = Mount(mod.TestRun, {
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
        host = { capability = { pixels = false } },
      })

      assert.is_true(mount:render())
      local lines = mount.buffer:get_lines(0, -1)
      assert.is_true(#lines >= 5)
      assert.is_true(vim.startswith(lines[1], '╭─') and vim.endswith(lines[1], '─╮'))
      assert.is_truthy(lines[2]:find('Line1 Line2', 1, true))
      for i = 2, #lines - 1 do
        assert.is_true(vim.startswith(lines[i], '│') and vim.endswith(lines[i], '│'))
      end
      assert.is_true(vim.startswith(lines[#lines], '╰─') and vim.endswith(lines[#lines], '─╯'))
      mount:unmount()
    end)

    it('projects zero-gap rows into virt_line chunks and dispatches AskCard intents', function()
      local pact = require('ui.pact')
      local ask_card = assert(pact.load('ask_card'))
      local received = {}
      local mount = Mount(ask_card.AskCard, {
        initial_ports = {
          ask = {
            card = {
              id = 'ask-1',
              kind = 'permission',
              icon = '? ',
              icon_hl = 'UiWarn',
              has_asker = false,
              asker = '',
              prompt_text = 'Bash ls',
              has_step = false,
              step_text = '',
              step_bar = '',
              has_more = true,
              more_text = '  (+1 more)',
              has_label = false,
              label_text = '',
              has_url = false,
              url_text = '',
              has_writing = false,
              writing_text = '',
              has_error = false,
              error_text = '',
              decline_key = '0',
              interrupt_key = '<C-c>',
              choices = {
                {
                  id = '1:1',
                  key_label = '1',
                  has_check = false,
                  check_text = '',
                  label_text = ' Allow once',
                  has_description = false,
                  description_text = '',
                },
              },
            },
          },
        },
        on_intent = function(envelope)
          received[#received + 1] = envelope
        end,
        host = { capability = { pixels = false } },
      })

      assert.is_true(mount:render())
      local chunks = project.build_chunks(mount.plan)
      eq({
        { '? ', 'UiWarn' },
        { 'Allow ', 'UiWarn' },
        { 'Bash ls', 'UiPromptBar' },
        { '?', 'UiWarn' },
        { '  (+1 more)', 'UiMuted' },
      }, chunks[1])
      eq({ { '   ' }, { '1', 'UiAccent' }, { ' Allow once' } }, chunks[2])
      eq({ { '   ' }, { '<C-c>', 'UiAccent' }, { ' interrupt', 'UiMuted' } }, chunks[3])

      assert.is_true(mount:dispatch('activate', 1))
      eq(1, #received)
      eq('choose', received[1].intent)
      eq({ '1' }, received[1].args)
      mount:unmount()
    end)

    it('highlights every production .pact file cleanly with Tree-sitter', function()
      local parser_path = (vim.env.HOME or '') .. '/.local/share/nvim/site/parser/pact.so'
      assert.is_true(vim.treesitter.language.add('pact', { path = parser_path }))
      local hl = assert(vim.treesitter.query.get('pact', 'highlights'))
      local ind = assert(vim.treesitter.query.get('pact', 'indents'))
      local files = fs.glob(vim.fn.getcwd() .. '/pact/*.pact')
      assert.is_true(#files >= 6)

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

    it('caches compiled .pact views on disk and reloads seamlessly without gen/ files', function()
      local pact = require('ui.pact')
      pact.clear_cache('ask_card')
      local first, err1 = pact.load('ask_card')
      assert.is_nil(err1)
      assert.is_table(first.AskCard)

      pact.clear_cache('ask_card')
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
  end)
end)
