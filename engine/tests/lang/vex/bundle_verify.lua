local bundle_path = arg[1] or 'editor/dist/vex.ljbc'
local vex_dir = arg[2] or 'editor'
local nvim_dir = arg[3] or 'environment/config/nvim'

local function fail(msg)
  io.stderr:write('FAIL: ' .. tostring(msg) .. '\n')
  os.exit(1)
end

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    fail(string.format('%s: expected %s, got %s', label, vim.inspect(expected), vim.inspect(actual)))
  end
end

local function read_file(path)
  local fh, err = io.open(path, 'rb')
  if not fh then
    fail('cannot open ' .. path .. ': ' .. tostring(err))
  end
  local data = fh:read('*a')
  fh:close()
  return data
end

local bytes = read_file(bundle_path)
local t0 = vim.uv.hrtime()
local chunk, load_err = load(bytes, '@' .. bundle_path, 'b')
if not chunk then
  fail('failed to load bytecode bundle: ' .. tostring(load_err))
end
local bundle = chunk()
local load_ms = (vim.uv.hrtime() - t0) / 1e6

assert_eq(type(bundle['std.primitives']), 'table', 'primitives module present')
assert_eq(type(bundle['plugins.statusline']), 'table', 'statusline module present')
assert_eq(type(bundle['plugins.diagnostics']), 'table', 'diagnostics module present')
assert_eq(type(bundle['plugins.permissions']), 'table', 'permissions module present')
assert_eq(type(bundle['hosts.nvim.api']), 'table', 'hosts.nvim.api module present')

assert_eq(bundle['std.primitives'].format_count(1, 'rule', 'rules'), '1 rule', 'format_count singular')
assert_eq(bundle['std.primitives'].format_count(3, 'rule', 'rules'), '3 rules', 'format_count plural')

local src_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(src_buf, 'demo_target.vex')
vim.api.nvim_buf_set_lines(src_buf, 0, -1, false, { 'line one', 'line two', 'line three' })
vim.api.nvim_set_current_buf(src_buf)
vim.api.nvim_win_set_cursor(0, { 2, 3 })
vim.bo[src_buf].modified = true
vim.bo[src_buf].filetype = 'vex'

local sl = bundle['plugins.statusline'].EditorStatusline.activate()
local ev = vim.api.nvim_eval_statusline(vim.o.statusline, { winid = vim.api.nvim_get_current_win() })
if not ev.str:find('demo_target.vex', 1, true) then
  fail('statusline missing buffer name: ' .. ev.str)
end
if not ev.str:find('[+]', 1, true) then
  fail('statusline missing modified marker: ' .. ev.str)
end
if not ev.str:find('2:3', 1, true) then
  fail('statusline missing cursor position: ' .. ev.str)
end
sl.deactivate()

local ns = vim.api.nvim_create_namespace('vex_bundle_verify_diag')
vim.diagnostic.set(ns, src_buf, {
  { lnum = 0, col = 1, severity = vim.diagnostic.severity.ERROR, message = 'broken type' },
  { lnum = 2, col = 4, severity = vim.diagnostic.severity.WARN, message = 'unused local' },
})
local wins_before = #vim.api.nvim_list_wins()
local dpop = bundle['plugins.diagnostics'].DiagnosticsPopup.open()
local dlines = vim.api.nvim_buf_get_lines(dpop.buf, 0, -1, false)
local djoined = table.concat(dlines, '\n')
if not djoined:find('Diagnostics — 2 issues', 1, true) then
  fail('diagnostics popup missing UTF-8 header: ' .. djoined)
end
if not djoined:find('broken type', 1, true) or not djoined:find('unused local', 1, true) then
  fail('diagnostics popup missing diagnostic rows: ' .. djoined)
end
dpop.close()
assert_eq(#vim.api.nvim_list_wins(), wins_before, 'diagnostics popup closed cleanly')
vim.diagnostic.reset(ns, src_buf)

local pstore = bundle['plugins.permissions'].PermissionsStore
pstore.load({
  { id = 'r1', tool = 'run_command', pattern = 'git status', decision = 'allow' },
  { id = 'r2', tool = 'write_file', pattern = 'src/*', decision = 'ask' },
})
assert_eq(pstore.allow_count, 1, 'initial allow_count')
pstore.cycle(0)
assert_eq(pstore.allow_count, 0, 'allow_count after cycling allow -> ask')
pstore.cycle(0)
pstore.cycle(0)
assert_eq(pstore.allow_count, 1, 'allow_count after cycling back to allow')

local ppop = bundle['plugins.permissions'].PermissionsPopup.open()
local plines = vim.api.nvim_buf_get_lines(ppop.buf, 0, -1, false)
local pjoined = table.concat(plines, '\n')
if not pjoined:find('Permissions — 2 rules (1 allow)', 1, true) then
  fail('permissions popup missing header: ' .. pjoined)
end
if not pjoined:find('run_command', 1, true) or not pjoined:find('write_file', 1, true) then
  fail('permissions popup missing rows: ' .. pjoined)
end
ppop.close()
assert_eq(#vim.api.nvim_list_wins(), wins_before, 'permissions popup closed cleanly')

local proto_res = bundle['hosts.nvim.api'].run_floating_prototype()
assert_eq(vim.deep_equal(proto_res, { 1, 1, 1, 10, 1, 1, 1, 1, 1 }), true, 'hosts.nvim.api M3 prototype')
assert_eq(#vim.api.nvim_list_wins(), wins_before, 'hosts.nvim.api prototype closed cleanly')

vim.opt.runtimepath:prepend(nvim_dir)
local parser_path = vim.env.VEX_PARSER_OUT or (vim.env.HOME or '') .. '/.local/share/nvim/site/parser/vex.so'
local ok_lang = vim.treesitter.language.add('vex', { path = parser_path })
if not ok_lang then
  fail('failed to load tree-sitter parser: ' .. parser_path)
end
local hl_query = vim.treesitter.query.get('vex', 'highlights')
if not hl_query then
  fail('failed to load queries/vex/highlights.scm')
end
local ind_query = vim.treesitter.query.get('vex', 'indents')
if not ind_query then
  fail('failed to load queries/vex/indents.scm')
end

local files = vim.fn.glob(vex_dir .. '/**/*.vex', false, true)
table.sort(files)
if #files == 0 then
  fail('no .vex files found in ' .. vex_dir)
end

local total_captures = 0
for _, path in ipairs(files) do
  local src = read_file(path)
  local parser = vim.treesitter.get_string_parser(src, 'vex')
  local tree = parser:parse()[1]
  local root = tree:root()
  if root:has_error() then
    fail('tree-sitter parse error in ' .. path .. ':\n' .. root:sexpr())
  end
  local count = 0
  for _ in hl_query:iter_captures(root, src) do
    count = count + 1
  end
  if count == 0 then
    fail('zero highlight captures for ' .. path)
  end
  total_captures = total_captures + count
end

io.stdout:write(
  string.format(
    'PASS: dist/vex.ljbc (%d B, cold load %.3f ms), 4/4 production modules verified, %d/%d .vex files highlighted cleanly (%d captures, 0 tree-sitter errors)\n',
    #bytes,
    load_ms,
    #files,
    #files,
    total_captures
  )
)
