local fs = require('core.system.fs')
local loader = require('ui.pact.loader')

local bench = {}

bench.LUA_STATUSLINE_SOURCE = [[
local M = {}
local augroup_name = 'BenchLuaStatusline'
local owner_token = nil
M.callbacks = 0

local function escape_stl(text)
  return (tostring(text or ''):gsub('%%', '%%%%'))
end

function M.render()
  local win = vim.g.statusline_winid
  if not win or win == 0 or not vim.api.nvim_win_is_valid(win) then
    win = vim.api.nvim_get_current_win()
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local path = vim.api.nvim_buf_get_name(buf)
  local name = path ~= '' and vim.fn.fnamemodify(path, ':t') or '[No Name]'
  local modified = vim.bo[buf].modified == true
  local ok, pos = pcall(vim.api.nvim_win_get_cursor, win)
  local line = ok and pos[1] or 1
  local col = ok and (pos[2] + 1) or 1
  local out = { '%#UiTitle#' .. escape_stl(name) .. '%*' }
  if modified then out[#out + 1] = '%#UiWarn# [+]%*' end
  out[#out + 1] = '%#UiMuted# ' .. line .. ':' .. col .. '%*'
  return table.concat(out)
end

function M.activate()
  M.callbacks = 0
  owner_token = {}
  _G.__BENCH_LUA_STL_OWNER = owner_token
  _G.__BENCH_LUA_STL_RENDER = M.render
  local expr = '%!v:lua.__BENCH_LUA_STL_RENDER()'
  if _G.__BENCH_LUA_STL_PREV == nil and vim.o.statusline ~= expr then
    _G.__BENCH_LUA_STL_PREV = vim.o.statusline
  end
  local grp = vim.api.nvim_create_augroup(augroup_name, { clear = true })
  vim.api.nvim_create_autocmd(
    { 'BufEnter', 'WinEnter', 'BufFilePost', 'OptionSet', 'BufWritePost', 'TextChanged', 'TextChangedI', 'CursorMoved', 'CursorMovedI' },
    {
      group = grp,
      callback = function()
        M.callbacks = M.callbacks + 1
        pcall(vim.cmd, 'redrawstatus')
      end,
    }
  )
  vim.o.statusline = expr
  pcall(vim.cmd, 'redrawstatus')
  return M
end

function M.deactivate()
  if not owner_token or _G.__BENCH_LUA_STL_OWNER ~= owner_token then return M end
  _G.__BENCH_LUA_STL_OWNER = nil
  owner_token = nil
  pcall(vim.api.nvim_create_augroup, augroup_name, { clear = true })
  _G.__BENCH_LUA_STL_RENDER = nil
  if vim.o.statusline == '%!v:lua.__BENCH_LUA_STL_RENDER()' then
    vim.o.statusline = _G.__BENCH_LUA_STL_PREV or ''
    _G.__BENCH_LUA_STL_PREV = nil
  end
  pcall(vim.cmd, 'redrawstatus')
  return M
end

return M
]]

bench.LUA_STATUSLINE_MATCHED_SOURCE = [[
local M = {}
local augroup_name = 'BenchLuaStatuslineMatched'
local owner_token = nil
local redraw_pending = false
M.callbacks = 0
M.redraws = 0

local function escape_stl(text)
  return (tostring(text or ''):gsub('%%', '%%%%'))
end

function M.render()
  local win = vim.g.statusline_winid
  if not win or win == 0 or not vim.api.nvim_win_is_valid(win) then
    win = vim.api.nvim_get_current_win()
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local path = vim.api.nvim_buf_get_name(buf)
  local name = path ~= '' and vim.fn.fnamemodify(path, ':t') or '[No Name]'
  local modified = vim.bo[buf].modified == true
  local ok, pos = pcall(vim.api.nvim_win_get_cursor, win)
  local line = ok and pos[1] or 1
  local col = ok and (pos[2] + 1) or 1
  local out = { '%#UiTitle#' .. escape_stl(name) .. '%*' }
  if modified then out[#out + 1] = '%#UiWarn# [+]%*' end
  out[#out + 1] = '%#UiMuted# ' .. line .. ':' .. col .. '%*'
  return table.concat(out)
end

function M.activate()
  M.callbacks = 0
  M.redraws = 0
  redraw_pending = false
  owner_token = {}
  _G.__BENCH_LUA_STLM_OWNER = owner_token
  _G.__BENCH_LUA_STLM_RENDER = M.render
  local expr = '%!v:lua.__BENCH_LUA_STLM_RENDER()'
  if _G.__BENCH_LUA_STLM_PREV == nil and vim.o.statusline ~= expr then
    _G.__BENCH_LUA_STLM_PREV = vim.o.statusline
  end
  local grp = vim.api.nvim_create_augroup(augroup_name, { clear = true })
  local function schedule_redraw()
    M.callbacks = M.callbacks + 1
    if redraw_pending or vim.o.statusline ~= expr then return end
    redraw_pending = true
    vim.schedule(function()
      redraw_pending = false
      if owner_token and _G.__BENCH_LUA_STLM_OWNER == owner_token and vim.o.statusline == expr then
        M.redraws = M.redraws + 1
        pcall(vim.cmd, 'redrawstatus')
      end
    end)
  end
  vim.api.nvim_create_autocmd({ 'BufEnter', 'WinEnter', 'BufFilePost', 'BufWritePost' }, {
    group = grp,
    callback = schedule_redraw,
  })
  vim.api.nvim_create_autocmd('OptionSet', {
    group = grp,
    pattern = 'modified',
    callback = schedule_redraw,
  })
  vim.o.statusline = expr
  pcall(vim.cmd, 'redrawstatus')
  return M
end

function M.deactivate()
  if not owner_token or _G.__BENCH_LUA_STLM_OWNER ~= owner_token then return M end
  _G.__BENCH_LUA_STLM_OWNER = nil
  owner_token = nil
  redraw_pending = false
  pcall(vim.api.nvim_create_augroup, augroup_name, { clear = true })
  _G.__BENCH_LUA_STLM_RENDER = nil
  if vim.o.statusline == '%!v:lua.__BENCH_LUA_STLM_RENDER()' then
    vim.o.statusline = _G.__BENCH_LUA_STLM_PREV or ''
    _G.__BENCH_LUA_STLM_PREV = nil
  end
  pcall(vim.cmd, 'redrawstatus')
  return M
end

return M
]]

bench.LUA_POPUP_SOURCE = [[
local M = {}
local SEV = { 'error', 'warn', 'info', 'hint' }
local live_group = 'BenchLuaDiagPopupLive'
local owner_token = nil
local active = nil

local function close_popup()
  if owner_token and _G.__BENCH_LUA_POPUP_OWNER == owner_token then
    pcall(vim.api.nvim_create_augroup, live_group, { clear = true })
  end
  local cur = active
  active = nil
  if cur then
    if cur.win and vim.api.nvim_win_is_valid(cur.win) then pcall(vim.api.nvim_win_close, cur.win, true) end
    if cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then pcall(vim.api.nvim_buf_delete, cur.buf, { force = true }) end
  end
end

function M.open()
  close_popup()
  local src_win = vim.api.nvim_get_current_win()
  local src_buf = vim.api.nvim_win_get_buf(src_win)
  local buf = vim.api.nvim_create_buf(false, true)
  local ns = vim.api.nvim_create_namespace('bench.lua.diag')
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  local items = {}

  local function render()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local raw = vim.api.nvim_buf_is_valid(src_buf) and (vim.diagnostic.get(src_buf) or {}) or {}
    local lines = {}
    items = {}
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    if #raw == 0 then
      lines[1] = 'No diagnostics in current buffer'
    else
      for idx, d in ipairs(raw) do
        local lnum = (d.lnum or 0) + 1
        local col = (d.col or 0) + 1
        local sev = SEV[d.severity] or 'info'
        local msg = tostring(d.message or ''):gsub('[\r\n]+', ' ')
        items[idx] = { bufnr = d.bufnr or src_buf, line = lnum, col = col }
        lines[idx] = string.format('%d:%d %s %s', lnum, col, sev, msg)
      end
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    for idx, d in ipairs(raw) do
      local sev = SEV[d.severity] or 'info'
      local prefix = string.format('%d:%d ', (d.lnum or 0) + 1, (d.col or 0) + 1)
      vim.api.nvim_buf_set_extmark(buf, ns, idx - 1, 0, { end_col = #prefix, hl_group = 'UiMuted' })
      vim.api.nvim_buf_set_extmark(buf, ns, idx - 1, #prefix, {
        end_col = #prefix + #sev + 1,
        hl_group = sev == 'error' and 'UiError' or 'UiWarn',
      })
    end
  end

  render()
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = 4,
    col = 8,
    width = 64,
    height = math.min(20, math.max(1, #vim.api.nvim_buf_get_lines(buf, 0, -1, false))),
    style = 'minimal',
    border = 'rounded',
    title = 'Diagnostics',
  })
  vim.wo[win].cursorline = true
  active = { buf = buf, win = win, render = render }

  vim.keymap.set('n', '<CR>', function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local target = items[row]
    if not target then return end
    close_popup()
    if vim.api.nvim_win_is_valid(src_win) then vim.api.nvim_set_current_win(src_win) end
    if vim.api.nvim_buf_is_valid(target.bufnr) then vim.api.nvim_win_set_buf(0, target.bufnr) end
    local total = math.max(1, vim.api.nvim_buf_line_count(0))
    vim.api.nvim_win_set_cursor(0, { math.max(1, math.min(target.line, total)), math.max(0, target.col - 1) })
  end, { buffer = buf, silent = true })
  vim.keymap.set('n', 'q', close_popup, { buffer = buf, silent = true })
  vim.keymap.set('n', '<Esc>', close_popup, { buffer = buf, silent = true })

  local grp = vim.api.nvim_create_augroup(live_group, { clear = true })
  vim.api.nvim_create_autocmd({ 'DiagnosticChanged', 'BufEnter' }, {
    group = grp,
    callback = function()
      if active then active.render() end
    end,
  })
  return active
end

function M.activate()
  owner_token = {}
  _G.__BENCH_LUA_POPUP_OWNER = owner_token
  vim.keymap.set('n', '<leader>xd', M.open, { silent = true, desc = 'Diagnostics' })
  vim.api.nvim_create_user_command('BenchLuaDiagnostics', M.open, { force = true })
  return M
end

function M.deactivate()
  if not owner_token or _G.__BENCH_LUA_POPUP_OWNER ~= owner_token then return M end
  _G.__BENCH_LUA_POPUP_OWNER = nil
  owner_token = nil
  close_popup()
  pcall(vim.keymap.del, 'n', '<leader>xd')
  pcall(vim.api.nvim_del_user_command, 'BenchLuaDiagnostics')
  return M
end

return M
]]

function bench._count_lines(text)
  local count = 0
  for _ in text:gmatch('[^\n]+') do
    count = count + 1
  end
  return count
end

function bench._now_ms()
  return vim.uv.hrtime() / 1e6
end

function bench._summarize(samples)
  local sorted = {}
  for i, v in ipairs(samples) do
    sorted[i] = v
  end
  table.sort(sorted)
  local n = #sorted
  local mid = math.floor((n + 1) / 2)
  local median = n % 2 == 1 and sorted[mid] or ((sorted[mid] + sorted[mid + 1]) / 2)
  local p95_idx = math.max(1, math.min(n, math.ceil(n * 0.95)))
  return { median = median, p95 = sorted[p95_idx] }
end

function bench._measure_statusline_once(iterations)
  local pact_path = fs.joinpath(loader.resolve_dir(), 'statusline_plugin.pact')
  local pact_src = table.concat(vim.fn.readfile(pact_path), '\n')
  local pact_loc = bench._count_lines(pact_src)
  local lua_loc = bench._count_lines(bench.LUA_STATUSLINE_SOURCE)
  local lua_matched_loc = bench._count_lines(bench.LUA_STATUSLINE_MATCHED_SOURCE)

  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, '/tmp/bench_pact_stl.lua')
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local a = 1', 'local b = 2', 'local c = 3' })
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { 2, 4 })
  local win = vim.api.nvim_get_current_win()

  local t0 = bench._now_ms()
  local gen_lua, comp_err = loader.compile_source(pact_path, { target = 'nvim' })
  if not gen_lua then error(comp_err) end
  local compile_ms = bench._now_ms() - t0

  local t1 = bench._now_ms()
  local pact_mod = assert(load(gen_lua, '@' .. pact_path))()
  local pact_load_ms = bench._now_ms() - t1

  local t2 = bench._now_ms()
  pact_mod.activate()
  local pact_act_ms = bench._now_ms() - t2

  local pact_autocmds = #vim.api.nvim_get_autocmds({ group = 'PactStatusline_Statusline' })
  local t3 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local pact_burst_ms = bench._now_ms() - t3
  pact_mod.deactivate()

  local t4 = bench._now_ms()
  local lua_mod = assert(load(bench.LUA_STATUSLINE_SOURCE, '@bench_lua_stl.lua'))()
  local lua_load_ms = bench._now_ms() - t4

  local t5 = bench._now_ms()
  lua_mod.activate()
  local lua_act_ms = bench._now_ms() - t5

  local t6 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local lua_burst_ms = bench._now_ms() - t6
  local lua_callbacks = lua_mod.callbacks
  lua_mod.deactivate()

  local t7 = bench._now_ms()
  local matched_mod = assert(load(bench.LUA_STATUSLINE_MATCHED_SOURCE, '@bench_lua_stlm.lua'))()
  local matched_load_ms = bench._now_ms() - t7

  local t8 = bench._now_ms()
  matched_mod.activate()
  local matched_act_ms = bench._now_ms() - t8

  local t9 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local matched_burst_ms = bench._now_ms() - t9
  local matched_callbacks = matched_mod.callbacks
  matched_mod.deactivate()

  local tmp_bad = fs.tmpname() .. '.pact'
  fs.write_file(tmp_bad, {
    'statusline BadStl {',
    '  <svg><text>{editor.buffer.modifed}</text></svg>',
    '}',
  })
  local t10 = bench._now_ms()
  local _, diag_err = loader.compile_source(tmp_bad, { target = 'nvim' })
  local diag_ms = bench._now_ms() - t10
  fs.remove_file(tmp_bad)

  vim.api.nvim_buf_delete(buf, { force = true })

  return {
    pact_loc = pact_loc,
    lua_loc = lua_loc,
    lua_matched_loc = lua_matched_loc,
    gen_bytes = #gen_lua,
    compile_ms = compile_ms,
    pact_load_ms = pact_load_ms,
    pact_act_ms = pact_act_ms,
    pact_autocmds = pact_autocmds,
    pact_burst_ms = pact_burst_ms,
    lua_load_ms = lua_load_ms,
    lua_act_ms = lua_act_ms,
    lua_burst_ms = lua_burst_ms,
    lua_callbacks = lua_callbacks,
    matched_load_ms = matched_load_ms,
    matched_act_ms = matched_act_ms,
    matched_burst_ms = matched_burst_ms,
    matched_callbacks = matched_callbacks,
    diag_ms = diag_ms,
    diag_msg = diag_err or '',
  }
end

function bench._measure_popup_once(iterations)
  local pact_path = fs.joinpath(loader.resolve_dir(), 'diagnostics_popup.pact')
  local pact_src = table.concat(vim.fn.readfile(pact_path), '\n')
  local pact_loc = bench._count_lines(pact_src)
  local lua_loc = bench._count_lines(bench.LUA_POPUP_SOURCE)

  local ns = vim.api.nvim_create_namespace('bench.pact.popup')
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'a', 'b', 'c', 'd' })
  vim.api.nvim_set_current_buf(buf)
  vim.diagnostic.set(ns, buf, {
    { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = 'missing semicolon' },
    { lnum = 2, col = 0, severity = vim.diagnostic.severity.WARN, message = 'unused local' },
  })

  local t0 = bench._now_ms()
  local gen_lua, comp_err = loader.compile_source(pact_path, { target = 'nvim' })
  if not gen_lua then error(comp_err) end
  local compile_ms = bench._now_ms() - t0

  local t1 = bench._now_ms()
  local pact_mod = assert(load(gen_lua, '@' .. pact_path))()
  local pact_load_ms = bench._now_ms() - t1

  local t2 = bench._now_ms()
  pact_mod.activate()
  local pact_act_ms = bench._now_ms() - t2

  local handle = pact_mod.DiagnosticsPopup.open()
  local t3 = bench._now_ms()
  for _ = 1, iterations do
    handle:render()
  end
  local pact_burst_ms = bench._now_ms() - t3
  pact_mod.deactivate()

  local t4 = bench._now_ms()
  local lua_mod = assert(load(bench.LUA_POPUP_SOURCE, '@bench_lua_popup.lua'))()
  local lua_load_ms = bench._now_ms() - t4

  local t5 = bench._now_ms()
  lua_mod.activate()
  local lua_act_ms = bench._now_ms() - t5

  local lua_handle = lua_mod.open()
  local t6 = bench._now_ms()
  for _ = 1, iterations do
    lua_handle.render()
  end
  local lua_burst_ms = bench._now_ms() - t6
  lua_mod.deactivate()

  vim.diagnostic.reset(ns, buf)
  vim.api.nvim_buf_delete(buf, { force = true })

  return {
    pact_loc = pact_loc,
    lua_loc = lua_loc,
    gen_bytes = #gen_lua,
    compile_ms = compile_ms,
    pact_load_ms = pact_load_ms,
    pact_act_ms = pact_act_ms,
    pact_burst_ms = pact_burst_ms,
    lua_load_ms = lua_load_ms,
    lua_act_ms = lua_act_ms,
    lua_burst_ms = lua_burst_ms,
  }
end

function bench._measure_combined_once(iterations)
  local pact_dir = loader.resolve_dir()
  local files = fs.glob(fs.joinpath(pact_dir, '*.pact'))
  table.sort(files)
  local args = { '--bundle' }
  for _, path in ipairs(files) do
    args[#args + 1] = path
  end

  local t0 = bench._now_ms()
  local bundle_lua, comp_err = loader._run_compiler(args)
  if not bundle_lua then error(comp_err) end
  local compile_ms = bench._now_ms() - t0

  local t1 = bench._now_ms()
  local bundle = assert(load(bundle_lua, '@bench_bundle.lua'))()
  local load_ms = bench._now_ms() - t1

  local ns = vim.api.nvim_create_namespace('bench.pact.combined')
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, '/tmp/bench_pact_combined.lua')
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'a', 'b', 'c', 'd' })
  vim.api.nvim_set_current_buf(buf)
  local win = vim.api.nvim_get_current_win()
  vim.diagnostic.set(ns, buf, {
    { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = 'missing semicolon' },
    { lnum = 2, col = 0, severity = vim.diagnostic.severity.WARN, message = 'unused local' },
  })

  local stl_mod = bundle.load('statusline_plugin')
  local pop_mod = bundle.load('diagnostics_popup')

  local t2 = bench._now_ms()
  stl_mod.activate()
  pop_mod.activate()
  local act_ms = bench._now_ms() - t2

  local handle = pop_mod.DiagnosticsPopup.open()
  local t3 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local stl_burst_ms = bench._now_ms() - t3

  local t4 = bench._now_ms()
  for _ = 1, iterations do
    handle:render()
  end
  local pop_burst_ms = bench._now_ms() - t4

  stl_mod.deactivate()
  pop_mod.deactivate()
  vim.diagnostic.reset(ns, buf)
  vim.api.nvim_buf_delete(buf, { force = true })

  return {
    bundle_files = #files,
    gen_bytes = #bundle_lua,
    compile_ms = compile_ms,
    load_ms = load_ms,
    act_ms = act_ms,
    stl_burst_ms = stl_burst_ms,
    pop_burst_ms = pop_burst_ms,
  }
end

function bench._measure_loader_once()
  local pact_dir = loader.resolve_dir()
  loader.clear_cache()
  assert(loader.load_bundle({ dir = pact_dir, reload = true }))
  loader.clear_cache()
  local t0 = bench._now_ms()
  assert(loader.load_bundle({ dir = pact_dir }))
  local bundle_cached_ms = bench._now_ms() - t0

  loader.clear_cache()
  assert(loader.load('statusline_plugin', { dir = pact_dir, no_bundle = true, reload = true }))
  loader.clear_cache()
  local t1 = bench._now_ms()
  assert(loader.load('statusline_plugin', { dir = pact_dir, no_bundle = true }))
  local standalone_cached_ms = bench._now_ms() - t1

  return {
    bundle_cached_ms = bundle_cached_ms,
    standalone_cached_ms = standalone_cached_ms,
  }
end

function bench._collect_metric(runs, field)
  local values = {}
  for i, run in ipairs(runs) do
    values[i] = run[field]
  end
  return bench._summarize(values)
end

function bench.run()
  local iterations = tonumber(vim.env.PACT_BENCH_ITERS) or 500
  local run_count = tonumber(vim.env.PACT_BENCH_RUNS) or 5
  local v = vim.version()
  local nvim_ver = string.format('NVIM v%d.%d.%d-%s', v.major, v.minor, v.patch, v.prerelease and 'dev' or 'rel')
  local jit_ver = _G.jit and _G.jit.version or _VERSION

  local stl_runs, pop_runs, comb_runs, loader_runs = {}, {}, {}, {}
  for i = 1, run_count do
    stl_runs[i] = bench._measure_statusline_once(iterations)
    pop_runs[i] = bench._measure_popup_once(iterations)
    comb_runs[i] = bench._measure_combined_once(iterations)
    loader_runs[i] = bench._measure_loader_once()
  end

  local stl_last = stl_runs[run_count]
  local pop_last = pop_runs[run_count]
  local comb_last = comb_runs[run_count]

  local stl_compile = bench._collect_metric(stl_runs, 'compile_ms')
  local stl_load = bench._collect_metric(stl_runs, 'pact_load_ms')
  local stl_act = bench._collect_metric(stl_runs, 'pact_act_ms')
  local stl_burst = bench._collect_metric(stl_runs, 'pact_burst_ms')
  local stl_lua_burst = bench._collect_metric(stl_runs, 'lua_burst_ms')
  local stl_matched_burst = bench._collect_metric(stl_runs, 'matched_burst_ms')
  local stl_diag = bench._collect_metric(stl_runs, 'diag_ms')

  local pop_compile = bench._collect_metric(pop_runs, 'compile_ms')
  local pop_load = bench._collect_metric(pop_runs, 'pact_load_ms')
  local pop_act = bench._collect_metric(pop_runs, 'pact_act_ms')
  local pop_burst = bench._collect_metric(pop_runs, 'pact_burst_ms')
  local pop_lua_burst = bench._collect_metric(pop_runs, 'lua_burst_ms')

  local comb_compile = bench._collect_metric(comb_runs, 'compile_ms')
  local comb_load = bench._collect_metric(comb_runs, 'load_ms')
  local comb_act = bench._collect_metric(comb_runs, 'act_ms')
  local comb_stl_burst = bench._collect_metric(comb_runs, 'stl_burst_ms')
  local comb_pop_burst = bench._collect_metric(comb_runs, 'pop_burst_ms')
  local loader_bundle = bench._collect_metric(loader_runs, 'bundle_cached_ms')
  local loader_standalone = bench._collect_metric(loader_runs, 'standalone_cached_ms')

  print(
    string.format(
      '=== Pact vs Handwritten Lua (%d runs x %d updates | %s | %s) ===',
      run_count,
      iterations,
      nvim_ver,
      jit_ver
    )
  )
  print(
    string.format(
      'Statusline alone: Pact %d LOC vs Lua %d LOC (matched %d LOC) | gen %d B | autocmds %d',
      stl_last.pact_loc,
      stl_last.lua_loc,
      stl_last.lua_matched_loc,
      stl_last.gen_bytes,
      stl_last.pact_autocmds
    )
  )
  print(
    string.format(
      '  compile %.2f ms (p95 %.2f) | load %.2f ms (p95 %.2f) | activate %.2f ms (p95 %.2f)',
      stl_compile.median,
      stl_compile.p95,
      stl_load.median,
      stl_load.p95,
      stl_act.median,
      stl_act.p95
    )
  )
  print(
    string.format(
      '  500 runs: Pact %.2f ms (p95 %.2f, %.1f us/render) | Lua-orig %.2f ms (cb=%d) | Lua-matched %.2f ms (cb=%d)',
      stl_burst.median,
      stl_burst.p95,
      (stl_burst.median / iterations) * 1000,
      stl_lua_burst.median,
      stl_last.lua_callbacks,
      stl_matched_burst.median,
      stl_last.matched_callbacks
    )
  )
  print(string.format('  typo diag: %.2f ms (p95 %.2f) -> %s', stl_diag.median, stl_diag.p95, stl_last.diag_msg))
  print(
    string.format(
      'DiagPopup alone:  Pact %d LOC vs Lua %d LOC | gen %d B',
      pop_last.pact_loc,
      pop_last.lua_loc,
      pop_last.gen_bytes
    )
  )
  print(
    string.format(
      '  compile %.2f ms (p95 %.2f) | load %.2f ms (p95 %.2f) | activate %.2f ms (p95 %.2f)',
      pop_compile.median,
      pop_compile.p95,
      pop_load.median,
      pop_load.p95,
      pop_act.median,
      pop_act.p95
    )
  )
  print(
    string.format(
      '  500 runs: Pact %.2f ms (p95 %.2f, %.1f us/render) | Lua %.2f ms (p95 %.2f, %.1f us/render)',
      pop_burst.median,
      pop_burst.p95,
      (pop_burst.median / iterations) * 1000,
      pop_lua_burst.median,
      pop_lua_burst.p95,
      (pop_lua_burst.median / iterations) * 1000
    )
  )
  print(
    string.format(
      'Combined bundle (%d files, %d B): compile %.2f ms (p95 %.2f) | load %.2f ms (p95 %.2f) | activate %.2f ms (p95 %.2f)',
      comb_last.bundle_files,
      comb_last.gen_bytes,
      comb_compile.median,
      comb_compile.p95,
      comb_load.median,
      comb_load.p95,
      comb_act.median,
      comb_act.p95
    )
  )
  print(
    string.format(
      '  combined 500 runs: Statusline %.2f ms (p95 %.2f, %.1f us/render) | DiagPopup %.2f ms (p95 %.2f, %.1f us/render)',
      comb_stl_burst.median,
      comb_stl_burst.p95,
      (comb_stl_burst.median / iterations) * 1000,
      comb_pop_burst.median,
      comb_pop_burst.p95,
      (comb_pop_burst.median / iterations) * 1000
    )
  )
  print(
    string.format(
      'Loader cached disk load: bundle %.2f ms (p95 %.2f) | standalone %.2f ms (p95 %.2f)',
      loader_bundle.median,
      loader_bundle.p95,
      loader_standalone.median,
      loader_standalone.p95
    )
  )
end

bench.run()
