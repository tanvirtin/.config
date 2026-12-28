local eq = assert.are.same

local fs = require('core.system.fs')
local loader = require('ui.pact.loader')

local function resolve_repo_root()
  local cwd = fs.cwd()
  local direct = fs.joinpath(cwd, 'engine', 'src', 'pact', 'runtime')
  if fs.exists(direct) then return cwd end
  return fs.dirname(fs.dirname(fs.dirname(cwd)))
end

local function load_runtime_factory(name)
  local path = fs.joinpath(resolve_repo_root(), 'engine', 'src', 'pact', 'runtime', name .. '.lua')
  assert.is_true(fs.exists(path), 'missing runtime file: ' .. path)
  local factory = assert(loadfile(path))()
  assert.are.equal('function', type(factory))
  return factory
end

local function compile_temp_pact(lines)
  local tmp = fs.tmpname() .. '.pact'
  fs.write_file(tmp, lines)
  local lua_source, compile_err = loader.compile_source(tmp, { target = 'nvim' })
  if not lua_source then
    fs.remove_file(tmp)
    return nil, compile_err
  end
  local chunk, parse_err = load(lua_source, '@' .. tmp)
  if not chunk then
    fs.remove_file(tmp)
    return nil, string.format('%s: Lua parse error: %s', tmp, tostring(parse_err))
  end
  local ok, mod = pcall(chunk)
  fs.remove_file(tmp)
  if not ok then return nil, string.format('%s: runtime load error: %s', tmp, tostring(mod)) end
  return mod
end

local function compile_temp_bundle(entries)
  local dir = fs.tmpname() .. '_dir'
  vim.fn.mkdir(dir, 'p')
  local paths = {}
  for name, lines in pairs(entries) do
    local path = fs.joinpath(dir, name .. '.pact')
    fs.write_file(path, lines)
    paths[#paths + 1] = path
  end
  table.sort(paths)
  local args = { '--bundle' }
  for _, path in ipairs(paths) do
    args[#args + 1] = path
  end
  local lua_source, compile_err = loader._run_compiler(args)
  for _, path in ipairs(paths) do
    fs.remove_file(path)
  end
  vim.fn.delete(dir, 'rf')
  if not lua_source then return nil, compile_err end
  local chunk, parse_err = load(lua_source, '@temp_bundle.lua')
  if not chunk then return nil, 'bundle Lua parse error: ' .. tostring(parse_err) end
  local ok, bundle = pcall(chunk)
  if not ok then return nil, 'bundle load error: ' .. tostring(bundle) end
  return bundle
end

local function read_statusline_eval(win)
  return vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win, highlights = true })
end

describe('ui.pact codegen gates:', function()
  describe('Step 2 pilot runtime helpers under engine/src/pact/runtime/:', function()
    it('loads sanitize, display_width, ensure_line and append via explicit dependency factories', function()
      local sanitize = load_runtime_factory('sanitize')({}).sanitize
      local display_width = load_runtime_factory('display_width')({}).display_width
      local ensure_line = load_runtime_factory('ensure_line')({}).ensure_line
      local append = load_runtime_factory('append')({
        sanitize = sanitize,
        ensure_line = ensure_line,
      }).append

      eq('', sanitize(nil))
      eq('hello world', sanitize('hello\r\n\nworld'))
      eq('42', sanitize(42))

      eq(0, display_width(''))
      eq(4, display_width('pact'))
      eq(vim.fn.strdisplaywidth('A界é👩‍💻'), display_width('A界é👩‍💻'))

      local ctx = {
        lines = {},
        highlights = {},
        frames = { { outer_indent = 1, inner_pad = 1, stroke = 'UiBorder' } },
        indent = 2,
        inline_row = 1,
      }
      ensure_line(ctx, 1)
      eq(' │   ', ctx.lines[1])
      eq(1, #ctx.highlights)
      eq({ row = 0, col_start = 1, col_end = 1 + #'│', fill = 'UiBorder', bold = false }, ctx.highlights[1])

      ensure_line(ctx, 1)
      eq(1, #ctx.highlights)

      ctx.pending_gap = '  '
      ctx.pending_gap_row = 1
      eq(1, append(ctx, '', 'UiAccent', true))
      eq(' │   ', ctx.lines[1])
      eq('  ', ctx.pending_gap)
      eq(1, #ctx.highlights)

      local start_byte = #' │   ' + #'  '
      local text = 'A界é👩‍💻'
      eq(1, append(ctx, text, 'UiAccent', true))
      eq(' │     ' .. text, ctx.lines[1])
      assert.is_nil(ctx.pending_gap)
      assert.is_nil(ctx.pending_gap_row)
      eq(2, #ctx.highlights)
      eq({
        row = 0,
        col_start = start_byte,
        col_end = start_byte + #text,
        fill = 'UiAccent',
        bold = true,
      }, ctx.highlights[2])

      eq(1, append(ctx, 'plain\nline', nil, false))
      eq(' │     ' .. text .. 'plain line', ctx.lines[1])
      eq(2, #ctx.highlights)
    end)

    it('loads read_buffer, read_cursor, read_diagnostics, read_editor and editor_action factories cleanly', function()
      local read_buffer = load_runtime_factory('read_buffer')({}).read_buffer
      local read_cursor = load_runtime_factory('read_cursor')({}).read_cursor
      local read_diagnostics = load_runtime_factory('read_diagnostics')({}).read_diagnostics
      local read_editor = load_runtime_factory('read_editor')({}).read_editor
      local editor_action = load_runtime_factory('editor_action')({}).editor_action

      local ns = vim.api.nvim_create_namespace('pact.runtime.unit')
      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(buf, '/tmp/pact_runtime_unit.lua')
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'line1', 'line2', 'line3' })
      vim.bo[buf].modified = true
      local win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win, buf)
      vim.api.nvim_win_set_cursor(win, { 2, 3 })
      vim.diagnostic.set(ns, buf, {
        { lnum = 1, col = 2, severity = vim.diagnostic.severity.ERROR, message = 'bad\nmsg' },
      })

      local binfo = read_buffer(buf)
      eq('pact_runtime_unit.lua', binfo.name)
      assert.is_true(binfo.modified)
      eq({ line = 2, col = 4 }, read_cursor(win))

      local diags = read_diagnostics(buf)
      eq(1, #diags)
      eq('error', diags[1].severity)
      eq('bad msg', diags[1].message)
      eq(2, diags[1].line)
      eq(3, diags[1].col)

      local partial = read_editor({ win = win, buf = buf }, read_buffer, nil, nil)
      eq('pact_runtime_unit.lua', partial.buffer.name)
      assert.is_nil(partial.cursor)
      assert.is_nil(partial.diagnostics)

      local closed = false
      assert.is_true(editor_action('close', {}, {
        close = function()
          closed = true
        end,
      }))
      assert.is_true(closed)

      local jumped = editor_action('jump', { buf, 3, 2 }, { source_win = win })
      assert.is_true(jumped)
      eq({ 3, 1 }, vim.api.nvim_win_get_cursor(win))
      assert.is_false(editor_action('unknown', {}, {}))

      vim.diagnostic.reset(ns, buf)
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end)

    it('patches buffers incrementally across no-op, append, prepend, middle insert/delete and drift', function()
      local ensure_hl = load_runtime_factory('ensure_hl')({}).ensure_hl
      local patch_buffer = load_runtime_factory('patch_buffer')({ ensure_hl = ensure_hl }).patch_buffer

      local buf = vim.api.nvim_create_buf(false, true)
      local ns = vim.api.nvim_create_namespace('pact.patch.unit')
      local handle = { bufnr = buf, namespace = ns, mark_ids = {} }

      local function get_marks()
        local raw = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
        local out = {}
        for _, m in ipairs(raw) do
          out[#out + 1] = { row = m[2], col = m[3], end_col = m[4].end_col, hl = m[4].hl_group }
        end
        return out
      end

      local r1 = patch_buffer(buf, ns, handle, { 'alpha', 'beta', 'gamma' }, {
        { row = 0, col_start = 0, col_end = 5, fill = 'UiTitle', bold = false },
        { row = 2, col_start = 0, col_end = 5, fill = 'UiMuted', bold = false },
      })
      assert.is_true(r1.full_sync)
      assert.is_true(r1.lines_changed)
      assert.is_true(r1.marks_changed)
      eq({ 'alpha', 'beta', 'gamma' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      eq({
        { row = 0, col = 0, end_col = 5, hl = 'UiTitle' },
        { row = 2, col = 0, end_col = 5, hl = 'UiMuted' },
      }, get_marks())

      local before_ids = table.concat(handle.mark_ids, ',')
      local r2 = patch_buffer(buf, ns, handle, { 'alpha', 'beta', 'gamma' }, {
        { row = 0, col_start = 0, col_end = 5, fill = 'UiTitle', bold = false },
        { row = 2, col_start = 0, col_end = 5, fill = 'UiMuted', bold = false },
      })
      assert.is_false(r2.full_sync)
      assert.is_false(r2.lines_changed)
      assert.is_false(r2.marks_changed)
      eq(before_ids, table.concat(handle.mark_ids, ','))

      local r3 = patch_buffer(buf, ns, handle, { 'alpha', 'beta', 'gamma', 'delta' }, {
        { row = 0, col_start = 0, col_end = 5, fill = 'UiTitle', bold = false },
        { row = 2, col_start = 0, col_end = 5, fill = 'UiMuted', bold = false },
        { row = 3, col_start = 0, col_end = 5, fill = 'UiAccent', bold = false },
      })
      assert.is_false(r3.full_sync)
      assert.is_true(r3.lines_changed)
      eq(3, r3.start_row)
      eq(3, r3.end_row)
      eq({ 'alpha', 'beta', 'gamma', 'delta' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      eq({
        { row = 0, col = 0, end_col = 5, hl = 'UiTitle' },
        { row = 2, col = 0, end_col = 5, hl = 'UiMuted' },
        { row = 3, col = 0, end_col = 5, hl = 'UiAccent' },
      }, get_marks())

      local r4 = patch_buffer(buf, ns, handle, { 'head', 'alpha', 'beta', 'gamma', 'delta' }, {
        { row = 0, col_start = 0, col_end = 4, fill = 'UiWarn', bold = false },
        { row = 1, col_start = 0, col_end = 5, fill = 'UiTitle', bold = false },
        { row = 3, col_start = 0, col_end = 5, fill = 'UiMuted', bold = false },
        { row = 4, col_start = 0, col_end = 5, fill = 'UiAccent', bold = false },
      })
      assert.is_false(r4.full_sync)
      eq(0, r4.start_row)
      eq(0, r4.end_row)
      eq({ 'head', 'alpha', 'beta', 'gamma', 'delta' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      eq({
        { row = 0, col = 0, end_col = 4, hl = 'UiWarn' },
        { row = 1, col = 0, end_col = 5, hl = 'UiTitle' },
        { row = 3, col = 0, end_col = 5, hl = 'UiMuted' },
        { row = 4, col = 0, end_col = 5, hl = 'UiAccent' },
      }, get_marks())

      local r5 = patch_buffer(buf, ns, handle, { 'head', 'delta' }, {
        { row = 0, col_start = 0, col_end = 4, fill = 'UiWarn', bold = false },
        { row = 1, col_start = 0, col_end = 5, fill = 'UiAccent', bold = false },
      })
      assert.is_false(r5.full_sync)
      eq({ 'head', 'delta' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      eq({
        { row = 0, col = 0, end_col = 4, hl = 'UiWarn' },
        { row = 1, col = 0, end_col = 5, hl = 'UiAccent' },
      }, get_marks())

      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'drifted' })
      vim.bo[buf].modifiable = false
      local r6 = patch_buffer(buf, ns, handle, { 'head', 'delta' }, {
        { row = 0, col_start = 0, col_end = 4, fill = 'UiWarn', bold = false },
        { row = 1, col_start = 0, col_end = 5, fill = 'UiAccent', bold = false },
      })
      assert.is_true(r6.full_sync)
      eq({ 'head', 'delta' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      eq({
        { row = 0, col = 0, end_col = 4, hl = 'UiWarn' },
        { row = 1, col = 0, end_col = 5, hl = 'UiAccent' },
      }, get_marks())

      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end)
  end)

  describe('Gate 1 headless Neovim parse and load of all production .pact files:', function()
    it('compiles and loads every production .pact module standalone with target Neovim', function()
      local pact_dir = loader.resolve_dir()
      local files = fs.glob(fs.joinpath(pact_dir, '*.pact'))
      table.sort(files)
      assert.is_true(#files >= 25)

      local failures = {}
      for _, path in ipairs(files) do
        local lua_source, compile_err = loader.compile_source(path, { target = 'nvim' })
        if not lua_source then
          failures[#failures + 1] = string.format('%s: compile failed: %s', path, tostring(compile_err))
        else
          local chunk, parse_err = load(lua_source, '@' .. path)
          if not chunk then
            failures[#failures + 1] = string.format('%s: Lua parse failed: %s', path, tostring(parse_err))
          else
            local ok, mod = pcall(chunk)
            if not ok then
              failures[#failures + 1] = string.format('%s: chunk exec failed: %s', path, tostring(mod))
            elseif type(mod) ~= 'table' then
              failures[#failures + 1] = string.format('%s: expected table module, got %s', path, type(mod))
            end
          end
        end
      end

      eq({}, failures)
    end)

    it('compiles and loads the full production bundle and every module inside it', function()
      local pact_dir = loader.resolve_dir()
      local files = fs.glob(fs.joinpath(pact_dir, '*.pact'))
      table.sort(files)
      local args = { '--bundle' }
      for _, path in ipairs(files) do
        args[#args + 1] = path
      end

      local lua_source, compile_err = loader._run_compiler(args)
      assert.is_nil(compile_err)
      local chunk, parse_err = load(lua_source, '@production_bundle.lua')
      assert.is_nil(parse_err)
      local bundle = chunk()
      assert.is_true(bundle.__bundle)

      for _, path in ipairs(files) do
        local name = loader.normalize_name(fs.basename(path))
        local mod = bundle.load(name)
        assert.are.equal('table', type(mod), 'missing bundled module: ' .. name)
      end
    end)
  end)

  describe('Gate 1 edge expression behavior (standalone and bundle):', function()
    it('preserves double negation -(-x) and -(-1) without emitting a Lua comment', function()
      local src = {
        'export view DoubleNeg(x: Number) {',
        '  <svg>',
        '    <text>{format("%d %d", -(-x), -(-1))}</text>',
        '  </svg>',
        '}',
      }
      local mod, err = compile_temp_pact(src)
      assert.is_nil(err)
      local plan = mod.DoubleNeg.project({ x = 7 })
      eq({ '7 1' }, plan.lines)

      local bundle, berr = compile_temp_bundle({ double_neg = src })
      assert.is_nil(berr)
      local bplan = bundle.load('double_neg').DoubleNeg.project({ x = -3 })
      eq({ '-3 1' }, bplan.lines)
    end)

    it('handles Lua 5.1 keywords and goto in parameters, fields, table keys and locals cleanly', function()
      local src = {
        'model Range {',
        '  end: Number',
        '  goto: Text',
        '}',
        'component Badge(end: Number, goto: Text) {',
        '  <svg>',
        '    <text>{format("%d:%s", end, goto)}</text>',
        '  </svg>',
        '}',
        'export view KeywordProps(end: Number, goto: Text, range: Range) {',
        '  state repeat: Number = end',
        '  <svg>',
        '    <text>{format("%d %s %d %s %d ", end, goto, range.end, range.goto, repeat)}</text>',
        '    <Badge end={range.end} goto={range.goto} />',
        '  </svg>',
        '}',
      }
      local mod, err = compile_temp_pact(src)
      assert.is_nil(err)
      local plan = mod.KeywordProps.project({
        ['end'] = 10,
        ['goto'] = 'jump',
        range = { ['end'] = 20, ['goto'] = 'target' },
      })
      eq({ '10 jump 20 target 10 ', '20:target' }, plan.lines)

      local bundle, berr = compile_temp_bundle({ keyword_props = src })
      assert.is_nil(berr)
      local bplan = bundle.load('keyword_props').KeywordProps.project({
        ['end'] = 1,
        ['goto'] = 'a',
        range = { ['end'] = 2, ['goto'] = 'b' },
      })
      eq({ '1 a 2 b 1 ', '2:b' }, bplan.lines)
    end)

    it('returns false for flag ? false : true when flag is true without evaluating the untaken branch', function()
      local src = {
        'model Box {',
        '  label: Text',
        '}',
        'export view TernaryBool(flag: Bool, box: Box?) {',
        '  <svg>',
        '    <text>{format("%s %s %s", flag ? false : true, flag ? "safe" : box.label, !flag ? box.label : false)}</text>',
        '  </svg>',
        '}',
      }
      local mod, err = compile_temp_pact(src)
      assert.is_nil(err)
      eq({ 'false safe false' }, mod.TernaryBool.project({ flag = true, box = nil }).lines)
      eq({ 'true hi hi' }, mod.TernaryBool.project({ flag = false, box = { label = 'hi' } }).lines)

      local bundle, berr = compile_temp_bundle({ ternary_bool = src })
      assert.is_nil(berr)
      eq({ 'false safe false' }, bundle.load('ternary_bool').TernaryBool.project({ flag = true, box = nil }).lines)
      eq(
        { 'true hi hi' },
        bundle.load('ternary_bool').TernaryBool.project({ flag = false, box = { label = 'hi' } }).lines
      )
    end)

    it('prunes unreachable private components and dead branches while keeping runtime bundle lookup', function()
      local src = {
        'component Unused() {',
        '  <svg><text>unreachable-private</text></svg>',
        '}',
        'component DeadBranch() {',
        '  <svg><text>dead-branch-comp</text></svg>',
        '}',
        'component Leaf() {',
        '  <svg><text>live-leaf</text></svg>',
        '}',
        'export view Main(flag: Bool) {',
        '  <svg>',
        '    when false { <DeadBranch /> } else { <text>kept-else</text> }',
        '    when flag { <Leaf /> }',
        '    <text>{true ? "const-true" : "dead-const-false"}</text>',
        '  </svg>',
        '}',
      }
      local dir = fs.tmpname() .. '_opt_bundle'
      vim.fn.mkdir(dir, 'p')
      local mod_path = fs.joinpath(dir, 'pruned.pact')
      fs.write_file(mod_path, src)
      local lua_source, err = loader._run_compiler({ '--bundle', mod_path })
      fs.remove_file(mod_path)
      vim.fn.delete(dir, 'rf')

      assert.is_nil(err)
      assert.is_nil(lua_source:find('unreachable-private', 1, true))
      assert.is_nil(lua_source:find('dead-branch-comp', 1, true))
      assert.is_nil(lua_source:find('dead-const-false', 1, true))

      local bundle = assert(load(lua_source, '@opt_bundle.lua'))()
      local dynamic_mod = table.concat({ 'pru', 'ned' })
      local dynamic_view = table.concat({ 'Ma', 'in' })
      eq(
        { 'kept-else', 'live-leaf', 'const-true' },
        bundle.load(dynamic_mod)[dynamic_view].project({ flag = true }).lines
      )
      local rendered, rerr = bundle.render(dynamic_mod, dynamic_view, { props = { flag = false } })
      assert.is_nil(rerr)
      eq({ 'kept-else', 'const-true' }, rendered.plan.lines)
    end)

    it(
      'runs declarative every and after timers, stops on when guard, auto-closes popups, and cleans up on unmount',
      function()
        local countdown_src = {
          'export view Countdown(limit: Number) {',
          '  state count: Number = 0',
          '  timer tick every 15 when count < limit { count = count + 1 }',
          '  <svg>',
          '    <text>{format("ticks=%d", count)}</text>',
          '  </svg>',
          '}',
        }
        local mod, err = compile_temp_pact(countdown_src)
        assert.is_nil(err)
        local handle = mod.Countdown.mount({ props = { limit = 3 } })
        eq({ 'ticks=0' }, handle:get_lines())

        local reached = vim.wait(600, function()
          return handle:get_lines()[1] == 'ticks=3'
        end, 10)
        assert.is_true(reached)
        eq(nil, next(handle._timers or {}))
        handle:unmount()

        local toast_src = {
          'popup AutoToast(title = "Toast", width = 24) {',
          '  timer dismiss after 25 { editor.close() }',
          '  <svg>',
          '    <text fill="UiInfo">saved!</text>',
          '  </svg>',
          '}',
        }
        local toast_mod, terr = compile_temp_pact(toast_src)
        assert.is_nil(terr)
        toast_mod.activate()
        local th = toast_mod.AutoToast.open()
        assert.is_true(vim.api.nvim_win_is_valid(th.win))
        local closed = vim.wait(600, function()
          return th.unmounted == true
        end, 10)
        assert.is_true(closed)
        assert.is_false(vim.api.nvim_win_is_valid(th.win))
        eq(nil, next(th._timers or {}))
        toast_mod.deactivate()

        local cancel_handle = mod.Countdown.mount({ props = { limit = 50 } })
        assert.is_true(next(cancel_handle._timers or {}) ~= nil)
        cancel_handle:unmount()
        eq(nil, next(cancel_handle._timers or {}))
      end
    )

    it('mounts a host-owned editable input buffer, fires on:change and on:submit, and cleans up', function()
      local src = {
        'popup QuickFilter(title = "Filter", width = 44) {',
        '  state query: Text = ""',
        '  state submitted: Text = ""',
        '  <svg>',
        '    <input value={query} placeholder="Type to filter..." prompt="> " on:change={query = value} on:submit={submitted = value} />',
        '    <text on:activate={query = ""}>{format("q=%s s=%s", query, submitted)}</text>',
        '  </svg>',
        '}',
      }
      local mod, err = compile_temp_pact(src)
      assert.is_nil(err)

      mod.activate()
      local handle = mod.QuickFilter.open()
      assert.is_true(vim.api.nvim_win_is_valid(handle.win))
      assert.is_true(vim.api.nvim_buf_is_valid(handle.input_buf))
      assert.is_true(vim.api.nvim_win_is_valid(handle.input_win))
      assert.is_true(vim.bo[handle.input_buf].modifiable)
      eq({ '> Type to filter...', 'q= s=' }, handle:get_lines())

      vim.api.nvim_buf_set_lines(handle.input_buf, 0, -1, false, { 'pact' })
      vim.api.nvim_exec_autocmds('TextChanged', { buffer = handle.input_buf })
      eq({ '> pact', 'q=pact s=' }, handle:get_lines())
      eq({ 'pact' }, vim.api.nvim_buf_get_lines(handle.input_buf, 0, -1, false))

      vim.api.nvim_set_current_win(handle.input_win)
      local cr = vim.api.nvim_replace_termcodes('<CR>', true, false, true)
      vim.api.nvim_feedkeys(cr, 'xt', false)
      eq({ '> pact', 'q=pact s=pact' }, handle:get_lines())

      assert.is_true(handle:dispatch('activate', 1))
      eq({ '> Type to filter...', 'q= s=pact' }, handle:get_lines())
      eq({ '' }, vim.api.nvim_buf_get_lines(handle.input_buf, 0, -1, false))

      local input_buf = handle.input_buf
      local input_win = handle.input_win
      mod.deactivate()
      assert.is_false(vim.api.nvim_win_is_valid(input_win))
      assert.is_false(vim.api.nvim_buf_is_valid(input_buf))
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactInput_' .. tostring(input_buf) }))
    end)
  end)

  describe('Step 3 host lifecycle parity (statusline alone, popup alone, and both combined):', function()
    local prev_statusline
    local prev_ns

    before_each(function()
      prev_statusline = vim.o.statusline
      prev_ns = vim.api.nvim_create_namespace('pact.parity.diag')
    end)

    after_each(function()
      pcall(vim.api.nvim_create_augroup, 'PactStatusline_Statusline', { clear = true })
      pcall(vim.api.nvim_create_augroup, 'PactPopupLive_DiagnosticsPopup', { clear = true })
      vim.o.statusline = prev_statusline
    end)

    it('matches statusline and popup splits, reordered choices, events and reload teardown', function()
      local stl_path = fs.joinpath(loader.resolve_dir(), 'statusline_plugin.pact')
      local pop_path = fs.joinpath(loader.resolve_dir(), 'diagnostics_popup.pact')

      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(buf, '/tmp/pact_parity_shared.lua')
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        'local line1 = 1',
        'local line2 = 2',
        'local line3 = 3',
        'local line4 = 4',
      })
      local win1 = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win1, buf)
      vim.api.nvim_win_set_cursor(win1, { 1, 2 })

      vim.cmd('vsplit')
      local win2 = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win2, buf)
      vim.api.nvim_win_set_cursor(win2, { 4, 6 })
      vim.api.nvim_set_current_win(win1)

      vim.diagnostic.set(prev_ns, buf, {
        { lnum = 1, col = 2, severity = vim.diagnostic.severity.ERROR, message = 'first err' },
        { lnum = 3, col = 4, severity = vim.diagnostic.severity.WARN, message = 'second warn' },
      })

      local stl_alone = assert(loader.compile_file(stl_path, { target = 'nvim' }))
      stl_alone.activate()
      local alone_stl_w1 = read_statusline_eval(win1)
      local alone_stl_w2 = read_statusline_eval(win2)
      local alone_stl_autocmds = #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' })
      stl_alone.deactivate()
      eq(prev_statusline, vim.o.statusline)
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))

      local pop_alone = assert(loader.compile_file(pop_path, { target = 'nvim' }))
      pop_alone.activate()
      local pop_handle_alone = pop_alone.DiagnosticsPopup.open()
      local alone_pop_lines = pop_handle_alone:get_lines()
      local alone_pop_marks =
        #vim.api.nvim_buf_get_extmarks(pop_handle_alone.bufnr, pop_handle_alone.namespace, 0, -1, {})
      local alone_pop_autocmds = #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' })
      pop_alone.deactivate()
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' }))

      local stl_comb = assert(loader.compile_file(stl_path, { target = 'nvim' }))
      local pop_comb = assert(loader.compile_file(pop_path, { target = 'nvim' }))
      stl_comb.activate()
      pop_comb.activate()

      local comb_stl_w1 = read_statusline_eval(win1)
      local comb_stl_w2 = read_statusline_eval(win2)
      eq(alone_stl_w1.str, comb_stl_w1.str)
      eq(alone_stl_w2.str, comb_stl_w2.str)
      assert.is_truthy(comb_stl_w1.str:find('1:3', 1, true))
      assert.is_truthy(comb_stl_w2.str:find('4:7', 1, true))
      eq(alone_stl_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))

      local pop_handle_comb = pop_comb.DiagnosticsPopup.open()
      eq(alone_pop_lines, pop_handle_comb:get_lines())
      eq(alone_pop_marks, #vim.api.nvim_buf_get_extmarks(pop_handle_comb.bufnr, pop_handle_comb.namespace, 0, -1, {}))
      eq(alone_pop_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' }))

      vim.diagnostic.set(prev_ns, buf, {
        { lnum = 3, col = 4, severity = vim.diagnostic.severity.WARN, message = 'second warn' },
        { lnum = 1, col = 2, severity = vim.diagnostic.severity.ERROR, message = 'first err' },
      })
      pop_handle_comb:render()
      assert.is_truthy(pop_handle_comb:get_lines()[1]:find('4:5', 1, true))
      assert.is_truthy(pop_handle_comb:get_lines()[2]:find('2:3', 1, true))

      assert.is_true(pop_handle_comb:dispatch('activate', 0))
      eq({ 4, 4 }, vim.api.nvim_win_get_cursor(0))

      local stl_reloaded = assert(loader.compile_file(stl_path, { target = 'nvim' }))
      local pop_reloaded = assert(loader.compile_file(pop_path, { target = 'nvim' }))
      stl_reloaded.activate()
      pop_reloaded.activate()

      stl_comb.deactivate()
      pop_comb.deactivate()
      eq(alone_stl_autocmds, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))
      assert.is_truthy(vim.o.statusline:find('__PACT_STATUSLINES%.Statusline', 1))

      stl_reloaded.deactivate()
      pop_reloaded.deactivate()
      eq(prev_statusline, vim.o.statusline)
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' }))

      vim.api.nvim_win_set_cursor(win1, { 1, 2 })
      local bundle = assert(loader.load_bundle({ reload = true, no_cache = true }))
      local stl_bundled = bundle.load('statusline_plugin')
      local pop_bundled = bundle.load('diagnostics_popup')
      stl_bundled.activate()
      pop_bundled.activate()
      eq(alone_stl_w1.str, read_statusline_eval(win1).str)
      eq(alone_stl_w2.str, read_statusline_eval(win2).str)
      local bundled_pop = pop_bundled.DiagnosticsPopup.open()
      assert.is_truthy(bundled_pop:get_lines()[1]:find('4:5', 1, true))
      stl_bundled.deactivate()
      pop_bundled.deactivate()
      eq(prev_statusline, vim.o.statusline)
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' }))
      eq(0, #vim.api.nvim_get_autocmds({ group = 'PactPopupLive_DiagnosticsPopup' }))

      vim.diagnostic.reset(prev_ns, buf)
      if vim.api.nvim_win_is_valid(win2) then vim.api.nvim_win_close(win2, true) end
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end)
  end)

  describe('Step 4 loader source-map resolution and import cache invalidation:', function()
    it(
      'maps real compiler-emitted standalone and bundle post-load errors without misattributing foreign frames',
      function()
        local tmp = fs.tmpname() .. '_long_path_for_truncation_check.pact'
        fs.write_file(tmp, {
          'model Item {',
          '  title: Text',
          '}',
          'export view Crasher(item: Item) {',
          '  <svg>',
          '    <text>{item.title}</text>',
          '  </svg>',
          '}',
        })

        local lua_source, compile_err = loader.compile_source(tmp, { target = 'nvim' })
        assert.is_nil(compile_err)
        local smap = loader.parse_source_map(lua_source)
        assert.is_true(next(smap) ~= nil)

        local mod, load_err = loader._load_lua_chunk(lua_source, tmp)
        assert.is_nil(load_err)

        local ok, raw_trace = xpcall(function()
          return mod.Crasher.project({ item = nil })
        end, debug.traceback)
        assert.is_false(ok)

        local mapped = loader.format_error(raw_trace, nil, tmp)
        assert.is_truthy(mapped:find('pact[' .. tmp .. ':', 1, true))
        assert.is_truthy(mapped:find('stack traceback:', 1, true))

        local foreign = 'unrelated_file.lua:6: boom\nstack traceback:\n\tunrelated_file.lua:6: in main chunk'
        eq(foreign, loader.format_error(foreign, lua_source, tmp))

        local bundle_dir = fs.tmpname() .. '_smap_bundle'
        vim.fn.mkdir(bundle_dir, 'p')
        local bfile = fs.joinpath(bundle_dir, 'crasher.pact')
        fs.write_file(bfile, {
          'model Item {',
          '  title: Text',
          '}',
          'export view Crasher(item: Item) {',
          '  <svg>',
          '    <text>{item.title}</text>',
          '  </svg>',
          '}',
        })
        local bundle_lua, berr = loader._run_compiler({ '--bundle', bfile })
        assert.is_nil(berr)
        local bundle_chunk = '/very/long/virtual/cache/path/for/truncation/test_bundle.lua'
        local bundle, bload_err = loader._load_lua_chunk(bundle_lua, bundle_chunk)
        assert.is_nil(bload_err)
        local bok, btrace = xpcall(function()
          return bundle.load('crasher').Crasher.project({ item = nil })
        end, debug.traceback)
        assert.is_false(bok)
        local bmapped = loader.format_error(btrace, nil, bundle_chunk)
        assert.is_truthy(bmapped:find('pact[' .. bfile .. ':', 1, true))
        assert.is_truthy(bmapped:find('stack traceback:', 1, true))

        fs.remove_file(tmp)
        fs.remove_file(bfile)
        vim.fn.delete(bundle_dir, 'rf')
      end
    )

    it('defers source-map parsing until an error and maps pact.render and cached disk chunks automatically', function()
      local pact = require('ui.pact')
      loader.clear_cache()

      local bundle, berr = loader.load_bundle({ reload = true })
      assert.is_nil(berr)
      assert.is_true(bundle.__bundle)
      eq(nil, next(loader._source_maps))

      loader._bundles = {}
      local cached_bundle, cerr = loader.load_bundle()
      assert.is_nil(cerr)
      assert.is_true(cached_bundle.__bundle)
      eq(nil, next(loader._source_maps))

      local _, render_err = pact.render('transcript_winbar', 'WinbarStatus', {
        props = { status = nil },
      })
      assert.is_truthy(render_err)
      assert.is_truthy(render_err:find('pact[', 1, true))
      assert.is_truthy(render_err:find('transcript_winbar.pact:', 1, true))
      assert.is_truthy(render_err:find('stack traceback:', 1, true))
      assert.is_true(next(loader._source_maps) ~= nil)

      loader.clear_cache()
      eq(nil, next(loader._source_maps))
      eq(nil, next(loader._chunk_sources))
    end)

    it('normalizes cyclic imports and invalidates cache when transitive imports are missing or corrupt', function()
      local dir = fs.tmpname() .. '_import_cache'
      vim.fn.mkdir(dir, 'p')
      local dep = fs.joinpath(dir, 'dep.pact')
      local main_file = fs.joinpath(dir, 'main.pact')

      fs.write_file(dep, {
        'use { Main } from "./main.pact"',
        'export component Dep() {',
        '  <svg><text>v1</text></svg>',
        '}',
      })
      fs.write_file(main_file, {
        'use { Dep } from "./dep.pact"',
        'export view Main() {',
        '  <svg><Dep /></svg>',
        '}',
      })

      local deps = loader._collect_imports(main_file)
      eq(2, #deps)

      local cache_path = fs.cache_path('pact', 'nvim:' .. main_file) .. '.lua'
      fs.write_private(cache_path, 'return { broken = ')
      assert.is_true(loader._is_cache_fresh(cache_path, main_file, dir))

      fs.remove_file(dep)
      assert.is_false(loader._is_cache_fresh(cache_path, main_file, dir))

      fs.write_file(dep, {
        'model DepModel {',
        '  label: Text',
        '}',
      })
      fs.write_file(main_file, {
        'use { DepModel } from "./dep.pact"',
        'export view Main(item: DepModel) {',
        '  <svg><text>{item.label}</text></svg>',
        '}',
      })
      fs.write_private(cache_path, 'return { invalid_syntax = ')
      loader.clear_cache()
      local mod, err = loader.load('main', { dir = dir, no_bundle = true })
      assert.is_nil(err)
      eq({ 'rebuilt' }, mod.Main.project({ item = { label = 'rebuilt' } }).lines)

      fs.remove_file(cache_path)
      fs.remove_file(main_file)
      fs.remove_file(dep)
      vim.fn.delete(dir, 'rf')
    end)
  end)
end)
