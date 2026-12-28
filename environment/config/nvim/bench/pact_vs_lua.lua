local fs = require('core.system.fs')
local loader = require('ui.pact.loader')

local bench = {}

bench.LUA_STATUSLINE_SOURCE = [[
local M = {}
local augroup_name = 'BenchLuaStatusline'
local owner_token = nil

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

function bench._measure_statusline(iterations)
  local pact_path = fs.joinpath(loader.resolve_dir(), 'statusline_plugin.pact')
  local pact_src = table.concat(vim.fn.readfile(pact_path), '\n')
  local pact_loc = bench._count_lines(pact_src)
  local lua_loc = bench._count_lines(bench.LUA_STATUSLINE_SOURCE)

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
  pact_mod.activate()
  local pact_warm_act_ms = bench._now_ms() - t1

  local t2 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local pact_burst_ms = bench._now_ms() - t2
  pact_mod.deactivate()

  local t3 = bench._now_ms()
  local lua_mod = assert(load(bench.LUA_STATUSLINE_SOURCE, '@bench_lua_stl.lua'))()
  lua_mod.activate()
  local lua_act_ms = bench._now_ms() - t3

  local t4 = bench._now_ms()
  for i = 1, iterations do
    vim.bo[buf].modified = (i % 2 == 0)
    vim.api.nvim_eval_statusline(vim.o.statusline, { winid = win })
  end
  local lua_burst_ms = bench._now_ms() - t4
  lua_mod.deactivate()

  local tmp_bad = fs.tmpname() .. '.pact'
  fs.write_file(tmp_bad, {
    'statusline BadStl {',
    '  <svg><text>{editor.buffer.modifed}</text></svg>',
    '}',
  })
  local t5 = bench._now_ms()
  local _, diag_err = loader.compile_source(tmp_bad, { target = 'nvim' })
  local diag_ms = bench._now_ms() - t5
  fs.remove_file(tmp_bad)

  vim.api.nvim_buf_delete(buf, { force = true })

  return {
    pact_loc = pact_loc,
    lua_loc = lua_loc,
    gen_bytes = #gen_lua,
    compile_ms = compile_ms,
    pact_cold_ms = compile_ms + pact_warm_act_ms,
    pact_warm_act_ms = pact_warm_act_ms,
    lua_act_ms = lua_act_ms,
    pact_burst_ms = pact_burst_ms,
    pact_per_update_us = (pact_burst_ms / iterations) * 1000,
    lua_burst_ms = lua_burst_ms,
    lua_per_update_us = (lua_burst_ms / iterations) * 1000,
    diag_ms = diag_ms,
    diag_msg = diag_err or '',
  }
end

function bench._measure_popup(iterations)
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
  pact_mod.activate()
  local pact_warm_act_ms = bench._now_ms() - t1

  local handle = pact_mod.DiagnosticsPopup.open()
  local t2 = bench._now_ms()
  for _ = 1, iterations do
    handle:render()
  end
  local pact_burst_ms = bench._now_ms() - t2
  pact_mod.deactivate()

  local t3 = bench._now_ms()
  local lua_mod = assert(load(bench.LUA_POPUP_SOURCE, '@bench_lua_popup.lua'))()
  lua_mod.activate()
  local lua_act_ms = bench._now_ms() - t3

  local lua_handle = lua_mod.open()
  local t4 = bench._now_ms()
  for _ = 1, iterations do
    lua_handle.render()
  end
  local lua_burst_ms = bench._now_ms() - t4
  lua_mod.deactivate()

  vim.diagnostic.reset(ns, buf)
  vim.api.nvim_buf_delete(buf, { force = true })

  return {
    pact_loc = pact_loc,
    lua_loc = lua_loc,
    gen_bytes = #gen_lua,
    compile_ms = compile_ms,
    pact_cold_ms = compile_ms + pact_warm_act_ms,
    pact_warm_act_ms = pact_warm_act_ms,
    lua_act_ms = lua_act_ms,
    pact_burst_ms = pact_burst_ms,
    pact_per_update_us = (pact_burst_ms / iterations) * 1000,
    lua_burst_ms = lua_burst_ms,
    lua_per_update_us = (lua_burst_ms / iterations) * 1000,
  }
end

function bench.run()
  local iterations = 500
  local stl = bench._measure_statusline(iterations)
  local pop = bench._measure_popup(iterations)

  print('=== Pact vs Handwritten Lua (500-update burst, same Neovim build) ===')
  print(
    string.format(
      'Statusline:  Pact %d LOC vs Lua %d LOC (%.1fx less code) | gen %d B',
      stl.pact_loc,
      stl.lua_loc,
      stl.lua_loc / stl.pact_loc,
      stl.gen_bytes
    )
  )
  print(
    string.format(
      '  activate:  Pact cold %.2f ms (compile %.2f + load %.2f) vs Lua %.2f ms',
      stl.pact_cold_ms,
      stl.compile_ms,
      stl.pact_warm_act_ms,
      stl.lua_act_ms
    )
  )
  print(
    string.format(
      '  500 runs:  Pact %.2f ms (%.1f us/render) vs Lua %.2f ms (%.1f us/render)',
      stl.pact_burst_ms,
      stl.pact_per_update_us,
      stl.lua_burst_ms,
      stl.lua_per_update_us
    )
  )
  print(string.format('  typo diag: %.2f ms -> %s', stl.diag_ms, stl.diag_msg))
  print(
    string.format(
      'DiagPopup:   Pact %d LOC vs Lua %d LOC (%.1fx less code) | gen %d B',
      pop.pact_loc,
      pop.lua_loc,
      pop.lua_loc / pop.pact_loc,
      pop.gen_bytes
    )
  )
  print(
    string.format(
      '  activate:  Pact cold %.2f ms (compile %.2f + load %.2f) vs Lua %.2f ms',
      pop.pact_cold_ms,
      pop.compile_ms,
      pop.pact_warm_act_ms,
      pop.lua_act_ms
    )
  )
  print(
    string.format(
      '  500 runs:  Pact %.2f ms (%.1f us/render) vs Lua %.2f ms (%.1f us/render)',
      pop.pact_burst_ms,
      pop.pact_per_update_us,
      pop.lua_burst_ms,
      pop.lua_per_update_us
    )
  )
end

bench.run()
