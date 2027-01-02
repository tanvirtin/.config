local boot = {}

function boot.setup()
	vim.opt.rtp:prepend(vim.env.VEX_CONFIG)
	local vex = require("ui.vex")
	vex.resolve_root = function()
		return vim.env.VEX_ROOT .. "/vex"
	end
	vex.find_binary = function()
		return vim.env.VEX_COMPILER
	end
end

function boot.check_lsp()
	local dir = vim.env.VEX_ROOT .. "/test space"
	vim.fn.mkdir(dir, "p")
	local path = dir .. "/current.vex"
	local target = dir .. "/helper.vex"
	vim.fn.writefile({ "// Count items", "export function count(x: Number) -> Number", "  return x", "end" }, target)
	local lines = {
		"use ./helper { count }",
		"export struct Row",
		"  key: Number",
		"  event: Text",
		"end",
		"export function run()->Number",
		'  const row=Row{key:1,event:"🌲"}',
		"  return count(row.key)",
		"end",
	}
	vim.fn.writefile(lines, path)
	vim.cmd.edit(vim.fn.fnameescape(path))
	local buf = vim.api.nvim_get_current_buf()
	assert(vim.bo[buf].filetype == "vex", vim.bo[buf].filetype)
	local clients = { bufnr = buf, name = "vex" }
	assert(
		vim.wait(5000, function()
			local client = vim.lsp.get_clients(clients)[1]
			return client ~= nil and client.initialized
		end),
		"Vex LSP did not attach"
	)
	local client = vim.lsp.get_clients(clients)[1]
	local params = { textDocument = { uri = vim.uri_from_bufnr(buf) }, position = { line = 7, character = 10 } }
	local symbols = assert(client:request_sync("textDocument/documentSymbol", params, 3000, buf))
	assert(#symbols.result == 2 and symbols.result[2].name == "run", vim.inspect(symbols))
	local hover = assert(client:request_sync("textDocument/hover", params, 3000, buf))
	assert(hover.result.contents.value:find("Count items", 1, true), vim.inspect(hover))
	local definition = assert(client:request_sync("textDocument/definition", params, 3000, buf))
	assert(
		vim.uv.fs_realpath(vim.uri_to_fname(definition.result.uri)) == vim.uv.fs_realpath(target)
			and definition.result.range.start.line == 1,
		vim.inspect(definition)
	)
	params.position.character = 16
	local local_hover = assert(client:request_sync("textDocument/hover", params, 3000, buf))
	assert(local_hover.result.contents.value == "row: Row", vim.inspect(local_hover))
	local binding = assert(client:request_sync("textDocument/definition", params, 3000, buf))
	assert(binding.result.range.start.line == 6 and binding.result.range.start.character == 8, vim.inspect(binding))
	params.position.character = 20
	local field = assert(client:request_sync("textDocument/hover", params, 3000, buf))
	assert(field.result.contents.value == "key: Number", vim.inspect(field))
	vim.api.nvim_buf_set_lines(buf, 7, 8, false, { '  return "invalid"' })
	assert(
		vim.wait(3000, function()
			return #vim.diagnostic.get(buf) > 0
		end),
		"missing live diagnostics"
	)
	vim.api.nvim_buf_set_lines(buf, 7, 8, false, { lines[8] })
	assert(
		vim.wait(3000, function()
			return #vim.diagnostic.get(buf) == 0
		end),
		vim.inspect(vim.diagnostic.get(buf))
	)
	vim.cmd("silent write")
	assert(vim.fn.readfile(path)[8] == "  return count(row.key)", vim.inspect(vim.fn.readfile(path)))
	client:stop()
end

function boot.check_startup()
	local vex = require("ui.vex")
	local mode = vim.env.VEX_MODE
	if mode == "missing" then
		assert(vim.v.errmsg:match("broken%.vex:%d+:%d+"), vim.v.errmsg)
	else
		assert(vim.v.errmsg == "", vim.v.errmsg)
		assert(vim.g.mapleader == "," and vim.o.tabstop == 2)
		assert(
			package.loaded["config.jit"] and package.loaded["config.options"] and package.loaded["config.diagnostics"]
		)
		assert(vex._bundle and not vex._loading)
		assert(package.loaded["config.keymaps"] == true and package.loaded["config.composer"])
		assert(#vim.api.nvim_get_autocmds({ group = "config.composer", event = "BufEnter" }) > 0)
		assert(vim.fn.exists(":AgentNative") == 2 and vim.fn.exists(":VexReload") == 2)
		if mode == "bridge" then
			assert(
				vex._last_build_error:find('extern "nvim" bridge has been removed', 1, true),
				vex._last_build_error
			)
		elseif mode == "fallback" then
			assert(vex._last_build_error:match("broken%.vex:1:%d+"), vex._last_build_error)
			assert(vim.wait(2000, function()
				return vim.g.boot_warning ~= nil
			end))
			assert(vim.g.boot_warning:find(vex._last_build_error, 1, true))
		else
			assert(not vex._last_build_error)
			local ok, trace = xpcall(vex._bundle.probe.fail, debug.traceback)
			assert(not ok and trace:find("probe.vex:3\n", 1, true), trace)
			package.loaded["vim.fs"], package.loaded["config.options"], vex._bundle = nil, nil, nil
			require("config.options")
			assert(vex._bundle and not vex._loading)
			boot.check_lsp()
		end
	end
end

function boot.observe()
	local notify = vim.notify
	vim.notify = function(message, level, opts)
		if
			level == vim.log.levels.WARN
			and vim.v.vim_did_enter == 1
			and tostring(message):find("broken.vex", 1, true)
		then
			vim.g.boot_warning = message
		end
		return notify(message, level, opts)
	end
	vim.api.nvim_create_autocmd("VimEnter", {
		once = true,
		callback = function()
			vim.schedule(function()
				local ok, err = xpcall(boot.check_startup, debug.traceback)
				if not ok then
					io.stderr:write(err)
					vim.cmd("cquit")
				end
				io.stderr:write("boot passed\n")
				vim.cmd("qa!")
			end)
		end,
	})
end

if vim.env.VEX_MODE then
	return boot
end

local compiler, config = arg[1], arg[2]
local tmp = vim.fn.tempname()

function boot.run(mode)
	local result = vim.system({
		vim.v.progpath,
		"--headless",
		"-i",
		"NONE",
		"-u",
		config .. "/init.lua",
		"--cmd",
		"lua dofile(vim.env.VEX_TEST).setup()",
		"-c",
		"lua dofile(vim.env.VEX_TEST).observe()",
	}, {
		env = {
			XDG_STATE_HOME = tmp .. "/state",
			VEX_CONFIG = config,
			VEX_TEST = vim.fn.fnamemodify(arg[0], ":p"),
			VEX_COMPILER = compiler,
			VEX_ROOT = tmp,
			VEX_MODE = mode,
		},
		text = true,
	}):wait(30000)
	assert(result.code == 0 and result.stderr:find("boot passed", 1, true), mode .. ": " .. result.stderr)
end

function boot.check_format()
	local path = tmp .. "/sample.vex"
	local source = {
		"use ./z {Z}",
		"use ./a {A}",
		"// Keep this comment",
		"export function run(x:List<Number>)->Number",
		"  consume(Row{",
		"key:-x[0],",
		"})",
		"return x[0]+1 // result",
		"end",
		"export view Label()",
		"<text> a   <tspan> b </tspan> c </text>",
		"end",
	}
	vim.fn.writefile(source, path)
	local check = { compiler, "fmt", "--check", path }
	assert(vim.system(check):wait(10000).code == 1)
	assert(vim.deep_equal(source, vim.fn.readfile(path)))
	local result = vim.system({ compiler, "fmt", path }):wait(10000)
	assert(result.code == 0, result.stderr)
	assert(
		vim.deep_equal(vim.fn.readfile(path), {
			"use ./a { A }",
			"use ./z { Z }",
			"// Keep this comment",
			"export function run(x: List<Number>) -> Number",
			"  consume(Row {",
			"    key: -x[0],",
			"  })",
			"  return x[0] + 1 // result",
			"end",
			"export view Label()",
			"  <text> a   <tspan> b </tspan> c </text>",
			"end",
		}),
		vim.fn.join(vim.fn.readfile(path), "\n")
	)
	assert(vim.system(check):wait(10000).code == 0)
	vim.fn.writefile({ "export function (" }, path)
	assert(vim.system({ compiler, "fmt", path }):wait(10000).code == 1)
	assert(vim.fn.readfile(path)[1] == "export function (")
end

function boot.verify()
	vim.fn.mkdir(tmp, "p")
	boot.check_format()
	assert(vim.system({ "cp", "-R", arg[3], tmp .. "/vex" }):wait().code == 0)
	vim.fn.writefile({
		"export function fail() -> Number",
		"  const xs: List<Number> = [1]",
		"  return xs[5]",
		"end",
	}, tmp .. "/vex/probe.vex")
	local checked = vim.system({ compiler, "check", "--json", "--root", tmp .. "/vex" }):wait(10000)
	assert(checked.code == 0 and vim.tbl_isempty(vim.json.decode(checked.stdout)), checked.stderr)
	boot.run("clean")
	local bundle = tmp .. "/vex/dist/vex.ljbc"
	local bytes = vim.fn.readfile(bundle, "b")
	local output = tmp .. "/output.ljbc"
	assert(vim.uv.fs_link(bundle, output))
	local replaced = vim.system({ compiler, "-o", output, tmp .. "/vex/probe.vex" }):wait(10000)
	assert(replaced.code == 0, replaced.stderr)
	assert(vim.uv.fs_stat(bundle).ino ~= vim.uv.fs_stat(output).ino)
	assert(vim.deep_equal(bytes, vim.fn.readfile(bundle, "b")))
	local composer = tmp .. "/vex/hosts/nvim/composer.vex"
	local original = vim.fn.readfile(composer)
	vim.fn.writefile({
		'extern "nvim"',
		'  function augroup(name: Text, clear: Bool) -> Number',
		'end',
		'export function setup()',
		'  augroup("config.composer", true)',
		'end',
	}, composer)
	local stale = os.time() + 10
	assert(vim.uv.fs_utime(composer, stale, stale))
	boot.run("bridge")
	assert(vim.deep_equal(bytes, vim.fn.readfile(bundle, "b")))
	vim.fn.writefile(original, composer)
	local broken = tmp .. "/vex/broken.vex"
	vim.fn.writefile({ "export function (" }, broken)
	local importer = tmp .. "/vex/a.vex"
	vim.fn.writefile({ "use ./broken { missing }" }, importer)
	local failed = vim.system({ compiler, "check", "--json", tmp .. "/vex/probe.vex", importer }):wait(10000)
	assert(failed.code == 1, failed.stderr)
	local diagnostic = vim.json.decode(failed.stdout)[1]
	assert(diagnostic.path == broken and diagnostic.line == 1 and diagnostic.col > 0)
	local future = os.time() + 10
	assert(vim.uv.fs_utime(broken, future, future))
	boot.run("fallback")
	assert(vim.deep_equal(bytes, vim.fn.readfile(bundle, "b")))
	assert(vim.uv.fs_unlink(bundle))
	boot.run("missing")
end

local ok, err = xpcall(boot.verify, debug.traceback)
vim.fn.delete(tmp, "rf")
assert(ok, err)
