-- Headless Neovim differential test harness:
-- Compiles every Vex fixture with BOTH `--emit ljbc` (LuaJIT 2.1 FR2 bytecode)
-- and `--emit nvim` (Lua source oracle), executes both under Neovim's LuaJIT VM,
-- and asserts identical results, native `.vex:line` tracebacks, and zero JIT aborts.

local vex_bin = assert(arg[1], 'usage: nvim -l vex_differential.lua <path-to-vex-bin>')

local tmp_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_dir, 'p')

local passed = 0
local failed = 0

local function fail(name, msg)
  failed = failed + 1
  io.stderr:write(string.format('FAIL [%s]: %s\n', name, msg))
end

local function pass(name)
  passed = passed + 1
  io.stdout:write(string.format('  OK [%s]\n', name))
end

local function deep_eq(a, b)
  if type(a) ~= type(b) then
    return false
  end
  if type(a) ~= 'table' then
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
  local src_path = tmp_dir .. '/' .. name .. '.vex'
  local bc_path = tmp_dir .. '/' .. name .. '.ljbc'
  local lua_path = tmp_dir .. '/' .. name .. '.lua'

  local f = assert(io.open(src_path, 'wb'))
  f:write(source)
  f:close()

  local r_bc = vim.system({ vex_bin, '--emit', 'ljbc', '-o', bc_path, src_path }):wait()
  assert(r_bc.code == 0, 'ljbc compile failed: ' .. (r_bc.stderr or ''))

  local r_lua = vim.system({ vex_bin, '--emit', 'nvim', '-o', lua_path, src_path }):wait()
  assert(r_lua.code == 0, 'nvim compile failed: ' .. (r_lua.stderr or ''))

  local f_bc = assert(io.open(bc_path, 'rb'))
  local bc_bytes = f_bc:read('*a')
  f_bc:close()

  local f_lua = assert(io.open(lua_path, 'rb'))
  local lua_src = f_lua:read('*a')
  f_lua:close()

  local fn_bc, err_bc = load(bc_bytes, '@' .. src_path, 'b')
  assert(fn_bc, 'LuaJIT failed to load ljbc: ' .. tostring(err_bc))

  local fn_lua, err_lua = load(lua_src, '@' .. lua_path, 't')
  assert(fn_lua, 'LuaJIT failed to load lua oracle: ' .. tostring(err_lua))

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
    error(string.format('%s mismatch: ljbc=%s vs nvim=%s', label, vim.inspect(a), vim.inspect(b)))
  end
  if expected ~= nil and not deep_eq(a, expected) then
    error(string.format('%s unexpected value: got=%s expected=%s', label, vim.inspect(a), vim.inspect(expected)))
  end
end

-- 1. Arithmetic, div(), control flow, continue/break, blocks, Lua 5.1 keywords as idents
run_case('core_logic_and_lua_keywords', [[
const BASE = 10

export fn compute(end: Number, goto: Number) -> Number {
  let local = BASE
  for i in 0..end {
    if i == 2 { continue }
    if i == 6 { break }
    local += i
  }
  const quotient = div(local + goto, 3)
  return quotient
}

export fn inclusive_sum(n: Number) -> Number {
  let sum = 0
  for i in 1..=n {
    sum += i
  }
  sum
}

export fn while_test(limit: Number) -> Number {
  let i = 0
  let acc = 0
  while i < limit {
    i += 1
    if i % 2 == 0 { continue }
    acc += i
  }
  acc
}
]], function(bc, lua)
  assert_same('compute(10, 5)', bc.compute(10, 5), lua.compute(10, 5), 9)
  assert_same('inclusive_sum(5)', bc.inclusive_sum(5), lua.inclusive_sum(5), 15)
  assert_same('while_test(6)', bc.while_test(6), lua.while_test(6), 9)
end)

-- 2. Structs, defaults, unit/Text/tagged enums, structural ==, exhaustive match
run_case('structs_enums_match', [[
enum Decision: Text { allow, ask, deny }

enum TurnState {
  idle,
  running(step: Text, count: Number),
  failed(msg: Text),
}

struct Rule {
  id: Number
  tool: Text
  decision: Decision = .ask
}

export fn describe(kind: Number) -> Text {
  const st: TurnState = if kind == 0 {
    .idle
  } else if kind == 1 {
    .running(step: "lint", count: 3)
  } else {
    .failed(msg: "boom")
  }
  match st {
    .idle => "idle",
    .running(s, n) => format("%s:%d", s, n),
    .failed(m) => format("err:%s", m),
  }
}

export fn check_eq() -> List<Bool> {
  const a = Rule { id: 1, tool: "bash" }
  const b = Rule { id: 1, tool: "bash", decision: .ask }
  const c = Rule { id: 2, tool: "bash", decision: .allow }
  const s1: TurnState = .idle
  const s2: TurnState = .running(step: "x", count: 4)
  const s3: TurnState = .running(step: "x", count: 4)
  const s4: TurnState = .running(step: "y", count: 4)
  return [a == b, a != c, s1 == .idle, s2 == s3, s2 != s4, s1 != s2]
}
]], function(bc, lua)
  assert_same('describe(0)', bc.describe(0), lua.describe(0), 'idle')
  assert_same('describe(1)', bc.describe(1), lua.describe(1), 'lint:3')
  assert_same('describe(2)', bc.describe(2), lua.describe(2), 'err:boom')
  assert_same('check_eq', bc.check_eq(), lua.check_eq(), { true, true, true, true, true, true })
end)

-- 3. Go-style (value, err) + try + Zig-style LIFO defer + narrowing
run_case('value_err_try_defer', [[
fn divide_checked(a: Number, b: Number) -> Number, Error? {
  if b == 0 {
    return none, Error("division by zero")
  }
  return a / b, none
}

export fn pipeline(a: Number, b: Number, log: List<Text>) -> Number, Error? {
  let mut_log: List<Text> = ["start"]
  defer mut_log.push("d1")
  defer mut_log.push("d2")
  const q = try divide_checked(a, b)
  return q * 2, none
}

export fn defer_order_on_ok_and_err(should_fail: Bool) -> List<Text> {
  let trace: List<Text> = []
  const run_inner = fn() -> Number, Error? {
    trace.push("enter")
    defer trace.push("first_defer")
    defer trace.push("second_defer")
    if should_fail {
      const _ = try divide_checked(1, 0)
    }
    const v, err = divide_checked(10, 2)
    if err != none {
      return none, err
    }
    trace.push(format("val=%d", v))
    return v, none
  }
  const v, err = run_inner()
  if err != none {
    trace.push(err.message)
  } else {
    trace.push(format("ok=%d", v))
  }
  trace
}
]], function(bc, lua)
  local v1, e1 = bc.pipeline(10, 2, {})
  local v2, e2 = lua.pipeline(10, 2, {})
  assert_same('pipeline ok val', v1, v2, 10)
  assert_same('pipeline ok err', e1, e2)

  local fv1, fe1 = bc.pipeline(10, 0, {})
  local fv2, fe2 = lua.pipeline(10, 0, {})
  assert_same('pipeline fail val', fv1, fv2)
  assert_same('pipeline fail err', fe1, fe2, { message = 'division by zero' })

  assert_same(
    'defer ok order',
    bc.defer_order_on_ok_and_err(false),
    lua.defer_order_on_ok_and_err(false),
    { 'enter', 'val=5', 'second_defer', 'first_defer', 'ok=5' }
  )
  assert_same(
    'defer try-err order',
    bc.defer_order_on_ok_and_err(true),
    lua.defer_order_on_ok_and_err(true),
    { 'enter', 'second_defer', 'first_defer', 'division by zero' }
  )
end)

-- 4. 0-based List<T> (bounds-checked [i], safe .get(i), .push, .pop, .slice, for i, x) + Map {}
run_case('lists_and_maps', [[
const COLORS: Map<Text, Text> = Map {
  "err": "#f7768e",
  "ok": "#9ece6a",
}

export fn list_ops() -> List<Number> {
  let xs: List<Number> = [10, 20, 30]
  xs.push(40)
  xs[1] = 25
  const popped = xs.pop() ?? -1
  const sliced = xs.slice(1, 3)
  const miss = xs.get(99) ?? -7
  let acc = 0
  for i, x in sliced {
    acc += i * 100 + x
  }
  return [xs[0], xs[1], popped, miss, acc, xs.len]
}

export fn map_ops(k: Text) -> Text {
  let m: Map<Text, Number> = Map { "a": 1, "b": 2 }
  m["c"] = 3
  let total = 0
  for mk, mv in m {
    total += mv
  }
  const col = COLORS[k] ?? "none"
  return format("%s:%d", col, total)
}

export fn oob_read() -> Number {
  const xs: List<Number> = [1, 2]
  return xs[5]
}
]], function(bc, lua, src_path)
  assert_same('list_ops', bc.list_ops(), lua.list_ops(), { 10, 25, 40, -7, 155, 3 })
  assert_same('map_ops err', bc.map_ops('err'), lua.map_ops('err'), '#f7768e:6')
  assert_same('map_ops miss', bc.map_ops('zzz'), lua.map_ops('zzz'), 'none:6')

  -- Verify OOB error AND native .vex:line traceback in ljbc!
  local ok_bc, err_bc = pcall(bc.oob_read)
  local ok_lua, err_lua = pcall(lua.oob_read)
  assert(not ok_bc and not ok_lua, 'expected OOB error on both backends')
  assert(tostring(err_bc):find('list index out of bounds', 1, true), 'unexpected ljbc err: ' .. tostring(err_bc))
  assert(tostring(err_bc):find(src_path .. ':', 1, true), 'expected native .vex lineinfo in traceback: ' .. tostring(err_bc))
end)

-- 5. Closures capturing loop variables (UCLO per iteration) + optionals (if let, ??, match some/none)
run_case('closures_uclo_and_optionals', [[
export fn loop_closures() -> List<Number> {
  let fns: List<fn() -> Number> = []
  for i in 0..4 {
    fns.push(fn() -> Number { return i * 10 })
  }
  let out: List<Number> = []
  for f in fns {
    out.push(f())
  }
  out
}

export fn opt_ops(x: Text?) -> Text {
  const a = if let s = x { upper(s) } else { "EMPTY" }
  const b = match x {
    some(v) => format("some(%s)", lower(v)),
    none => "none",
  }
  return format("%s|%s|%d", a, b, byte_len(a))
}
]], function(bc, lua)
  assert_same('loop_closures UCLO', bc.loop_closures(), lua.loop_closures(), { 0, 10, 20, 30 })
  assert_same('opt_ops some', bc.opt_ops('Hi'), lua.opt_ops('Hi'), 'HI|some(hi)|2')
  assert_same('opt_ops none', bc.opt_ops(nil), lua.opt_ops(nil), 'EMPTY|none|5')
end)

-- 6. Hot-loop LuaJIT trace compilation check (0 trace aborts!)
run_case('jit_hot_loop_trace', [[
export fn hot_sum(n: Number) -> Number {
  let acc = 0
  for i in 0..n {
    if i % 3 == 0 {
      acc += i
    } else {
      acc += 1
    }
  }
  acc
}
]], function(bc, lua)
  assert_same('hot_sum(10000)', bc.hot_sum(10000), lua.hot_sum(10000))
  -- Verify LuaJIT actually compiles a trace with 0 aborts when running ljbc hot_sum!
  local jit = require('jit')
  local jutil = require('jit.util')
  local aborts = 0
  local traces = 0
  jit.flush()
  local function on_trace(what)
    if what == 'stop' then
      traces = traces + 1
    elseif what == 'abort' then
      aborts = aborts + 1
    end
  end
  jit.attach(on_trace, 'trace')
  local res = bc.hot_sum(50000)
  jit.attach(on_trace)
  assert(res == lua.hot_sum(50000), 'hot_sum(50000) mismatch')
  assert(traces > 0, 'expected LuaJIT to compile at least 1 trace for ljbc hot_sum')
  assert(aborts == 0, string.format('expected 0 JIT trace aborts, got %d', aborts))
  io.stdout:write(string.format('    (JIT verified: %d trace(s) compiled, 0 aborts, jutil=%s)\n', traces, tostring(jutil ~= nil)))
end)

vim.fn.delete(tmp_dir, 'rf')
io.stdout:write(string.format('Vex differential suite: %d passed, %d failed\n', passed, failed))
if failed > 0 then
  os.exit(1)
end
