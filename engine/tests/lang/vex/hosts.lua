local compiler, dir, mode = arg[1], arg[2], arg[3]
if mode == 'off' then
  jit.off()
else
  jit.on()
end
assert(jit.status() == (mode == 'on'))
local runner = {}
local api = vim.api
local tmp = vim.fn.tempname()
package.loaded.vex_alpha = {
  read_tag = function()
    return 'alpha'
  end,
}
package.loaded.vex_beta = {
  read_tag = function()
    return 'beta'
  end,
}

function runner.compile(target, names, standalone)
  local args = { compiler, '--emit', target, '-o', tmp }
  if not standalone then args[#args + 1] = '--bundle' end
  for _, name in ipairs(names) do
    args[#args + 1] = dir .. '/' .. name .. '.vex'
  end
  local result = vim.system(args):wait(10000)
  assert(result.code == 0, result.stderr)
  local f = assert(io.open(tmp, 'rb'))
  local bytes = f:read('*a')
  f:close()
  if target == 'ljbc' then
    assert(not bytes:find('local _RT =', 1, true), 'embedded core source')
    assert(not bytes:find('local _hl_cache =', 1, true), 'embedded view source')
  end
  return assert(load(bytes, '@' .. tmp, target == 'ljbc' and 'b' or 't'))
end

function runner.load(chunk)
  local original, original_string = load, loadstring
  local calls = 0
  _G.load = function()
    calls = calls + 1
    error('nested runtime compilation')
  end
  _G.loadstring = _G.load
  local ok, bundle = pcall(chunk)
  _G.load, _G.loadstring = original, original_string
  assert(ok, bundle)
  assert(calls == 0, 'unexpected nested load')
  return bundle
end

function runner.lifecycle(first, second)
  local original = vim.o.statusline
  local windows = #api.nvim_list_wins()
  local a = first.TestBar.activate()
  local b = second.TestBar.activate()
  a.deactivate()
  first.TestBar.deactivate()
  assert(not first.Counter._mounted and second.Counter._mounted)
  assert(api.nvim_eval_statusline(vim.o.statusline, {}).str:find(' 0', 1, true))
  b.deactivate()
  b.deactivate()
  assert(vim.o.statusline == original and not second.Counter._mounted)
  assert(not _G.__VEX_STATUSLINES.TestBar and not _G.__VEX_STATUSLINE_OWNERS.TestBar)
  assert(not pcall(api.nvim_get_autocmds, { group = 'VexStatusline_TestBar' }))
  local old = first.TestBoard.activate()
  local window = first.TestBoard.open()
  local current = second.TestBoard.activate()
  assert(not window.mounted and not api.nvim_win_is_valid(window.win))
  assert(not api.nvim_buf_is_valid(window.buf) and not first.Counter._mounted)
  old.deactivate()
  assert(vim.fn.exists(':VexTestBoard') == 2 and vim.fn.maparg('<F8>', 'n') ~= '')
  vim.cmd('VexTestBoard')
  assert(second.Counter._mounted and #api.nvim_list_wins() == windows + 1)
  old.deactivate()
  assert(#api.nvim_list_wins() == windows + 1)
  current.deactivate()
  current.deactivate()
  vim.wait(5)
  assert(not second.Counter._mounted and #api.nvim_list_wins() == windows)
  assert(not _G.__VEX_POPUP_OWNERS.TestBoard)
  assert(vim.fn.exists(':VexTestBoard') == 0 and vim.fn.maparg('<F8>', 'n') == '')
end

function runner.paint(module)
  local store = module.Paint
  store.replace({ 'a', 'b', '界' })
  local h = module.PaintPanel.open()
  local ns = api.nvim_get_namespaces().VexView_PaintPanel
  local function marks()
    return api.nvim_buf_get_extmarks(h.buf, ns, 0, -1, { details = true })
  end
  assert(api.nvim_buf_line_count(h.buf) == 3)
  local initial = marks()
  assert(#initial == 3 and initial[3][4].end_col == 3)
  local batches = 0
  local stop = store.subscribe(function(changed)
    assert(changed.unrelated)
    batches = batches + 1
  end)
  local before, rows_before = h.render_count, store.rows
  store.ignore()
  assert(store.unrelated == 1 and h.render_count == before and batches == 1)
  assert(not pcall(store.reject, 100))
  assert(store.rows == rows_before and store.unrelated == 1 and batches == 1)
  stop()
  store.toggle()
  assert(h.render_count == before + 1 and store.selected)
  local styled = marks()
  assert(#styled == 3 and styled[2][4].hl_group == 'ErrorMsg')
  assert(styled[1][1] == initial[1][1] and styled[3][1] == initial[3][1])
  store.replace({ 'a', 'added', 'b', '界' })
  local inserted = marks()
  assert(#inserted == 4 and inserted[3][1] == styled[2][1] and inserted[3][2] == 2)
  store.replace({ 'a', '界' })
  local removed = marks()
  assert(#removed == 2 and removed[2][1] == initial[3][1] and removed[2][2] == 1)
  local rows = {}
  for i = 1, 200 do
    rows[i] = 'row ' .. i
  end
  store.replace(rows)
  assert(#marks() == 200)
  for i = 201, 5000 do
    rows[i] = 'row ' .. i
  end
  store.replace(rows)
  assert(#marks() == 0 and h.viewport)
  local original = api.nvim_buf_set_extmark
  local painted = {}
  api.nvim_buf_set_extmark = function(buf, namespace, row, col, opts)
    if buf == h.buf and opts.ephemeral then painted[row] = true end
    return original(buf, namespace, row, col, opts)
  end
  api.nvim_win_set_cursor(h.win, { 4500, 0 })
  vim.cmd('redraw!')
  api.nvim_buf_set_extmark = original
  assert(
    painted[4499] and not painted[0] and vim.tbl_count(painted) <= api.nvim_win_get_height(h.win) + 1,
    'viewport marks ' .. vim.tbl_count(painted)
  )
  store.replace({ 'a', 'b' })
  assert(not h.viewport and #marks() == 2 and not _G.__VEX_VIEWPORTS)
  store.replace(rows)
  h.close()
  assert(not _G.__VEX_VIEWPORTS)
end

function runner.run()
  for _, target in ipairs({ 'ljbc', 'nvim' }) do
    local ok, err = pcall(runner.compile, target, { 'pure', 'pure' })
    assert(not ok and tostring(err):find('duplicate bundle module \'pure\'', 1, true), tostring(err))
    assert(runner.load(runner.compile(target, { 'pure' })).pure.answer() == 42)
    local standalone = runner.load(runner.compile(target, { 'alpha' }, true))
    runner.paint(runner.load(runner.compile(target, { 'paint' }, true)))
    assert(standalone.tag() == 'alpha')
    runner.lifecycle(standalone, runner.load(runner.compile(target, { 'alpha' }, true)))
    local store = runner.load(runner.compile(target, { 'beta', 'pure' }))
    assert(store.beta.tag() == 'beta')
    for _, order in ipairs({ { 'alpha', 'beta', 'pure' }, { 'pure', 'beta', 'alpha' } }) do
      local chunk = runner.compile(target, order)
      local first = runner.load(chunk)
      local second = runner.load(chunk)
      assert(#first.__vex_hosts == 2)
      assert(first.__vex_hosts[1] == first.alpha.TestBar)
      assert(first.__vex_hosts[2] == first.alpha.TestBoard)
      assert(first.alpha.tag() == 'alpha' and first.beta.tag() == 'beta')
      first.alpha.Counter.increment()
      assert(first.alpha.Counter.total == 1 and first.beta.Counter.total == 10)
      assert(second.alpha.Counter.total == 0 and second.pure.answer() == 42)
      runner.lifecycle(first.alpha, second.alpha)
    end
  end
end

local ok, err = xpcall(runner.run, debug.traceback)
vim.fn.delete(tmp)
assert(ok, err)
print('Vex bundle isolation and lifecycle passed (JIT ' .. mode .. ')')
