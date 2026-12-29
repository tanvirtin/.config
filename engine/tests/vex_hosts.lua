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

function runner.run()
  for _, target in ipairs({ 'ljbc', 'nvim' }) do
    local ok, err = pcall(runner.compile, target, { 'pure', 'pure' })
    assert(not ok and tostring(err):find('duplicate bundle module \'pure\'', 1, true), tostring(err))
    assert(runner.load(runner.compile(target, { 'pure' })).pure.answer() == 42)
    local standalone = runner.load(runner.compile(target, { 'alpha' }, true))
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
