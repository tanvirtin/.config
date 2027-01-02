-- Headless Neovim differential test harness:
-- Compiles every Vex fixture with BOTH `--emit ljbc` (LuaJIT 2.1 FR2 bytecode)
-- and `--emit nvim` (Lua source oracle), executes both under Neovim's LuaJIT VM,
-- and asserts identical results, native `.vex:line` tracebacks, and zero JIT aborts.

local vex_bin = assert(arg[1], "usage: nvim -l vex_differential.lua <path-to-vex-bin>")

local mode = arg[2] or "on"
assert(mode == "on" or mode == "off", "expected JIT mode on or off")
if mode == "off" then
	jit.off()
else
	jit.on()
end
assert(jit.status() == (mode == "on"), "requested JIT mode unavailable")

local tmp_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_dir, "p")

local passed = 0
local failed = 0

local function fail(name, msg)
	failed = failed + 1
	io.stderr:write(string.format("FAIL [%s]: %s\n", name, msg))
end

local function pass(name)
	passed = passed + 1
	io.stdout:write(string.format("  OK [%s]\n", name))
end

local function deep_eq(a, b)
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b
	end
	for k, v in pairs(a) do
		if not deep_eq(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function compile_both(name, source)
	local src_path = tmp_dir .. "/" .. name .. ".vex"
	local bc_path = tmp_dir .. "/" .. name .. ".ljbc"
	local lua_path = tmp_dir .. "/" .. name .. ".lua"

	local f = assert(io.open(src_path, "wb"))
	f:write(source)
	f:close()

	local r_bc = vim.system({ vex_bin, "--emit", "ljbc", "-o", bc_path, src_path }):wait()
	assert(r_bc.code == 0, "ljbc compile failed: " .. (r_bc.stderr or ""))

	local r_lua = vim.system({ vex_bin, "--emit", "nvim", "-o", lua_path, src_path }):wait()
	assert(r_lua.code == 0, "nvim compile failed: " .. (r_lua.stderr or ""))

	local f_bc = assert(io.open(bc_path, "rb"))
	local bc_bytes = f_bc:read("*a")
	f_bc:close()

	local f_lua = assert(io.open(lua_path, "rb"))
	local lua_src = f_lua:read("*a")
	f_lua:close()

	local fn_bc, err_bc = load(bc_bytes, "@" .. src_path, "b")
	assert(fn_bc, "LuaJIT failed to load ljbc: " .. tostring(err_bc))

	local fn_lua, err_lua = load(lua_src, "@" .. lua_path, "t")
	assert(fn_lua, "LuaJIT failed to load lua oracle: " .. tostring(err_lua))

	return fn_bc(), fn_lua(), src_path, bc_bytes
end

local function run_case(name, source, verify)
	local ok, err = pcall(function()
		local mod_bc, mod_lua, src_path, bc_bytes = compile_both(name, source)
		verify(mod_bc, mod_lua, src_path, bc_bytes)
	end)
	if ok then
		pass(name)
	else
		fail(name, tostring(err))
	end
end

local function assert_same(label, a, b, expected)
	if not deep_eq(a, b) then
		error(string.format("%s mismatch: ljbc=%s vs nvim=%s", label, vim.inspect(a), vim.inspect(b)))
	end
	if expected ~= nil and not deep_eq(a, expected) then
		error(string.format("%s unexpected value: got=%s expected=%s", label, vim.inspect(a), vim.inspect(expected)))
	end
end

-- 1. Arithmetic, div(), control flow, continue/break, blocks, Lua 5.1 keywords as idents
run_case(
	"core_logic_and_lua_keywords",
	[[const BASE = 10

export function compute(end: Number, goto: Number) -> Number
  let local = BASE
  for i in 0 .. end do
    if i == 2 then continue end
    if i == 6 then break end
    local += i
  end
  const quotient = div(local + goto, 3)
  return quotient
end

export function inclusive_sum(n: Number) -> Number
  let sum = 0
  for i in 1 ..= n do
    sum += i
  end
  sum
end

export function while_test(limit: Number) -> Number
  let i = 0
  let acc = 0
  while i < limit do
    i += 1
    if i % 2 == 0 then continue end
    acc += i
  end
  acc
end
]],
	function(bc, lua)
		assert_same("compute(10, 5)", bc.compute(10, 5), lua.compute(10, 5), 9)
		assert_same("inclusive_sum(5)", bc.inclusive_sum(5), lua.inclusive_sum(5), 15)
		assert_same("while_test(6)", bc.while_test(6), lua.while_test(6), 9)
	end
)

run_case(
	"comparison_branches",
	[[export function branch(x: Number, y: Number) -> Number
  if x > y then return 1 end
  return 0
end
export function values(x: Number, y: Number) -> List<Bool>
  return [x < y, x <= y, x > y, x >= y, x == y, x != y]
end
export function conditions(x: Number, y: Number) -> List<Bool>
  return [
    if x < y then true else false end,
    if x <= y then true else false end,
    if x > y then true else false end,
    if x >= y then true else false end,
    if x == y then true else false end,
    if x != y then true else false end,
  ]
end
]],
	function(bc, lua)
		local numbers = { -math.huge, -1, 0, 1, math.huge, 0 / 0 }
		for _, x in ipairs(numbers) do
			for _, y in ipairs(numbers) do
				local expected = { x < y, x <= y, x > y, x >= y, x == y, x ~= y }
				assert_same("branch", bc.branch(x, y), lua.branch(x, y), x > y and 1 or 0)
				assert_same("conditions", bc.conditions(x, y), lua.conditions(x, y), expected)
				assert_same("values", bc.values(x, y), lua.values(x, y), expected)
			end
		end
		local util = require("jit.util")
		local names = require("jit.vmdef").bcnames
		for pc = 1, util.funcinfo(bc.branch).bytecodes - 1 do
			local offset = bit.band(util.funcbc(bc.branch, pc), 255) * 6
			local op = names:sub(offset + 1, offset + 6)
			assert(not op:find("KPRI") and not op:find("ISF"), "branch materialized a temporary boolean")
		end
	end
)

-- 2. Structs, defaults, unit/Text/tagged enums, structural ==, exhaustive match
run_case(
	"structs_enums_match",
	[[enum Decision: Text allow, ask, deny end

enum TurnState
  idle
  running(step: Text, count: Number)
  failed(msg: Text)
end

struct Rule
  id: Number
  tool: Text
  decision: Decision = .ask
end

export function describe(kind: Number) -> Text
  const st: TurnState = if kind == 0 then
    .idle
  else if kind == 1 then
    .running(step: "lint", count: 3)
  else
    .failed(msg: "boom")
  end
  end
  match st
    case .idle => "idle"
    case .running(s, n) => format("%s:%d", s, n)
    case .failed(m) => format("err:%s", m)
  end
end

export function check_eq() -> List<Bool>
  const a = Rule { id: 1, tool: "bash" }
  const b = Rule { id: 1, tool: "bash", decision: .ask }
  const c = Rule { id: 2, tool: "bash", decision: .allow }
  const s1: TurnState = .idle
  const s2: TurnState = .running(step: "x", count: 4)
  const s3: TurnState = .running(step: "x", count: 4)
  const s4: TurnState = .running(step: "y", count: 4)
  return [a == b, a != c, s1 == .idle, s2 == s3, s2 != s4, s1 != s2]
end
]],
	function(bc, lua)
		assert_same("describe(0)", bc.describe(0), lua.describe(0), "idle")
		assert_same("describe(1)", bc.describe(1), lua.describe(1), "lint:3")
		assert_same("describe(2)", bc.describe(2), lua.describe(2), "err:boom")
		assert_same("check_eq", bc.check_eq(), lua.check_eq(), { true, true, true, true, true, true })
	end
)

-- 3. Go-style (value, err) + try + Zig-style LIFO defer + narrowing
run_case(
	"value_err_try_defer",
	[[function divide_checked(a: Number, b: Number) -> Number, Error?
  if b == 0 then
    return none, Error("division by zero")
  end
  return a / b, none
end

export function pipeline(a: Number, b: Number, log: List<Text>) -> Number, Error?
  let mut_log: List<Text> = ["start"]
  defer mut_log.push("d1")
  defer mut_log.push("d2")
  const q = try divide_checked(a, b)
  return q * 2, none
end

export function defer_order_on_ok_and_err(should_fail: Bool) -> List<Text>
  let trace: List<Text> = []
  const run_inner = function() -> Number, Error?
    trace.push("enter")
    defer trace.push("first_defer")
    defer trace.push("second_defer")
    if should_fail then
      const _ = try divide_checked(1, 0)
    end
    const v, err = divide_checked(10, 2)
    if err != none then
      return none, err
    end
    trace.push(format("val=%d", v))
    return v, none
  end
  const v, err = run_inner()
  if err != none then
    trace.push(err.message)
  else
    trace.push(format("ok=%d", v))
  end
  trace
end
]],
	function(bc, lua)
		local v1, e1 = bc.pipeline(10, 2, {})
		local v2, e2 = lua.pipeline(10, 2, {})
		assert_same("pipeline ok val", v1, v2, 10)
		assert_same("pipeline ok err", e1, e2)

		local fv1, fe1 = bc.pipeline(10, 0, {})
		local fv2, fe2 = lua.pipeline(10, 0, {})
		assert_same("pipeline fail val", fv1, fv2)
		assert_same("pipeline fail err", fe1, fe2, { message = "division by zero" })

		assert_same(
			"defer ok order",
			bc.defer_order_on_ok_and_err(false),
			lua.defer_order_on_ok_and_err(false),
			{ "enter", "val=5", "second_defer", "first_defer", "ok=5" }
		)
		assert_same(
			"defer try-err order",
			bc.defer_order_on_ok_and_err(true),
			lua.defer_order_on_ok_and_err(true),
			{ "enter", "second_defer", "first_defer", "division by zero" }
		)
	end
)

-- 4. 0-based List<T> (bounds-checked [i], safe .get(i), .push, .pop, .slice, for i, x) + Map {}
run_case(
	"lists_and_maps",
	[[const COLORS: Map<Text, Text> = Map {
  "err": "#f7768e",
  "ok": "#9ece6a",
}

export function list_ops() -> List<Number>
  let xs: List<Number> = [10, 20, 30]
  xs.push(40)
  xs[1] = 25
  const popped = xs.pop() ?? -1
  const sliced = xs.slice(1, 3)
  const miss = xs.get(99) ?? -7
  let acc = 0
  for i, x in sliced do
    acc += i * 100 + x
  end
  return [xs[0], xs[1], popped, miss, acc, xs.len]
end

export function map_ops(k: Text) -> Text
  let m: Map<Text, Number> = Map { "a": 1, "b": 2 }
  m["c"] = 3
  let total = 0
  for mk, mv in m do
    total += mv
  end
  const col = COLORS[k] ?? "none"
  return format("%s:%d", col, total)
end

export function oob_read() -> Number
  const xs: List<Number> = [1, 2]
  return xs[5]
end
]],
	function(bc, lua, src_path)
		assert_same("list_ops", bc.list_ops(), lua.list_ops(), { 10, 25, 40, -7, 155, 3 })
		assert_same("map_ops err", bc.map_ops("err"), lua.map_ops("err"), "#f7768e:6")
		assert_same("map_ops miss", bc.map_ops("zzz"), lua.map_ops("zzz"), "none:6")

		-- Verify OOB error AND native .vex:line traceback in ljbc!
		local ok_bc, err_bc = pcall(bc.oob_read)
		local ok_lua, err_lua = pcall(lua.oob_read)
		assert(not ok_bc and not ok_lua, "expected OOB error on both backends")
		assert(tostring(err_bc):find("list index out of bounds", 1, true), "unexpected ljbc err: " .. tostring(err_bc))
		assert(
			tostring(err_bc):find(src_path .. ":", 1, true),
			"expected native .vex lineinfo in traceback: " .. tostring(err_bc)
		)
	end
)

-- 5. Closures capturing loop variables (UCLO per iteration) + optionals (if let, ??, match some/none)
run_case(
	"closures_uclo_and_optionals",
	[[export function loop_closures() -> List<Number>
  let fns: List<function() -> Number> = []
  for i in 0 .. 4 do
    fns.push(function() -> Number return i * 10 end)
  end
  let out: List<Number> = []
  for f in fns do
    out.push(f())
  end
  out
end

export function opt_ops(x: Text?) -> Text
  const a = if let s = x then upper(s) else "EMPTY" end
  const b = match x
    case some(v) => format("some(%s)", lower(v))
    case none => "none"
  end
  return format("%s|%s|%d", a, b, byte_len(a))
end
]],
	function(bc, lua)
		assert_same("loop_closures UCLO", bc.loop_closures(), lua.loop_closures(), { 0, 10, 20, 30 })
		assert_same("opt_ops some", bc.opt_ops("Hi"), lua.opt_ops("Hi"), "HI|some(hi)|2")
		assert_same("opt_ops none", bc.opt_ops(nil), lua.opt_ops(nil), "EMPTY|none|5")
	end
)

do
	local loops = {
		{ name = "range", header = "for i in 0..4 do" },
		{ name = "list", header = "let xs: List<Number> = [0, 1, 2, 3]\n  for i in xs do" },
		{
			name = "map",
			header = [[
  let xs: Map<Text, Number> = Map { "a": 1, "b": 2, "c": 3, "d": 4 }
  let i = -1
  for mk, mv in xs do
    i += 1]],
		},
		{ name = "while", header = "let i = -1\n  while i < 3 do\n    i += 1" },
	}
	local capture = [[
    let x = i * 10
    callbacks.push(function() -> Number
      return x
    end)
    if mode == 1 then continue end
    if mode == 2 and i == 2 then break end
    x += 1
]]
	local sources, names = {}, {}
	for _, loop in ipairs(loops) do
		for _, scope in ipairs({ "body", "nested" }) do
			local name = loop.name .. "_" .. scope
			names[#names + 1] = name
			local body = scope == "body" and capture or ("    if i >= 0 then\n" .. capture .. "    end\n")
			sources[#sources + 1] = string.format(
				[[
export function %s(mode: Number) -> List<function() -> Number>
  let callbacks: List<function() -> Number> = []
  %s
%s  end
  callbacks
end
]],
				name,
				loop.header,
				body
			)
		end
	end
	run_case("loop_body_capture_lifetime", table.concat(sources, "\n"), function(bc, lua)
		local expected = { { 1, 11, 21, 31 }, { 0, 10, 20, 30 }, { 1, 11, 20 } }
		for _, name in ipairs(names) do
			for mode = 0, 2 do
				local left, right = bc[name](mode), lua[name](mode)
				local a, b = {}, {}
				for i, read in ipairs(left) do
					a[i] = read()
				end
				for i, read in ipairs(right) do
					b[i] = read()
				end
				assert_same(name .. " mode " .. mode, a, b, expected[mode + 1])
			end
		end
	end)
end

run_case(
	"loop_sibling_capture_mutation",
	[[export function make() -> List<function() -> Number>
  let callbacks: List<function() -> Number> = []
  let shared = 0
  for i in 0 .. 3 do
    let x = i * 10
    callbacks.push(function() -> Number
      x += 1
      shared += 100
      return x
    end)
    callbacks.push(function() -> Number return shared + x end)
  end
  callbacks
end
]],
	function(bc, lua)
		local left, right = bc.make(), lua.make()
		collectgarbage("collect")
		local a, b = {}, {}
		for i, index in ipairs({ 1, 2, 4, 5, 6, 3, 4, 2, 1, 6 }) do
			a[i] = left[index]()
			b[i] = right[index]()
		end
		assert_same("shared outer and independent sibling cells", a, b, { 1, 101, 110, 21, 221, 11, 311, 301, 2, 421 })
	end
)

-- 6. Hot-loop LuaJIT trace compilation check (0 trace aborts!)
run_case(
	"jit_hot_loop_trace",
	[[export function hot_sum(n: Number) -> Number
  let acc = 0
  for i in 0 .. n do
    if i % 3 == 0 then
      acc += i
    else
      acc += 1
    end
  end
  acc
end
]],
	function(bc, lua)
		assert_same("hot_sum(10000)", bc.hot_sum(10000), lua.hot_sum(10000), 16674999)
		if mode == "off" then
			return
		end
		-- Verify LuaJIT actually compiles a trace with 0 aborts when running ljbc hot_sum!
		local jit = require("jit")
		local jutil = require("jit.util")
		local aborts = 0
		local traces = 0
		jit.flush()
		local function on_trace(what)
			if what == "stop" then
				traces = traces + 1
			elseif what == "abort" then
				aborts = aborts + 1
			end
		end
		jit.attach(on_trace, "trace")
		local res = bc.hot_sum(50000)
		jit.attach(on_trace)
		assert(res == lua.hot_sum(50000), "hot_sum(50000) mismatch")
		assert(traces > 0, "expected LuaJIT to compile at least 1 trace for ljbc hot_sum")
		assert(aborts == 0, string.format("expected 0 JIT trace aborts, got %d", aborts))
		io.stdout:write(
			string.format(
				"    (JIT verified: %d trace(s) compiled, 0 aborts, jutil=%s)\n",
				traces,
				tostring(jutil ~= nil)
			)
		)
	end
)

-- 7. Milestone 2: Reactive store, topological derives, atomic batching, extern events & zero-leak unmount
run_case(
	"store_reactive_atomic_batch",
	[[extern "vex_test_bus"
  function get_count() -> Number
  event bumped() = subscribe("bump")
end

export store CounterStore
  state a: Number = 1
  state b: Number = 2
  state mounted_hits: Number = 0
  state unmounted_hits: Number = 0

  derive doubled: Number = total * 2
  derive total: Number = a + b

  on mount
    mounted_hits += 1
  end

  on bumped
    a = get_count()
  end

  on unmount
    unmounted_hits += 1
  end

  function set_both(na: Number, nb: Number)
    a = na
    b = nb
  end
end

export function read_summary() -> List<Number>
  return [CounterStore.a, CounterStore.b, CounterStore.total, CounterStore.doubled, CounterStore.mounted_hits, CounterStore.unmounted_hits]
end
]],
	function(bc, lua)
		local function exercise(mod, label)
			local listeners = {}
			local active_subs = 0
			local bus_val = 40
			package.loaded["vex_test_bus"] = {
				get_count = function()
					return bus_val
				end,
				subscribe = function(ev, cb)
					assert(ev == "bump")
					active_subs = active_subs + 1
					listeners[cb] = true
					return function()
						if listeners[cb] then
							listeners[cb] = nil
							active_subs = active_subs - 1
						end
					end
				end,
			}

			-- Initial topological derives computed before mount: a=1, b=2, total=3, doubled=6
			assert(deep_eq(mod.read_summary(), { 1, 2, 3, 6, 0, 0 }), label .. " init failed")

			local notify_count = 0
			local unsub = mod.CounterStore.subscribe(function()
				notify_count = notify_count + 1
			end)
			assert(active_subs == 1, label .. " expected 1 active bus sub on mount")
			assert(mod.CounterStore.mounted_hits == 1, label .. " expected on mount")

			-- Atomic batch: updating BOTH a and b in one action notifies subscribers ONCE (no glitch!)
			notify_count = 0
			mod.CounterStore.set_both(10, 5)
			assert(notify_count == 1, label .. " expected exactly 1 batched notification, got " .. notify_count)
			assert(deep_eq(mod.read_summary(), { 10, 5, 15, 30, 1, 0 }), label .. " post-set_both mismatch")

			-- Trigger extern event
			for cb in pairs(listeners) do
				cb()
			end
			assert(
				mod.CounterStore.a == 40 and mod.CounterStore.total == 45 and mod.CounterStore.doubled == 90,
				label .. " event failed"
			)

			-- Unsubscribe last subscriber -> unmount tears down extern sub cleanly
			unsub()
			assert(active_subs == 0, label .. " leaked extern subscription after unmount")
			assert(mod.CounterStore.unmounted_hits == 1, label .. " expected on unmount")
			package.loaded["vex_test_bus"] = nil
		end
		exercise(bc, "ljbc")
		exercise(lua, "nvim")
	end
)

-- 8. Milestone 2: Extern Lua (value, err) + dev boundary guard catches lying Lua at .vex:line
run_case(
	"extern_lua_and_boundary_guards",
	[[enum Decision: Text allow, ask, deny end

struct Rule
  id: Text
  pattern: Text
  decision: Decision
end

extern checked "vex_test_perm"
  function load_rules() -> List<Rule>, Error?
end

export function first_pattern() -> Text, Error?
  const rules = try load_rules()
  return rules[0].pattern, none
end
]],
	function(bc, lua, src_path)
		-- Happy path
		package.loaded["vex_test_perm"] = {
			load_rules = function()
				return { { id = "r1", pattern = "git *", decision = "allow" } }, nil
			end,
		}
		local v1, e1 = bc.first_pattern()
		local v2, e2 = lua.first_pattern()
		assert_same("happy pattern", v1, v2, "git *")
		assert_same("happy err", e1, e2)

		-- Error path (string error auto-normalized to Error)
		package.loaded["vex_test_perm"] = {
			load_rules = function()
				return nil, "permission denied"
			end,
		}
		-- Reload fresh modules so lazy cache picks up new mock
		local bc2, lua2 = compile_both(
			"extern_err_case",
			[[enum Decision: Text allow, ask, deny end
struct Rule id: Text, pattern: Text, decision: Decision end
extern checked "vex_test_perm" function load_rules() -> List<Rule>, Error? end
export function first_pattern() -> Text, Error?
  const rules = try load_rules()
  return rules[0].pattern, none
end
]]
		)
		local ev1, ee1 = bc2.first_pattern()
		local ev2, ee2 = lua2.first_pattern()
		assert_same("err val", ev1, ev2)
		assert_same("err msg", ee1, ee2, { message = "permission denied" })

		-- Lying Lua module: missing Rule.pattern (nil!) must be caught at boundary with .vex:line!
		package.loaded["vex_test_perm"] = {
			load_rules = function()
				return { { id = "r1", decision = "allow" } }, nil
			end,
		}
		local bc3, lua3, p3 = compile_both(
			"extern_lie_case",
			[[enum Decision: Text allow, ask, deny end
struct Rule id: Text, pattern: Text, decision: Decision end
extern checked "vex_test_perm" function load_rules() -> List<Rule>, Error? end
export function first_pattern() -> Text, Error?
  const rules = try load_rules()
  return rules[0].pattern, none
end
]]
		)
		local ok_b, err_b = pcall(bc3.first_pattern)
		local ok_l, err_l = pcall(lua3.first_pattern)
		assert(not ok_b and not ok_l, "expected boundary guard error on lying Lua module")
		assert(
			tostring(err_b):find("expected Text for Rule.pattern, got nil", 1, true),
			"bad ljbc guard err: " .. tostring(err_b)
		)
		assert(tostring(err_b):find(p3 .. ":", 1, true), "missing .vex:line in guard err: " .. tostring(err_b))
		assert(
			tostring(err_l):find("expected Text for Rule.pattern, got nil", 1, true),
			"bad nvim guard err: " .. tostring(err_l)
		)
		package.loaded["vex_test_perm"] = nil
		assert(src_path ~= nil)
	end
)

-- 9. Milestone 2: extern "c" LuaJIT FFI (zero Lua glue!)
run_case(
	"extern_c_ffi",
	[[extern "c" ""
  function fabs(x: Number) -> Number
end

export function abs_sum(a: Number, b: Number) -> Number
  return fabs(a) + fabs(b)
end
]],
	function(bc, lua)
		assert_same("fabs(-3.5) + fabs(-1.5)", bc.abs_sum(-3.5, -1.5), lua.abs_sum(-3.5, -1.5), 5)
	end
)

local function run_async_case(name, source, verify)
	local ok, err = pcall(function()
		local root = tmp_dir .. "/" .. name
		vim.fn.mkdir(root .. "/std", "p")
		local runtime = vim.fn.fnamemodify(arg[0], ":p:h") .. "/../../../../editor/std/async.vex"
		assert(vim.uv.fs_copyfile(runtime, root .. "/std/async.vex"))
		if name == "async_extern" then
			local dir = vim.fn.fnamemodify(runtime, ":h")
			vim.fn.mkdir(root .. "/hosts/nvim", "p")
			assert(vim.uv.fs_copyfile(dir .. "/../hosts/nvim/ui.vex", root .. "/hosts/nvim/ui.vex"))
			assert(vim.uv.fs_copyfile(dir .. "/time.vex", root .. "/std/time.vex"))
		end
		local src = root .. "/jobs.vex"
		vim.fn.writefile(vim.split(source, "\n"), src)
		for _, backend in ipairs({ "ljbc", "nvim" }) do
			local out = root .. "/out." .. backend
			local proc = vim.system({
				vex_bin,
				"--bundle",
				"--root",
				root,
				"--emit",
				backend,
				"-o",
				out,
				src,
				root .. "/std/async.vex",
			}):wait()
			assert(proc.code == 0, proc.stderr)
			local bundle = dofile(out)
			verify(bundle.jobs, bundle["std.async"])
		end
	end)
	if ok then
		pass(name)
	else
		fail(name, tostring(err))
	end
end

run_async_case(
	"async_derive_lifecycle",
	[[export store Search
  state query: Text? = none
  async derive result(term: query, debounce: 1, cache: 2) -> Text
    await yield_now()
    return term
  end
  derive label: Text = match result
    case .idle => "idle"
    case .loading => "loading"
    case .refreshing(old) => old
    case .ready(v) => v
    case .failed(err, prev) => err.message
  end
  function reload() result.invalidate() end
  function invalidate(q: Text) result.invalidate(q) end
  function select(q: Text?) query = q end
end
]],
	function(module, scheduler)
		local store = module.Search
		local changes = {}
		local stop = store.subscribe(function()
			changes[#changes + 1] = store.label
		end)
		store.select("a")
		store.select("b")
		scheduler.pump_queue()
		assert(vim.deep_equal(changes, { "idle", "loading", "loading", "b" }), vim.inspect(changes))
		store.reload()
		assert(store.result._tag == 2 and store.label == "b")
		scheduler.pump_queue()
		assert(store.result._tag == 3 and store.label == "b")
		store.invalidate("inactive")
		assert(store.result._tag == 3)
		store.select(nil)
		assert(store.label == "idle")
		store.select("b")
		assert(store.label == "b")
		store.select("c")
		stop()
		scheduler.pump_queue()
		assert(store.label == "idle")
		local unsubscribe = store.subscribe(function() end)
		assert(store.label == "loading")
		scheduler.pump_queue()
		assert(store.label == "c")
		unsubscribe()
	end
)

local host = { stops = 0 }

function host.fetch(repo, optional, done)
	assert(optional == nil)
	host.done = done
	if repo == "bad" then
		done(nil, "missing")
	end
	return function()
		host.stops = host.stops + 1
	end
end

function host.save(done)
	done("denied")
end

package.loaded.vex_async_host = host
local original_input = vim.ui.input
vim.ui.input = function(opts, done)
	if opts.prompt == "cancel" then
		done(nil)
	else
		done(opts.prompt)
	end
end
run_async_case(
	"async_extern",
	[[use ./hosts/nvim/ui { input }
use ./std/time { sleep }
extern "vex_async_host"
  async function diff(repo: Text, optional: Text?) -> Text, Error? = "fetch"
  async function save() -> Error?
end
export async function read(repo: Text) -> Text
  const value, err = await diff(repo, none)
  if let failure = err then return failure.message end
  return value ?? "missing value"
end
export async function write() -> Text
  const err = await save()
  if let failure = err then return failure.message end
  return "ok"
end
export async function ask(prompt: Text) -> Text? return await input(prompt) end
export async function delay() -> Number
  await sleep(1)
  return 42
end
]],
	function(module, scheduler)
		local delayed = module.delay()
		assert(delayed.state == "pending")
		scheduler.pump_queue()
		assert(delayed.val == 42)
		assert(module.ask("hello").val == "hello")
		local dismissed = module.ask("cancel")
		assert(dismissed.state == "resolved" and dismissed.val == nil)
		assert(module.read("bad").val == "missing" and module.write().val == "denied")
		local task = module.read("ok")
		assert(task.state == "pending")
		host.done("value")
		host.done("duplicate")
		scheduler.pump_queue()
		assert(task.val == "value")
		local invalid = module.read("invalid")
		host.done(42)
		scheduler.pump_queue()
		assert(invalid.state == "rejected" and invalid.fail_msg:find("expected Text", 1, true))
		local before = host.stops
		local cancelled = module.read("cancel")
		scheduler.cancel_task(cancelled)
		scheduler.cancel_task(cancelled)
		host.done("too late")
		scheduler.pump_queue()
		assert(host.stops == before + 1 and cancelled.state == "cancelled")
	end
)
vim.ui.input = original_input
package.loaded.vex_async_host = nil

local worker = { completed = 0, cancelled = 0 }

function worker.start_work(done)
	local thread, wake
	local cancelled = false
	wake = assert(vim.uv.new_async(function(value)
		assert(thread:join())
		wake:close()
		vim.schedule(function()
			worker.completed = worker.completed + 1
			if not cancelled then
				done(value)
			end
		end)
	end))
	thread = vim.uv.new_thread(function(lib, data, handle)
		local ok, result = pcall(function()
			local ffi = require("ffi")
			ffi.cdef("size_t count_lines(const char *data, size_t len);")
			local native = ffi.load(lib)
			return tostring(tonumber(native.count_lines(data, #data)))
		end)
		handle:send(ok and result or tostring(result))
	end, arg[3], "first\nsecond\nthird", wake)
	if not thread then
		wake:close()
		error("worker launch failed")
	end
	return function()
		cancelled = true
		worker.cancelled = worker.cancelled + 1
	end
end

if arg[3] then
	package.loaded.vex_worker = worker
	run_async_case(
		"zig_worker_wakeup",
		[[extern "vex_worker"
  async function start_work() -> Text
end
export async function run() -> Text
  return await start_work()
end
]],
		function(module, scheduler)
			scheduler.install_host({ schedule = vim.schedule })
			local immediate = scheduler.start_extern(function(done)
				done("first")
				done("duplicate")
				return function()
					error("cancelled after completion")
				end
			end)
			scheduler.cancel_task(immediate)
			assert(immediate.state == "resolved" and immediate.val == "first")
			local deliver
			local delayed = scheduler.start_extern(function(done)
				deliver = done
				return function() end
			end)
			scheduler.cancel_task(delayed)
			deliver("late")
			assert(delayed.state == "cancelled" and delayed.val == nil)
			local completed, cancelled = worker.completed, worker.cancelled
			local task = module.run()
			local abandoned = module.run()
			assert(task.state == "pending" and abandoned.state == "pending")
			scheduler.cancel_task(abandoned)
			scheduler.cancel_task(abandoned)
			assert(vim.wait(5000, function()
				return worker.completed == completed + 2 and task.state ~= "pending"
			end, 1))
			assert(task.state == "resolved" and task.val == "3", vim.inspect(task))
			assert(abandoned.state == "cancelled" and worker.cancelled == cancelled + 1)
		end
	)
	package.loaded.vex_worker = nil
end

local protocol = {}

function protocol.check_derive(rt, row)
	local tasks, deliver, observers = {}, {}, {}
	local source = rt.create_derive(function(key)
		local id = tonumber(key)
		tasks[id] = rt.start_extern(function(done)
			deliver[id] = done
			return function() end
		end)
		return tasks[id]
	end, function() end, 0, 0, false)
	for event in row[2]:gmatch(".") do
		if event == "m" or event == "n" then
			local id = #tasks + 1
			rt.select_key(source, tostring(id))
			observers[id] = assert(tasks[id].waiters[1])
		elseif event == "u" then
			rt.unmount_derive(source)
		elseif event == "c" then
			rt.cancel_task(tasks[#tasks])
			rt.pump_queue()
		elseif event == "p" then
			rt.pump_queue()
		else
			local id = tonumber(event)
			deliver[id](event)
			if source.pending ~= tasks[id] then
				observers[id]()
			end
		end
	end
	local resolved = 0
	for id, task in ipairs(tasks) do
		if task.state == "resolved" then
			resolved = resolved + 2 ^ (id - 1)
		elseif id == #tasks and row[3] == "loading" then
			assert(task.state == "pending")
		else
			assert(task.state == "cancelled")
		end
	end
	assert(
		source.phase == row[3] and (source.value or "0") == row[4] and resolved == tonumber(row[5]),
		("got %s %s %d"):format(source.phase, tostring(source.value), resolved)
	)
	rt.unmount_derive(source)
	rt.pump_queue()
end

function protocol.check_queue(module, rt, row)
	local store = module.Draft(row[2])
	local stop = store.subscribe(function() end)
	local tasks = {}
	for event in row[2]:gmatch(".") do
		if event == "s" then
			tasks[#tasks + 1] = store.save(#tasks + 1)
		elseif event == "u" then
			stop()
			stop = store.subscribe(function() end)
		elseif event == "r" or event == "f" then
			protocol.finish(event)
		else
			rt.cancel_task(tasks[tonumber(event)])
		end
		rt.pump_queue()
	end
	local mask = 0
	for id, task in ipairs(tasks) do
		if task.state == "pending" then
			mask = mask + 2 ^ (id - 1)
		end
	end
	assert(
		store.saved == tonumber(row[3])
			and store.preview == tonumber(row[4])
			and mask == tonumber(row[5])
			and store.busy == (mask ~= 0),
		("got %d %d %d %s"):format(store.saved, store.preview, mask, tostring(store.busy))
	)
	stop()
	rt.pump_queue()
end

function protocol.start(done)
	protocol.finish = done
	return function() end
end

if arg[4] then
	package.loaded.vex_protocol = protocol
	run_async_case(
		"async_protocol_bfs",
		[[extern "vex_protocol"
  async function start() -> Text
end
export store Draft(id: Text)
  state saved: Number = 0
  state preview: Number = 0
  derive busy: Bool = save.pending
  async (queue) function save(n: Number) -> Error?
    preview = n
    defer on_cancel do preview = saved end
    const result = await start()
    if result == "f" then
      preview = saved
      return Error("write failed")
    end
    saved = n
    return none
  end
end
]],
		function(module, rt)
			local counts = { D = 0, Q = 0 }
			for line in io.lines(arg[4]) do
				local row = vim.split(line, " ", { plain = true })
				local ok, err = pcall(function()
					if row[1] == "D" then
						protocol.check_derive(rt, row)
					else
						protocol.check_queue(module, rt, row)
					end
				end)
				assert(ok, line .. ": " .. tostring(err))
				counts[row[1]] = counts[row[1]] + 1
			end
			assert(counts.D == 3783 and counts.Q == 121, "unexpected protocol coverage")
			print(("  BFS: %d derive, %d queue transitions"):format(counts.D, counts.Q))
		end
	)
	package.loaded.vex_protocol = nil
end

run_async_case(
	"keyed_store_lifecycle",
	[[export store Session(id: Text)
  state label: Text = id
  state count: Number = 0
  state mounts: Number = 0
  state stops: Number = 0
  derive doubled = count * 2
  on mount mounts += 1 end
  on unmount stops += 1 end
  function bump() count += 1 end
  async function later()
    await yield_now()
    count += 10
  end
end
export function busy(id: Text) -> Bool return Session(id).later.pending end
export function bump_key(id: Text) -> Number
  Session(id).bump()
  return Session(id).doubled
end
]],
	function(module, scheduler)
		local a = module.Session("a")
		local b = module.Session("b")
		assert(a == module.Session("a") and a.label == "a" and b.label == "b")
		local first = a.subscribe(function() end)
		local second = a.subscribe(function() end)
		local other = b.subscribe(function() end)
		assert(a.mounts == 1 and b.mounts == 1)
		assert(module.bump_key("a") == 2 and b.count == 0)
		first()
		assert(a.stops == 0)
		a.later()
		assert(module.busy("a") and not module.busy("b"))
		b.later()
		second()
		scheduler.pump_queue()
		assert(a.stops == 1 and a.count == 1 and b.count == 10 and b.stops == 0)
		other()
		assert(b.stops == 1)
	end
)

run_async_case(
	"async_action_modes",
	[[export store Jobs
  state total: Number = 0
  state cleaned: Number = 0
  state preview: Number = 0
  async function preview_save(n: Number)
    const previous = preview
    preview = n
    const _, err = await save(n)
    if let failure = err then preview = previous end
  end
  async function once(n: Number) -> Number
    await yield_now()
    total = total * 10 + n
    return n
  end
  async (queue) function save(n: Number) -> Number, Error?
    await yield_now()
    if n < 0 then return none, Error("negative") end
    total = total * 10 + n
    return n, none
  end
  async (latest) function search(n: Number)
    defer on_cancel do
      cleaned += 1
    end
    await yield_now()
    total = total * 10 + n
  end
  async (drop) function verify() -> Error?
    await yield_now()
    return Error("denied")
  end
  derive denied: Bool = verify.error != none
  derive busy: Bool = once.pending or save.pending or search.pending
  derive failed: Bool = save.error != none
  function reset() save.reset() end
end
export async function run(n: Number) -> Number
  return await Jobs.once(n)
end
export async function save_result(n: Number) -> Number
  const value, err = await Jobs.save(n)
  if let e = err then return -1 end
  return value ?? 0
end
export function busy() -> Bool return Jobs.save.pending end
export function clear() Jobs.save.reset() end
]],
	function(module, scheduler)
		local store = module.Jobs
		local stop = store.subscribe(function() end)
		local t = store.once(1)
		assert(store.busy and t == store.once(9))
		scheduler.pump_queue()
		assert(not store.busy and store.total == 1 and t.val == 1)
		local one = store.save(2)
		local skipped = store.save(8)
		local two = store.save(3)
		scheduler.cancel_task(skipped)
		local three = store.save(-1)
		scheduler.pump_queue()
		assert(store.total == 123 and one.val == 2 and two.val == 3)
		assert(three.err_val.message == "negative" and store.failed and not store.busy)
		store.reset()
		assert(not store.failed)
		local first = store.search(4)
		store.search(5)
		assert(first.state == "cancelled" and store.cleaned == 1)
		scheduler.pump_queue()
		assert(store.total == 1235 and not store.busy)
		local single = module.run(6)
		scheduler.pump_queue()
		assert(single.val == 6)
		local good = module.save_result(7)
		local bad = module.save_result(-1)
		assert(module.busy())
		scheduler.pump_queue()
		assert(good.val == 7 and bad.val == -1 and store.failed)
		module.clear()
		assert(not store.failed and not module.busy())
		local failure = store.verify()
		scheduler.pump_queue()
		assert(failure.err_val.message == "denied" and store.denied)
		local trial = store.preview_save(-1)
		assert(store.preview == -1)
		scheduler.pump_queue()
		assert(trial.state == "resolved" and store.preview == 0)
		local late = store.save(6)
		local queued = store.save(7)
		stop()
		scheduler.pump_queue()
		assert(late.state == "cancelled" and queued.state == "cancelled" and store.total == 123567)
	end
)

-- 10. Milestone 2: Built-in editor-agnostic `editor` store (`opaque BufferId`, diagnostics, jump, autocmd teardown)
run_case(
	"builtin_editor_store",
	[[export store DiagStore
  state count: Number = 0
  state first_msg: Text = ""

  on mount, editor.diagnostics_changed
    const ds = editor.diagnostics
    count = ds.len
    if ds.len > 0 then
      first_msg = ds[0].message
    else
      first_msg = ""
    end
  end

  function jump_first()
    const ds = editor.diagnostics
    if ds.len > 0 then
      const d = ds[0]
      editor.jump(d.buffer, d.line, d.col)
    end
  end
end

export function read_buf_info() -> Text
  const b = editor.buffer
  const c = editor.cursor
  return format("%s:%d:%d", b.filetype, c.line, c.col)
end
]],
	function(bc, lua)
		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "line one", "line two", "line three" })
		vim.bo[buf].filetype = "vex"
		vim.api.nvim_win_set_buf(0, buf)
		vim.api.nvim_win_set_cursor(0, { 1, 0 })

		local ns = vim.api.nvim_create_namespace("vex_test_diag")
		vim.diagnostic.set(ns, buf, {
			{ lnum = 2, col = 4, severity = vim.diagnostic.severity.ERROR, message = "type mismatch" },
		})

		assert_same("read_buf_info", bc.read_buf_info(), lua.read_buf_info(), "vex:1:0")

		for _, pair in ipairs({ { "ljbc", bc }, { "nvim", lua } }) do
			local label, mod = pair[1], pair[2]
			vim.api.nvim_win_set_cursor(0, { 1, 0 })
			local unsub = mod.DiagStore.subscribe(function() end)
			assert(
				mod.DiagStore.count == 1 and mod.DiagStore.first_msg == "type mismatch",
				label .. " diag mount failed"
			)
			local aus = vim.api.nvim_get_autocmds({ group = "VexStore_DiagStore" })
			assert(#aus == 1, label .. " expected 1 DiagnosticChanged autocmd")

			mod.DiagStore.jump_first()
			local pos = vim.api.nvim_win_get_cursor(0)
			assert(pos[1] == 3 and pos[2] == 4, label .. " jump_first cursor mismatch: " .. vim.inspect(pos))

			unsub()
			local ok_g = pcall(vim.api.nvim_get_autocmds, { group = "VexStore_DiagStore" })
			assert(not ok_g, label .. " leaked VexStore_DiagStore augroup after unmount")
		end

		vim.diagnostic.reset(ns, buf)
		vim.api.nvim_buf_delete(buf, { force = true })
	end
)

-- 11. Milestone 3: Pure SVG (<defs>, <use>, composable view, literal "if"/"for"/"match" inside <text>)
run_case(
	"svg_pure_defs_and_text_keywords",
	[[view StatusRow(label: Text, ok: Bool)
  <g direction="row">
    <use href="#dot" fill={if ok then "#9ece6a"  else  "#f7768e" end} />
    <text>{label}</text>
  </g>
end

export view SummaryCard(count: Number)
  <svg>
    <defs>
      <circle id="dot" cx="8" cy="8" r="5" />
    </defs>
    <text font-weight="bold">if match for count: {count}</text>
    <StatusRow label="compiler" ok={true} />
    <StatusRow label="lint" ok={false} />
  </svg>
end
]],
	function(bc, lua)
		local p_bc = bc.SummaryCard.project({ count = 3 })
		local p_lua = lua.SummaryCard.project({ count = 3 })
		assert_same("svg lines", p_bc.lines, p_lua.lines, {
			"if match for count: 3",
			"● compiler",
			"● lint",
		})
		assert(#p_bc.spans == #p_lua.spans and #p_bc.spans >= 3, "expected highlight spans from fill & font-weight")
	end
)

-- 12. Milestone 3: Zero-Lua statusline plugin (split windows, reload safety, 0 duplicate autocmds)
run_case(
	"zero_lua_statusline_plugin",
	[[export statusline MainStatus
  <svg>
    <text>
      <tspan fill="#7aa2f7" font-weight="bold">{editor.buffer.name}</tspan>
      <tspan fill="#e0af68">{if editor.buffer.modified then " [+]"  else  "" end}</tspan>
      <tspan fill="#a9b1d6"> {editor.cursor.line}:{editor.cursor.col}</tspan>
    </text>
  </svg>
end
]],
	function(bc, lua)
		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_name(buf, "/tmp/vex_sl_test.vex")
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "alpha", "beta", "gamma" })
		vim.api.nvim_win_set_buf(0, buf)
		vim.api.nvim_win_set_cursor(0, { 2, 3 })

		for _, pair in ipairs({ { "ljbc", bc }, { "nvim", lua } }) do
			local label, mod = pair[1], pair[2]
			local h1 = mod.MainStatus.activate()
			local eval1 = vim.api.nvim_eval_statusline(vim.o.statusline, { winid = vim.api.nvim_get_current_win() }).str
			assert(eval1:find("vex_sl_test.vex", 1, true), label .. " missing buf name: " .. eval1)
			assert(eval1:find("2:3", 1, true), label .. " missing cursor: " .. eval1)

			-- Reload: second activate replaces first; stale h1.deactivate() must be a harmless no-op!
			local h2 = mod.MainStatus.activate()
			h1.deactivate()
			assert(
				vim.o.statusline:find("__VEX_STATUSLINES.MainStatus", 1, true),
				label .. " stale deactivate clobbered statusline"
			)
			local aus = vim.api.nvim_get_autocmds({ group = "VexStatusline_MainStatus" })
			assert(#aus == 5, label .. " expected exact 5 autocmds (no duplicates), got " .. #aus)

			h2.deactivate()
			local ok_g = pcall(vim.api.nvim_get_autocmds, { group = "VexStatusline_MainStatus" })
			assert(not ok_g, label .. " leaked statusline augroup")
		end
		vim.api.nvim_buf_delete(buf, { force = true })
	end
)

-- 13. Milestone 3: Zero-Lua reactive store + popup + debounced <input> + timer + jump + 0-leak close
run_case(
	"zero_lua_reactive_popup_input_and_timer",
	[[export store NoteStore
  state tag: Text = "v1"

  function bump(next: Text)
    tag = next
  end
end

export popup DiagBoard(key: "<leader>vx", command: "VexDiagBoard", width: 64, height: 10, border: "rounded")
  state query: Text = ""
  state ticks: Number = 0
  state change_fires: Number = 0

  timer pulse every 15 when ticks < 2
    ticks += 1
  end

  derive matched: List<EditorDiagnostic> = do
    let out: List<EditorDiagnostic> = []
    for d in editor.diagnostics do
      if len(query) > 0 and !contains(lower(d.message), lower(query)) then
        continue
      end
      out.push(d)
    end
    out
  end

  <svg>
    <input
      value={query}
      debounce={25}
      placeholder="Filter..."
      prompt="> "
      on:change={do
        query = value
        change_fires += 1
      end}
    />
    <text font-weight="bold">Board [{NoteStore.tag}] ticks={ticks} matches={matched.len}</text>
    for d in matched key d.line do
      <text fill="#f7768e" on:activate={editor.jump(d.buffer, d.line, d.col)}>
        L{d.line}:{d.col} {d.message}
      </text>
    end
  </svg>
end
]],
	function(bc, lua)
		local src_buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_lines(src_buf, 0, -1, false, { "one", "two", "three", "four" })
		vim.api.nvim_win_set_buf(0, src_buf)
		local ns = vim.api.nvim_create_namespace("vex_m3_diag")
		vim.diagnostic.set(ns, src_buf, {
			{ lnum = 1, col = 2, severity = vim.diagnostic.severity.ERROR, message = "alpha failure" },
			{ lnum = 3, col = 1, severity = vim.diagnostic.severity.WARN, message = "beta warning" },
		})

		for _, pair in ipairs({ { "ljbc", bc }, { "nvim", lua } }) do
			local label, mod = pair[1], pair[2]
			local h = mod.DiagBoard.open()
			assert(h.mounted and vim.api.nvim_win_is_valid(h.win), label .. " popup did not open")
			assert(h.input_buf and vim.api.nvim_buf_is_valid(h.input_buf), label .. " input buffer missing")

			local lines1 = vim.api.nvim_buf_get_lines(h.buf, 0, -1, false)
			assert(
				lines1[2]:find("Board [v1]", 1, true) and lines1[2]:find("matches=2", 1, true),
				label .. " initial render bad: " .. vim.inspect(lines1)
			)

			-- Reactive store update automatically patches popup buffer!
			mod.NoteStore.bump("v2")
			local lines2 = vim.api.nvim_buf_get_lines(h.buf, 0, -1, false)
			assert(
				lines2[2]:find("Board [v2]", 1, true),
				label .. " reactive store patch failed: " .. vim.inspect(lines2)
			)

			-- Debounced input: 3 rapid edits collapse into 1 on:change firing after 25ms!
			vim.api.nvim_buf_set_lines(h.input_buf, 0, -1, false, { "b" })
			vim.api.nvim_exec_autocmds("TextChangedI", { buffer = h.input_buf })
			vim.api.nvim_buf_set_lines(h.input_buf, 0, -1, false, { "be" })
			vim.api.nvim_exec_autocmds("TextChangedI", { buffer = h.input_buf })
			vim.api.nvim_buf_set_lines(h.input_buf, 0, -1, false, { "beta" })
			vim.api.nvim_exec_autocmds("TextChangedI", { buffer = h.input_buf })

			local done = vim.wait(250, function()
				return h.state.query == "beta" and h.state.ticks == 2
			end, 10)
			assert(
				done,
				label
					.. " debounced input or timer did not settle: query="
					.. tostring(h.state.query)
					.. " ticks="
					.. tostring(h.state.ticks)
			)
			assert(
				h.state.change_fires == 1,
				label .. " debounce failed: expected 1 fire, got " .. tostring(h.state.change_fires)
			)

			local lines3 = vim.api.nvim_buf_get_lines(h.buf, 0, -1, false)
			assert(lines3[2]:find("matches=1", 1, true), label .. " filter failed: " .. vim.inspect(lines3))
			assert(lines3[3]:find("beta warning", 1, true), label .. " filtered row missing: " .. vim.inspect(lines3))

			-- Verify timer stopped cleanly when `when ticks < 2` became false
			assert(h.timers.pulse == nil, label .. " timer did not stop when guard turned false")

			-- Closing main popup window directly (like `:q` / `<C-w>c`) must auto-run handle.close()!
			local pop_win = h.win
			local inp_win = h.input_win
			local pop_buf = h.buf
			local inp_buf = h.input_buf
			vim.api.nvim_win_close(pop_win, true)
			assert(not h.mounted, label .. " WinClosed did not trigger handle.close()")
			assert(not vim.api.nvim_win_is_valid(pop_win), label .. " leaked popup win")
			assert(not vim.api.nvim_win_is_valid(inp_win), label .. " leaked input win")
			assert(not vim.api.nvim_buf_is_valid(pop_buf), label .. " leaked popup buf")
			assert(not vim.api.nvim_buf_is_valid(inp_buf), label .. " leaked input buf")
			assert(h.debounce_timer == nil, label .. " leaked debounce timer")
			assert(next(h.timers) == nil, label .. " leaked timers after WinClosed")
			assert(mod.NoteStore._mounted == false, label .. " store remained mounted after WinClosed")
			mod.NoteStore.bump("v1")
		end

		-- Quick 500-render benchmark on .ljbc vs .lua statusline & popup
		local t0 = vim.uv.hrtime()
		for _ = 1, 500 do
			bc.DiagBoard.project()
		end
		local bc_us = (vim.uv.hrtime() - t0) / 1e3 / 500
		local t1 = vim.uv.hrtime()
		for _ = 1, 500 do
			lua.DiagBoard.project()
		end
		local lua_us = (vim.uv.hrtime() - t1) / 1e3 / 500
		io.stdout:write(
			string.format("    (500-render bench: ljbc=%.2f us/render, lua_oracle=%.2f us/render)\n", bc_us, lua_us)
		)

		vim.diagnostic.reset(ns, src_buf)
		vim.api.nvim_buf_delete(src_buf, { force = true })
	end
)

-- 14. Milestone 4: Multi-module `use`, cycle rejection, and single-file `--bundle` ljbc vs nvim
do
	local ok, err = pcall(function()
		local bdir = tmp_dir .. "/bundle_test"
		vim.fn.mkdir(bdir, "p")

		local function write_f(rel, text)
			local p = bdir .. "/" .. rel
			local f = assert(io.open(p, "wb"))
			f:write(text)
			f:close()
			return p
		end

		write_f(
			"shared.vex",
			[[enum Level: Text ok, warn end
struct Badge label: Text, level: Level end

function secret() -> Number return 42 end

export function format_badge(b: Badge) -> Text
  return format("[%s] %s", b.level, b.label)
end

export view BadgeRow(badge: Badge)
  <g direction="row">
    <text fill={if badge.level == .ok then "#9ece6a"  else  "#e0af68" end}>{format_badge(badge)}</text>
  </g>
end
]]
		)

		local p_a = write_f(
			"alpha.vex",
			[[use ./shared { Level, Badge, format_badge, BadgeRow }

export view AlphaView()
  <svg>
    <BadgeRow badge={Badge { label: "build", level: .ok }} />
  </svg>
end
]]
		)

		local p_b = write_f(
			"beta.vex",
			[[use ./shared

export function make_text() -> Text
  return format_badge(Badge { label: "check", level: .warn })
end
]]
		)

		-- Bundle both into ONE .ljbc file and ONE .lua oracle file
		local bc_bundle = bdir .. "/dist.ljbc"
		local lua_bundle = bdir .. "/dist.lua"
		local r1 = vim.system({ vex_bin, "--bundle", "--emit", "ljbc", "-o", bc_bundle, p_a, p_b }):wait()
		assert(r1.code == 0 and r1.signal == 0, "bundle ljbc failed: " .. tostring(r1.stderr))
		local r2 = vim.system({ vex_bin, "--bundle", "--emit", "nvim", "-o", lua_bundle, p_a, p_b }):wait()
		assert(r2.code == 0 and r2.signal == 0, "bundle nvim failed: " .. tostring(r2.stderr))

		local f1 = assert(io.open(bc_bundle, "rb"))
		local b_bytes = f1:read("*a")
		f1:close()
		local f2 = assert(io.open(lua_bundle, "rb"))
		local l_src = f2:read("*a")
		f2:close()

		local t0 = vim.uv.hrtime()
		local bun_bc = assert(load(b_bytes, "@dist.ljbc", "b"))()
		local load_ms = (vim.uv.hrtime() - t0) / 1e6
		local bun_lua = assert(load(l_src, "@dist.lua", "t"))()

		assert_same(
			"bundle alpha lines",
			bun_bc.alpha.AlphaView.project().lines,
			bun_lua.alpha.AlphaView.project().lines,
			{ "[ok] build" }
		)
		assert_same("bundle beta function", bun_bc.beta.make_text(), bun_lua.beta.make_text(), "[warn] check")
		io.stdout:write(string.format("    (2-module dist.ljbc: %d B, load+init=%.3f ms)\n", #b_bytes, load_ms))

		-- Verify cyclic import rejection
		local cyc_a = write_f("cyc_a.vex", "use ./cyc_b\nexport function a() -> Number return 1 end\n")
		write_f("cyc_b.vex", "use ./cyc_a\nexport function b() -> Number return 2 end\n")
		local r_cyc = vim.system({ vex_bin, "--check", cyc_a }):wait()
		assert(
			r_cyc.code ~= 0 and tostring(r_cyc.stderr):find("cyclic import", 1, true),
			"expected cyclic import error, got: " .. tostring(r_cyc.stderr)
		)

		-- Verify non-exported symbol rejection
		local bad_imp = write_f("bad_imp.vex", "use ./shared { secret }\nexport function x() -> Number return 1 end\n")
		local r_bad = vim.system({ vex_bin, "--check", bad_imp }):wait()
		assert(
			r_bad.code ~= 0 and tostring(r_bad.stderr):find("does not export", 1, true),
			"expected export error, got: " .. tostring(r_bad.stderr)
		)
	end)
	if ok then
		pass("multi_module_use_and_bundle")
	else
		fail("multi_module_use_and_bundle", tostring(err))
	end
end

-- ============================================================================
-- Suite 15: Store in-place reactivity, atomic rollback, integer/NaN indexing,
--           and cross-chunk statusline owner teardown
-- ============================================================================
do
	local ok, err = pcall(function()
		local bc, lua = compile_both(
			"review_fixes",
			[[export store S
  state count: Number = 0
  state xs: List<Number> = [1]
  derive n: Number = xs.len

  function add()
    xs.push(2)
  end

  function set_first(v: Number)
    xs[0] = v
  end

  function pop_last() -> Number?
    return xs.pop()
  end

  function fail_after_write()
    count = 99
    xs.push(42)
    let bad = xs[99]
    count = bad
  end
end

export function index_checked(i: Number) -> Number
  const xs: List<Number> = [10, 20, 30]
  return xs[i]
end

export function index_opt(i: Number) -> Number?
  const xs: List<Number> = [10, 20, 30]
  return xs.get(i)
end

export function index_set_bad(i: Number)
  let xs: List<Number> = [10, 20, 30]
  xs[i] = 99
end

export statusline DualChunkBar
  <svg>
    <text>{editor.buffer.name}</text>
  </svg>
end
]]
		)

		-- 1) In-place List push/index-set/pop on store state triggers derives + notifications
		for _, pair in ipairs({ { "ljbc", bc }, { "lua", lua } }) do
			local tag, mod = pair[1], pair[2]
			local notes = 0
			local unsub = mod.S.subscribe(function()
				notes = notes + 1
			end)
			assert(mod.S.n == 1, tag .. " initial n")
			mod.S.add()
			assert(#mod.S.xs == 2 and mod.S.n == 2, tag .. " push updates derive n")
			assert(notes == 1, tag .. " push notified subscriber: " .. tostring(notes))

			mod.S.set_first(77)
			assert(mod.S.xs[1] == 77, tag .. " index set mutated xs[0]")
			assert(notes == 2, tag .. " index set notified subscriber")

			local popped = mod.S.pop_last()
			assert(popped == 2 and mod.S.n == 1, tag .. " pop updated derive n")
			assert(notes == 3, tag .. " pop notified subscriber")

			-- 5) Action writing state then failing OOB rolls back completely with 0 notifications
			local ok_fail, err_fail = pcall(mod.S.fail_after_write)
			assert(not ok_fail and tostring(err_fail):find("out of bounds", 1, true), tag .. " expected OOB failure")
			assert(mod.S.count == 0, tag .. " count rolled back after error, got " .. tostring(mod.S.count))
			assert(#mod.S.xs == 1 and mod.S.xs[1] == 77 and mod.S.n == 1, tag .. " xs rolled back after error")
			assert(notes == 3, tag .. " failed action must not notify subscribers, got " .. tostring(notes))
			unsub()
		end

		-- 3) Non-integer (0.5) and NaN / Inf list indexing behave identically in ljbc and lua
		local nan = 0 / 0
		local inf = 1 / 0
		for _, bad_i in ipairs({ 0.5, -0.5, nan, inf, -inf }) do
			local ok_b, err_b = pcall(bc.index_checked, bad_i)
			local ok_l, err_l = pcall(lua.index_checked, bad_i)
			assert(
				not ok_b and tostring(err_b):find("out of bounds", 1, true),
				"ljbc must reject bad index " .. tostring(bad_i)
			)
			assert(
				not ok_l and tostring(err_l):find("out of bounds", 1, true),
				"lua must reject bad index " .. tostring(bad_i)
			)

			local ok_sb = pcall(bc.index_set_bad, bad_i)
			local ok_sl = pcall(lua.index_set_bad, bad_i)
			assert(not ok_sb and not ok_sl, "both backends must reject bad index assignment " .. tostring(bad_i))

			assert_same("index_opt " .. tostring(bad_i), bc.index_opt(bad_i), lua.index_opt(bad_i), nil)
		end
		assert_same("index_checked valid", bc.index_checked(1), lua.index_checked(1), 20)
		assert_same("index_opt valid", bc.index_opt(2), lua.index_opt(2), 30)

		-- 4) Cross-chunk statusline reload (loading same compiled file twice like dofile):
		--    activate A -> activate B -> A.deactivate() must NOT disable B, and B.deactivate() restores original!
		local sl_path = tmp_dir .. "/dual_sl.vex"
		local sf = assert(io.open(sl_path, "wb"))
		sf:write([[export statusline CrossChunkBar
  <svg>
    <text>{editor.buffer.name}</text>
  </svg>
end
]])
		sf:close()

		for _, mode in ipairs({ "ljbc", "nvim" }) do
			local out_file = tmp_dir .. "/dual_sl_" .. mode .. (mode == "ljbc" and ".ljbc" or ".lua")
			local r = vim.system({ vex_bin, "--emit", mode, "-o", out_file, sl_path }):wait()
			assert(r.code == 0, "compile dual_sl " .. mode .. " failed: " .. tostring(r.stderr))

			local orig_sl = "ORIGINAL_SL_" .. mode
			vim.o.statusline = orig_sl

			local chunk_a = assert(loadfile(out_file, mode == "ljbc" and "b" or "t"))()
			local chunk_b = assert(loadfile(out_file, mode == "ljbc" and "b" or "t"))()

			local h_a = chunk_a.CrossChunkBar.activate()
			local active_sl = vim.o.statusline
			assert(active_sl:find("CrossChunkBar", 1, true), mode .. " A activated")

			local h_b = chunk_b.CrossChunkBar.activate()
			assert(vim.o.statusline == active_sl, mode .. " B activated")

			h_a.deactivate()
			assert(
				vim.o.statusline == active_sl,
				mode .. " stale A.deactivate() must NOT clobber B (got " .. vim.o.statusline .. ")"
			)
			local aucs_after_a = vim.api.nvim_get_autocmds({ group = "VexStatusline_CrossChunkBar" })
			assert(#aucs_after_a > 0, mode .. " stale A.deactivate() must NOT delete B augroup")

			h_b.deactivate()
			assert(
				vim.o.statusline == orig_sl,
				mode .. " B.deactivate() must restore original statusline (got " .. vim.o.statusline .. ")"
			)
		end
	end)
	if ok then
		pass("review_soundness_and_lifecycle_fixes")
	else
		fail("review_soundness_and_lifecycle_fixes", tostring(err))
	end
end

-- 14. JSX-style SVG composition: `children: Children`, `<>...</>` fragments, and inline control flow in `<text>`
run_case(
	"jsx_svg_children_fragments_and_text_control_flow",
	[[export struct SpanItem
  text: Text
  hl: Text?
end

export view KeyHint(lhs: Text, label: Text)
  <>
    <tspan fill="UiAccent">{lhs}</tspan>
    <tspan fill="UiMuted">{label}</tspan>
  </>
end

export view Card(title: Text, children: Children)
  <g>
    <text fill="UiTitle">{title}</text>
    {children}
  </g>
end

export view Composed(title: Text, badge: Text?, spans: List<SpanItem>)
  <svg>
    <Card title={title}>
      <text>
        {<>if let b = badge then
        <tspan fill="UiWarn">{format("[%s] ", b)}</tspan>
        end
        for sp in spans do
        <tspan fill={sp.hl}>{sp.text}</tspan>
        end</>}
      </text>
      <text>
        <KeyHint lhs="d" label=" revoke   " />
        <KeyHint lhs="q" label=" close" />
      </text>
    </Card>
  </svg>
end
]],
	function(bc, lua)
		local props = {
			title = "Permissions",
			badge = "WARN",
			spans = {
				{ text = "allow ", hl = "UiAccent" },
				{ text = "git", hl = nil },
			},
		}
		local pb = bc.Composed.project(props)
		local pl = lua.Composed.project(props)
		assert_same("composed lines", pb.lines, pl.lines, {
			"Permissions",
			"[WARN] allow git",
			"d revoke   q close",
		})
		assert_same("composed spans", pb.spans, pl.spans, {
			{ line = 1, col_start = 0, col_end = 11, hl = "UiTitle" },
			{ line = 2, col_start = 0, col_end = 7, hl = "UiWarn" },
			{ line = 2, col_start = 7, col_end = 13, hl = "UiAccent" },
			{ line = 3, col_start = 0, col_end = 1, hl = "UiAccent" },
			{ line = 3, col_start = 1, col_end = 11, hl = "UiMuted" },
			{ line = 3, col_start = 11, col_end = 12, hl = "UiAccent" },
			{ line = 3, col_start = 12, col_end = 18, hl = "UiMuted" },
		})

		local props2 = { title = "Empty", badge = nil, spans = {} }
		local pb2 = bc.Composed.project(props2)
		local pl2 = lua.Composed.project(props2)
		assert_same("composed none badge lines", pb2.lines, pl2.lines, {
			"Empty",
			"",
			"d revoke   q close",
		})
	end
)

-- 14b. End-syntax SVG child controls without legacy braces
run_case(
	"svg_end_child_controls",
	[[
export enum DisplayMode
  compact
  full
end

export view EndControls(show: Bool, items: List<Text>)
  const mode: DisplayMode = if show then .compact else .full end
  <svg>
    if show then
      <text>visible</text>
    else
      <text>hidden</text>
    end
    if true then
      <text>always</text>
    end
    if false then
      <text>never</text>
    else
      <text>never-else</text>
    end
    for item in items key item do
      <text>{item}</text>
    end
    match mode
      case .compact => do
        <text>compact</text>
      end
      case .full => do
        <text>full</text>
      end
    end
  </svg>
end
]],
	function(bc, lua)
		local pb = bc.EndControls.project({ show = true, items = { "a", "b" } })
		local pl = lua.EndControls.project({ show = true, items = { "a", "b" } })
		assert_same("svg end controls visible", pb.lines, pl.lines, {
			"visible",
			"always",
			"never-else",
			"a",
			"b",
			"compact",
		})
		local pb2 = bc.EndControls.project({ show = false, items = { "x" } })
		local pl2 = lua.EndControls.project({ show = false, items = { "x" } })
		assert_same("svg end controls hidden", pb2.lines, pl2.lines, {
			"hidden",
			"always",
			"never-else",
			"x",
			"full",
		})
	end
)

-- 14c. SVG text tags keep line-initial control prose literal and preserve interpolation/record braces
run_case(
	"svg_text_literal_control_prose_and_record_braces",
	[[
export struct Tag
  name: Text
end

export view Prose(title: Text)
  <svg>
    <text>
      end
    </text>
    <text>
      else
    </text>
    <text>
      if you want then
    </text>
    <text>
      for the win do
    </text>
    <text>
      match case
    </text>
    <text>
      {title}
    </text>
    <text>
      {Tag { name: title }.name}
    </text>
  </svg>
end
]],
	function(bc, lua)
		local pb = bc.Prose.project({ title = "ok" })
		local pl = lua.Prose.project({ title = "ok" })
		assert_same("literal control prose lines", pb.lines, pl.lines, {
			"end",
			"else",
			"if you want then",
			"for the win do",
			"match case",
			"ok",
			"ok",
		})
	end
)

run_case(
	"struct_defaults_and_omitted_none_fields",
	[[const DEFAULT_STYLE: Text = "minimal"

export struct WinConfig
  relative: Text = "editor"
  width: Number = 24
  height: Number = 4
  row: Number = 1
  col: Number = 1
  style: Text = DEFAULT_STYLE
  border: Text? = "rounded"
  title: Text? = none
  footer: Text? = none
  zindex: Number? = none
  focusable: Bool? = none
end

export struct Bag
  items: List<Number> = []
  meta: Map<Text, Number> = Map {}
  tag: Text? = none
end

export struct Pair
  a: Number = 0
  b: Number = 0
end

export struct Node
  value: Number = 1
  next: Node? = Node { next: none }
end

export function make_node() -> Node
  return Node {}
end

export function make_default_win() -> WinConfig
  return WinConfig {}
end

export function make_sparse_win() -> WinConfig
  return WinConfig { width: 18, height: 3, border: none }
end

export function make_dynamic_none(flag: Bool) -> WinConfig
  let maybe: Text? = if flag then "single" else none end
  return WinConfig { border: maybe }
end

export function fresh_bags() -> List<Number>
  let x = Bag {}
  let y = Bag {}
  x.items.push(42)
  x.meta["k"] = 7
  const y_k = y.meta["k"] ?? 0
  return [x.items.len, y.items.len, y_k]
end

export function struct_eq_check() -> Bool
  const a = WinConfig { width: 18, height: 3, border: none }
  const b = WinConfig { width: 18, height: 3, border: none, title: none, footer: none }
  const c = WinConfig { width: 18, height: 3 }
  return (a == b) and (a != c)
end

export function side_effect_order() -> List<Number>
  let log: List<Number> = []
  const record = function(n: Number) -> Number
    log.push(n)
    return n
  end
  const p = Pair { b: record(1), a: record(2) }
  return [log[0], log[1], p.a, p.b]
end

export function dynamic_side_effect_none() -> List<Number>
  let calls = 0
  const compute_title = function() -> Text?
    calls += 1
    return none
  end
  const w = WinConfig { title: compute_title() }
  const absent = if let _ = w.title then 0 else 1 end
  return [calls, absent]
end
]],
	function(bc, lua)
		local function sorted_keys(tbl)
			local out = {}
			for k in pairs(tbl) do
				out[#out + 1] = k
			end
			table.sort(out)
			return out
		end

		local dw_b, dw_l = bc.make_default_win(), lua.make_default_win()
		assert_same("default win keys", sorted_keys(dw_b), sorted_keys(dw_l), {
			"border",
			"col",
			"height",
			"relative",
			"row",
			"style",
			"width",
		})
		assert_same("default win border", dw_b.border, dw_l.border, "rounded")
		assert_same("default win title nil", dw_b.title, dw_l.title, nil)

		local sw_b, sw_l = bc.make_sparse_win(), lua.make_sparse_win()
		assert_same("sparse win keys (border: none omitted)", sorted_keys(sw_b), sorted_keys(sw_l), {
			"col",
			"height",
			"relative",
			"row",
			"style",
			"width",
		})
		assert_same("sparse win width", sw_b.width, sw_l.width, 18)
		assert_same("sparse win border nil", sw_b.border, sw_l.border, nil)

		for _, pair in ipairs({ { "ljbc", sw_b }, { "nvim", sw_l } }) do
			local buf = vim.api.nvim_create_buf(false, true)
			local win = vim.api.nvim_open_win(buf, false, pair[2])
			assert(vim.api.nvim_win_is_valid(win), pair[1] .. " nvim_open_win failed")
			local got = vim.api.nvim_win_get_config(win)
			assert(got.width == 18 and got.height == 3, pair[1] .. " wrong win size")
			vim.api.nvim_win_close(win, true)
			vim.api.nvim_buf_delete(buf, { force = true })
		end

		local dn0_b, dn0_l = bc.make_dynamic_none(false), lua.make_dynamic_none(false)
		assert_same("dynamic none keys", sorted_keys(dn0_b), sorted_keys(dn0_l), {
			"col",
			"height",
			"relative",
			"row",
			"style",
			"width",
		})
		local dn1_b, dn1_l = bc.make_dynamic_none(true), lua.make_dynamic_none(true)
		assert_same("dynamic some border", dn1_b.border, dn1_l.border, "single")

		assert_same("fresh mutable defaults", bc.fresh_bags(), lua.fresh_bags(), { 1, 0, 0 })
		assert_same("struct eq with omitted none", bc.struct_eq_check(), lua.struct_eq_check(), true)
		assert_same("source-order evaluation", bc.side_effect_order(), lua.side_effect_order(), { 1, 2, 2, 1 })
		assert_same(
			"side effect returning none still runs",
			bc.dynamic_side_effect_none(),
			lua.dynamic_side_effect_none(),
			{ 1, 1 }
		)

		local n_b, n_l = bc.make_node(), lua.make_node()
		assert_same("finite self-nested default outer keys", sorted_keys(n_b), sorted_keys(n_l), { "next", "value" })
		assert_same("finite self-nested default inner keys", sorted_keys(n_b.next), sorted_keys(n_l.next), { "value" })
		assert_same("finite self-nested default inner value", n_b.next.value, n_l.next.value, 1)
		assert_same("finite self-nested default tail nil", n_b.next.next, n_l.next.next, nil)
	end
)

run_case(
	"direct_neovim_bindings",
	[[extern "vim.api"
  function nvim_get_current_buf() -> Number
  function nvim_buf_is_valid(buf: Number) -> Bool
end
extern "vim.uv"
  function now_ms() -> Number = "now"
end
struct Options
  buffer: Number
  silent: Bool = true
end
extern "vim.keymap"
  function set_keymap(mode: Text, lhs: Text, callback: function(), opts: Options) = "set"
end
export const initial = nvim_get_current_buf()
export function valid() -> Bool return nvim_buf_is_valid(initial) end
export function clock() -> Number return now_ms() end
export function install(lhs: Text, callback: function())
  set_keymap("n", lhs, callback, Options { buffer: initial })
end
export function make(offset: Number) -> function() -> Number
  return function() -> Number return nvim_get_current_buf() + offset end
end
]],
	function(bc, lua, _, bytes)
		assert(not bytes:find("extern_call", 1, true), "direct calls should not link the bridge")
		local buf = vim.api.nvim_get_current_buf()
		assert_same("initial buffer", bc.initial, lua.initial, buf)
		assert_same("valid buffer", bc.valid(), lua.valid(), true)
		assert(bc.clock() > 0 and lua.clock() > 0)
		assert_same("closure with cached binding", bc.make(7)(), lua.make(7)(), buf + 7)
		for _, mod in ipairs({ bc, lua }) do
			local lhs = "<Plug>(VexBindingTest)"
			local called = false
			mod.install(lhs, function()
				called = true
			end)
			local mapping = vim.fn.maparg(lhs, "n", false, true)
			vim.keymap.del("n", lhs, { buffer = buf })
			assert(mapping.buffer == 1 and mapping.silent == 1)
			mapping.callback()
			assert(called)
		end
	end
)

run_case(
	"mixed_checked_neovim_bindings",
	[[extern "vim.api" function nvim_get_current_buf() -> Number end
extern checked "vim.api" function incorrect_type() -> Text = "nvim_get_current_buf" end
export function current() -> Number return nvim_get_current_buf() end
export function invalid() -> Text return incorrect_type() end
]],
	function(bc, lua)
		assert_same("trusted beside checked", bc.current(), lua.current(), vim.api.nvim_get_current_buf())
		for _, mod in ipairs({ bc, lua }) do
			local ok, err = pcall(mod.invalid)
			assert(not ok and tostring(err):find("expected Text", 1, true), tostring(err))
		end
	end
)

vim.fn.delete(tmp_dir, "rf")
io.stdout:write(string.format("Vex differential suite (JIT %s): %d passed, %d failed\n", mode, passed, failed))
if failed > 0 then
	os.exit(1)
end
