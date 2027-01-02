const std = @import("std");
const compiler = @import("compiler.zig");
const diag_mod = @import("diagnostic.zig");
const parser_mod = @import("parser.zig");

fn expectCompiles(source: []const u8) !void {
    const alloc = std.testing.allocator;
    var diags = compiler.DiagnosticBag{};
    defer diags.deinit(alloc);
    var result = try compiler.compileSource(alloc, "twins.vex", source, .ljbc, &diags);
    defer result.deinit();
    try std.testing.expect(!diags.hasErrors());
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    try std.testing.expect(result.output.len > 0);
}

fn expectCompileError(source: []const u8, message: []const u8, start: u32, end: u32, slice_text: []const u8) !void {
    const alloc = std.testing.allocator;
    var diags = compiler.DiagnosticBag{};
    defer diags.deinit(alloc);
    const outcome: anyerror!void = if (compiler.compileSource(alloc, "twins.vex", source, .ljbc, &diags)) |compiled_value| blk: {
        var compiled = compiled_value;
        compiled.deinit();
        break :blk {};
    } else |err| err;
    try std.testing.expectError(error.TypeError, outcome);
    try std.testing.expect(diags.hasErrors());
    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    const diag = diags.items.items[0];
    try std.testing.expectEqual(diag_mod.Severity.err, diag.severity);
    try std.testing.expectEqualStrings(message, diag.message);
    try std.testing.expectEqual(start, diag.span.start);
    try std.testing.expectEqual(end, diag.span.end);
    try std.testing.expectEqualStrings(slice_text, diag.span.slice(source));
}

fn expectSyntaxError(source: []const u8, message: []const u8, start: u32, end: u32, slice_text: []const u8) !void {
    const alloc = std.testing.allocator;
    var diags = compiler.DiagnosticBag{};
    defer diags.deinit(alloc);
    const outcome: anyerror!void = if (compiler.compileSource(alloc, "twins.vex", source, .ljbc, &diags)) |compiled_value| blk: {
        var compiled = compiled_value;
        compiled.deinit();
        break :blk {};
    } else |err| err;
    try std.testing.expectError(error.SyntaxError, outcome);
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(diags.items.items.len > 0);
    const diag = diags.items.items[0];
    try std.testing.expectEqual(diag_mod.Severity.err, diag.severity);
    try std.testing.expectEqualStrings(message, diag.message);
    try std.testing.expectEqual(start, diag.span.start);
    try std.testing.expectEqual(end, diag.span.end);
    try std.testing.expectEqualStrings(slice_text, diag.span.slice(source));
}

test "compiler twins: annotated optional none accepts and untyped none rejects" {
    try expectCompiles("function f()  const x: Text? = none end");
    try expectCompileError("function f()  const x = none end", "cannot infer optional type from 'none'; add an explicit type annotation (e.g. `Text?`)", 20, 21, "x");
}

test "compiler twins: optional lift accepts and incompatible literal rejects" {
    try expectCompiles("function f()  const x: Text? = \"B\" end");
    try expectCompileError("function f()  const x: Text? = 1 end", "binding type mismatch", 31, 32, "1");
}

test "compiler twins: fallible pair binding accepts and bare call rejects" {
    const prefix = "function may_fail() -> Number, Error?  return 1, none end\n";
    try expectCompiles(prefix ++ "function f()  const v, err = may_fail() end");
    try expectCompileError(
        prefix ++ "function f()  may_fail() const y = 1 end",
        "fallible call result must be bound (`const v, err = ...` or `try ...`)",
        72,
        82,
        "may_fail()",
    );
}

test "compiler twins: handled Error?-only call accepts and bare Error?-only call rejects" {
    const prefix = "function may_fail() -> Error?  return none end\n";
    try expectCompiles("function noop()  end\nfunction f()  noop() end");
    try expectCompiles(prefix ++ "function f()  const err = may_fail() end");
    try expectCompileError(prefix ++ "function f()  may_fail() end", "fallible call result must be bound (`const err = ...` or `try ...`)", 61, 71, "may_fail()");
}

test "compiler patterns: Bool exhaustive accepts and missing false rejects" {
    try expectCompiles("function f(b: Bool) -> Number  return match b  case true => 1 case false => 2 end end");
    try expectCompileError("function f(b: Bool) -> Number  return match b  case true => 1 end end", "non-exhaustive match on Bool: must cover both 'true' and 'false'", 38, 65, "match b  case true => 1 end");
}

test "compiler patterns: optional exhaustive accepts and missing none rejects" {
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(v) => v case none => \"none\" end end");
    try expectCompileError("function f(x: Text?) -> Text  return match x  case some(v) => v end end", "non-exhaustive match on optional: must cover both 'some(x)' and 'none'", 37, 67, "match x  case some(v) => v end");
}

test "compiler patterns: enum exhaustive accepts and missing variant rejects" {
    const prefix = "enum Color  red, green, blue end\n";
    try expectCompiles(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case .green => \"g\" case .blue => \"b\" end end");
    try expectCompileError(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case .green => \"g\" end end", "non-exhaustive match on enum 'Color': missing variant '.blue'", 70, 118, "match c  case .red => \"r\" case .green => \"g\" end");
}

test "compiler patterns: wildcard accepts partial Bool optional and enum matches" {
    try expectCompiles("function f(b: Bool) -> Number  return match b  case true => 1 case _ => 2 end end");
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(v) => v case _ => \"none\" end end");
    const prefix = "enum Color  red, green, blue end\n";
    try expectCompiles(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case _ => \"other\" end end");
}

test "compiler twins: discarded fallible calls in tails and non-tail Error?-only reject" {
    const pair_prefix = "function may_fail() -> Number, Error?  return 1, none end\n";
    try expectCompileError(
        pair_prefix ++ "function f()  may_fail() end",
        "fallible call result must be bound (`const v, err = ...` or `try ...`)",
        72,
        82,
        "may_fail()",
    );
    const err_prefix = "function may_fail() -> Error?  return none end\n";
    try expectCompileError(
        err_prefix ++ "function f()  may_fail() const y = 1 end",
        "fallible call result must be bound (`const err = ...` or `try ...`)",
        61,
        71,
        "may_fail()",
    );
    try expectCompileError(err_prefix ++ "function f(b: Bool)  if b then may_fail() end end", "fallible call result must be bound (`const err = ...` or `try ...`)", 78, 88, "may_fail()");
}

test "compiler patterns: duplicate literal and optional patterns reject with repeated pattern span" {
    try expectCompiles("function f(b: Bool) -> Number  return match b  case true => 1 case false => 2 end end");
    try expectCompileError("function f(b: Bool) -> Number  return match b  case true => 1 case true => 2 case false => 3 end end", "duplicate match pattern", 67, 71, "true");
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(a) => a case none => \"n\" end end");
    try expectCompileError("function f(x: Text?) -> Text  return match x  case some(a) => a case some(b) => b case none => \"n\" end end", "duplicate match pattern", 69, 76, "some(b)");
    try expectCompileError("function f(x: Text?) -> Text  return match x  case none => \"n\" case none => \"m\" case some(v) => v end end", "duplicate match pattern", 68, 72, "none");
    try expectCompiles("function f(t: Text) -> Number  return match t  case \"a\" => 1 case \"b\" => 2 case _ => 0 end end");
    try expectCompileError("function f(t: Text) -> Number  return match t  case \"a\" => 1 case \"a\" => 2 case _ => 0 end end", "duplicate match pattern", 66, 69, "\"a\"");
    try expectCompiles("function f(n: Number) -> Number  return match n  case 7 => 1 case 8 => 2 case _ => 0 end end");
    try expectCompileError("function f(n: Number) -> Number  return match n  case 7 => 1 case 7 => 2 case _ => 0 end end", "duplicate match pattern", 66, 67, "7");
}

test "compiler patterns: extra optional arm after complete coverage rejects with whole arm span" {
    try expectCompileError("function f(x: Text?) -> Text  return match x  case none => \"n\" case some(v) => v case none => \"m\" end end", "unreachable match arm after exhaustive patterns", 86, 97, "none => \"m\"");
}

test "compiler patterns: duplicate enum variant rejects with preserved message" {
    const prefix = "enum Color  red, green, blue end\n";
    try expectCompileError(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case .red => \"r2\" case .green => \"g\" case .blue => \"b\" end end", "duplicate match arm for variant '.red'", 101, 105, ".red");
}

test "compiler patterns: arm after wildcard rejects with preserved message" {
    try expectCompileError("function f(b: Bool) -> Number  return match b  case _ => 0 case true => 1 end end", "unreachable match arm after wildcard '_'", 64, 73, "true => 1");
}

test "compiler patterns: wildcard after exhaustive Bool optional enum rejects with whole arm span" {
    try expectCompiles("function f(b: Bool) -> Number  return match b  case true => 1 case _ => 2 end end");
    try expectCompileError("function f(b: Bool) -> Number  return match b  case true => 1 case false => 2 case _ => 3 end end", "unreachable match arm after exhaustive patterns", 83, 89, "_ => 3");
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(v) => v case _ => \"none\" end end");
    try expectCompileError("function f(x: Text?) -> Text  return match x  case some(v) => v case none => \"n\" case _ => \"x\" end end", "unreachable match arm after exhaustive patterns", 86, 94, "_ => \"x\"");
    const prefix = "enum Color  red, green, blue end\n";
    try expectCompiles(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case _ => \"other\" end end");
    try expectCompileError(prefix ++ "function f(c: Color) -> Text  return match c  case .red => \"r\" case .green => \"g\" case .blue => \"b\" case _ => \"x\" end end", "unreachable match arm after exhaustive patterns", 138, 146, "_ => \"x\"");
}

test "compiler patterns: brace or-pattern alternatives accept" {
    try expectCompiles("function f(b: Bool) -> Number  return match b  case true | false => 1 end end");
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(v) => v case none => \"n\" end end");
}

test "compiler patterns: guarded some arm accepts with fallback" {
    try expectCompiles("function f(x: Text?) -> Text  return match x  case some(v) if v == \"x\" => v case none => \"none\" case _ => \"fallback\" end end");
}

test "compiler patterns: guarded same pattern retry accepts" {
    try expectCompiles("function f(b: Bool, c: Bool) -> Number  return match b  case true if c => 1 case true => 2 case false => 3 end end");
}

test "compiler patterns: guarded-only Bool arms are not exhaustive" {
    try expectCompileError("function f(b: Bool, c: Bool) -> Number  return match b  case true if c => 1 case false if c => 2 end end", "non-exhaustive match on Bool: must cover both 'true' and 'false'", 47, 100, "match b  case true if c => 1 case false if c => 2 end");
}

test "compiler patterns: guarded wildcard requires unguarded fallback" {
    try expectCompiles("function f(t: Text, c: Bool) -> Number  return match t  case _ if c => 1 case _ => 2 end end");
    try expectCompileError("function f(t: Text, c: Bool) -> Number  return match t  case _ if c => 1 end end", "non-exhaustive match: add a wildcard '_' arm", 47, 76, "match t  case _ if c => 1 end");
}

test "compiler patterns: alternative binding mismatch and duplicate alternative reject" {
    try expectCompileError("function f(x: Text?) -> Text  return match x  case some(x) | none => \"x\" end end", "match pattern alternatives must bind identical names, types and paths", 61, 65, "none");
    try expectCompileError("function f(b: Bool) -> Number  return match b  case true | true => 1 case false => 2 end end", "duplicate match pattern", 59, 63, "true");
}

test "compiler patterns: guard non-Bool and guard after unconditional arm reject" {
    try expectCompileError("function f(b: Bool) -> Number  return match b  case true if 1 => 1 case false => 2 end end", "match guard must be Bool", 60, 61, "1");
    try expectCompileError("function f(b: Bool, c: Bool) -> Number  return match b  case true => 1 case true if c => 2 case false => 3 end end", "duplicate match pattern", 76, 80, "true");
}

test "compiler patterns: alternative after wildcard rejects and enum alternatives bind identically" {
    try expectCompileError("function f(b: Bool) -> Number  return match b  case _ | true => 1 end end", "unreachable match pattern after wildcard '_'", 56, 60, "true");
    const prefix = "enum Step  left(v: Text), right(v: Text) end\n";
    try expectCompiles(prefix ++ "function f(s: Step) -> Text  return match s  case .left(v) | .right(v) => v end end");
}

test "compiler blocks: brace-free functions and nested match case arms compile" {
    try expectCompiles(
        \\enum Mode  fast, slow, off end
        \\export function describe(mode: Mode, index: Number, active: Bool) -> Text
        \\  match mode
        \\    case .fast | .slow if active => match index
        \\      case 0 | 1 if active => "warm"
        \\      case 0 => "zero"
        \\      case 1 => "one"
        \\      case _ => "other"
        \\    end
        \\    case .fast => "fast"
        \\    case .slow => "slow"
        \\    case .off => "off"
        \\  end
        \\end
    );
    try expectCompiles(
        \\enum Mode  fast, slow, off end
        \\function describe(mode: Mode, index: Number, active: Bool) -> Text
        \\  return match mode
        \\    case .fast | .slow if active => match index
        \\      case 0 | 1 if active => "warm"
        \\      case 0 => "zero"
        \\      case 1 => "one"
        \\      case _ => "other"
        \\    end
        \\    case .fast => "fast"
        \\    case .slow => "slow"
        \\    case .off => "off"
        \\  end
        \\end
    );
}

test "compiler blocks: contextual end identifier is rejected as a statement boundary" {
    try expectCompiles("function legacy() -> Text \n  const done = \"legacy\"\n  return done\nend");
    try expectSyntaxError(
        "function legacy() -> Text\n  const end = \"legacy\"\n  return end\nend\n",
        "expected top-level declaration, found 'end'",
        62,
        65,
        "end",
    );
}

test "compiler blocks: missing function end, match end or case report syntax errors" {
    try expectSyntaxError(
        "export function broken() -> Number\n  return 1\n",
        "expected 'end' to close function 'broken', found end of file",
        46,
        46,
        "",
    );
    try expectSyntaxError(
        "export function broken(mode: Mode) -> Text\n  return match mode\n    case .fast => \"fast\"\n    case .off => \"off\"\n",
        "expected 'end' to close match expression",
        111,
        111,
        "",
    );
    try expectSyntaxError("enum Mode  fast, slow, off end\nexport function broken(mode: Mode) -> Text\n  match mode\n    _ => \"fast\"\n  end\nend\n", "expected 'case' after match subject", 91, 92, "_");
}

test "compiler blocks: missing closure, struct and enum end report exact spans" {
    try expectSyntaxError(
        "export function broken() -> Number\n  const f = function(x: Number) -> Number\n    x\n",
        "expected 'end' to close closure, found end of file",
        83,
        83,
        "",
    );
    try expectSyntaxError(
        "struct Point\n  x: Number\n  y: Number\n",
        "expected 'end' to close struct 'Point', found end of file",
        37,
        37,
        "",
    );
    try expectSyntaxError(
        "enum Color\n  red\n  green\n  blue\n",
        "expected 'end' to close enum 'Color', found end of file",
        32,
        32,
        "",
    );
}

test "compiler blocks: expression closure and end-like member names compile" {
    try expectCompiles(
        \\export function apply() -> Number
        \\  const f = function(x: Number) -> Number
        \\    x + 1
        \\  end
        \\  return f(2)
        \\end
    );
    try expectCompiles(
        \\enum Color
        \\  red
        \\  green
        \\end
    );
    try expectCompiles(
        \\struct Range
        \\  start: Number
        \\  end: Number
        \\end
    );
    try expectCompiles(
        \\struct Legacy  end: Number end
        \\function read(item: Legacy) -> Number
        \\  return item.end
        \\end
    );
    try expectCompiles("function legacy() -> Text \n  const done = \"legacy\"\n  return done\nend");
}

test "compiler blocks: malformed canonical control flow reports exact syntax errors" {
    try expectSyntaxError(
        "export function f(flag: Bool) -> Number\n  if flag\n    1\n  else\n    2\n  end\nend\n",
        "expected 'then' after if condition",
        54,
        55,
        "1",
    );
    try expectSyntaxError(
        "export function f(n: Number) -> Number\n  while n > 0\n    n = n - 1\n  end\n  return n\nend\n",
        "expected 'do' after while condition",
        57,
        58,
        "n",
    );
    try expectSyntaxError(
        "export function f(n: Number) -> Number\n  for i in 0..n\n    i\n  end\n  return n\nend\n",
        "expected 'do' after for iterable",
        59,
        60,
        "i",
    );
    try expectSyntaxError(
        "export function f(flag: Bool) -> Number\n  const x = if flag then 1 end\n  return x\nend\n",
        "if expression requires both branches to yield a value",
        52,
        70,
        "if flag then 1 end",
    );
    try expectSyntaxError(
        "export function f(flag: Bool) -> Number\n  if flag then\n    1\n  else\n    2\n",
        "expected 'end' to close if, found end of file",
        74,
        74,
        "",
    );
}

test "compiler blocks: canonical test defer and catch report exact syntax errors" {
    try expectSyntaxError(
        "test \"guarded\"\n  const value = 1\n",
        "expected 'end' to close test 'guarded', found end of file",
        33,
        33,
        "",
    );
    try expectSyntaxError(
        "export function f() -> Number\n  defer on_cancel do\n    1\n",
        "expected 'end' to close defer on_cancel, found end of file",
        57,
        57,
        "",
    );
    try expectSyntaxError(
        "export function f() -> Number\n  defer do\n    1\n  end\n",
        "use defer followed by a call",
        38,
        40,
        "do",
    );
    try expectSyntaxError(
        "export function f() -> Number\n  const value = load() catch err do\n    1\n",
        "expected 'end' to close catch, found end of file",
        72,
        72,
        "",
    );
    try expectSyntaxError(
        "export function f() -> Number\n  const value = load() catch err { 1 }\n",
        "expected 'do' after catch binding",
        63,
        64,
        "{",
    );
    try expectSyntaxError(
        "export function f() -> Number\n  const value = try load() catch err do\n    1\n  end\n",
        "remove 'try' from canonical 'catch ... do'",
        46,
        49,
        "try",
    );
}

test "compiler blocks: ordinary defer requires a call" {
    try expectCompiles("function wake()  end\nfunction f() \n  defer wake()\nend");
    try expectCompileError("function f() \n  let x = 0\n  defer x = 1\nend", "use defer followed by a call", 34, 39, "x = 1");
}

test "compiler blocks: canonical test defer and catch compile" {
    try expectCompiles(
        \\function wake()  end
        \\test "guarded release"
        \\  defer on_cancel do
        \\    wake()
        \\  end
        \\  defer wake()
        \\  const value = fallible() catch err do
        \\    wake()
        \\  end
        \\end
    );
    try expectCompiles(
        \\function release(x: Number)  end
        \\function load(x: Number) -> Number, Error?  return x, none end
        \\function guarded(x: Number) -> Number
        \\  let value = load(x) catch err do
        \\    release(x)
        \\    return 0
        \\  end
        \\  defer release(x)
        \\  return value
        \\end
    );
    try expectCompiles(
        \\function load() -> Number, Error?  return 1, none end
        \\function fallback() -> Number
        \\  const value =  load() catch do
        \\    return 0
        \\  end
        \\  return value
        \\end
    );
}

test "compiler blocks: canonical store action derive and lifecycle end blocks compile" {
    try expectCompiles(
        \\store Cart
        \\  state items: List<Number> = [1]
        \\  state query: Text? = none
        \\  derive count: Number = items.len
        \\  invariant "items stay bounded"
        \\    items.len <= 4
        \\  end
        \\  on mount, unmount
        \\    items.push(2)
        \\  end
        \\  function add()
        \\    items.push(2)
        \\  end
        \\  async(queue) function save(text: Text) -> Text
        \\    await yield_now()
        \\    return text
        \\  end
        \\  async derive result(term: query, debounce: 10, cache: 2) -> Text
        \\    return term
        \\  end
        \\end
        \\export function main() -> Number
        \\  return Cart.count
        \\end
    );
    try expectCompiles(
        \\store Session(id: Text)
        \\  state label: Text = id
        \\  function rename(value: Text)
        \\    label = value
        \\  end
        \\end
    );
}

test "compiler blocks: legacy brace store remains migration input" {
    try expectCompiles(
        \\store Cart
        \\  state items: List<Number> = [1]
        \\  derive count: Number = items.len
        \\  function add()  items.push(2) end
        \\end
    );
}

test "compiler blocks: missing store end blocks report exact spans" {
    try expectSyntaxError(
        "store Cart\n  state items: List<Number> = [1]\n",
        "expected 'end' to close store 'Cart', found end of file",
        45,
        45,
        "",
    );
    try expectSyntaxError(
        "store Cart\n  state items: List<Number> = [1]\n  function add()\n    items.push(2)\n",
        "expected 'end' to close function 'add', found end of file",
        80,
        80,
        "",
    );
    try expectSyntaxError(
        "store Cart\n  state items: List<Number> = [1]\n  function add()\n    items.push(2)\n  end\n",
        "expected 'end' to close store 'Cart', found end of file",
        86,
        86,
        "",
    );
    try expectSyntaxError(
        "store Cart\n  state items: List<Number> = [1]\n  async(queue) function save(text: Text) -> Text\n    await yield_now()\n    return text\n",
        "expected 'end' to close function 'save', found end of file",
        132,
        132,
        "",
    );
    try expectSyntaxError(
        "store Search\n  state query: Text? = none\n  async derive result(term: query) -> Text\n    return term\n",
        "expected 'end' to close async derive 'result', found end of file",
        100,
        100,
        "",
    );
    try expectSyntaxError(
        "store Cart\n  state mounts: Number = 0\n  on mount\n    mounts += 1\n",
        "expected 'end' to close on handler, found end of file",
        65,
        65,
        "",
    );
    try expectSyntaxError(
        "store Cart\n  state items: List<Number> = [1]\n  invariant \"bounded\"\n    items.len <= 4\n",
        "expected 'end' to close invariant 'bounded', found end of file",
        86,
        86,
        "",
    );
}

test "compiler blocks: end views and extern blocks compile" {
    try expectCompiles(
        \\export view Leaf(label: Text)
        \\  <text>{label}</text>
        \\end
        \\export statusline Bar
        \\  <svg><text>ok</text></svg>
        \\end
        \\export popup Card
        \\  <svg><text>ok</text></svg>
        \\end
        \\export panel Board
        \\  <svg><text>ok</text></svg>
        \\end
        \\extern "string"
        \\  function str_upper(s: Text) -> Text = "upper"
        \\end
        \\export function shout(s: Text) -> Text
        \\  return str_upper(s)
        \\end
    );
}

test "compiler blocks: missing view end reports token span and recovers" {
    const view_eof = "export view Leaf(label: Text)\n  <text>{label}</text>\n";
    try expectSyntaxError(
        view_eof,
        "expected 'end' to close view 'Leaf', found end of file",
        53,
        53,
        "",
    );
    const popup_eof = "export popup Card\n  <svg><text>ok</text></svg>\n";
    try expectSyntaxError(
        popup_eof,
        "expected 'end' to close popup 'Card', found end of file",
        47,
        47,
        "",
    );
    const view_struct = "export view Leaf(label: Text)\n  <text>{label}</text>\nstruct Next\n  value: Number\nend";
    try expectSyntaxError(
        view_struct,
        "expected 'end' to close view 'Leaf', found struct",
        53,
        59,
        "struct",
    );
    const alloc = std.testing.allocator;
    var diags = compiler.DiagnosticBag{};
    defer diags.deinit(alloc);
    var parsed = try compiler.parser.parseRecovering(alloc, view_struct, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqual(@as(usize, 2), parsed.program.decls.len);
    try std.testing.expect(parsed.program.decls[0].kind == .invalid);
    try std.testing.expect(parsed.program.decls[1].kind == .struct_decl);
    try std.testing.expectEqualStrings("Next", parsed.program.decls[1].kind.struct_decl.name);
}

test "compiler blocks: missing extern end reports target span and recovers" {
    const extern_eof = "extern \"vex_alpha\"\n  function read_tag() -> Text\n";
    try expectSyntaxError(
        extern_eof,
        "expected 'end' to close extern 'vex_alpha', found end of file",
        49,
        49,
        "",
    );
    const extern_struct = "extern \"vex_alpha\"\n  function read_tag() -> Text\nstruct Next\n  value: Number\nend";
    try expectSyntaxError(
        extern_struct,
        "expected 'end' to close extern 'vex_alpha', found struct",
        49,
        55,
        "struct",
    );
    const alloc = std.testing.allocator;
    var diags = compiler.DiagnosticBag{};
    defer diags.deinit(alloc);
    var parsed = try compiler.parser.parseRecovering(alloc, extern_struct, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqual(@as(usize, 2), parsed.program.decls.len);
    try std.testing.expect(parsed.program.decls[0].kind == .invalid);
    try std.testing.expect(parsed.program.decls[1].kind == .struct_decl);
    try std.testing.expectEqualStrings("Next", parsed.program.decls[1].kind.struct_decl.name);
}

test "compiler blocks: SVG control missing end reports closing tag span" {
    try expectSyntaxError(
        "export view Card()\n  <svg>\n    if true then\n      <text>ok</text>\n  </svg>\nend",
        "expected 'end' to close if, found </",
        68,
        70,
        "</",
    );
    try expectSyntaxError(
        "export view Card()\n  <svg>\n    for item in [1] do\n      <text>ok</text>\n  </svg>\nend",
        "expected 'end' to close for, found </",
        74,
        76,
        "</",
    );
}

test "compiler blocks: SVG text keeps literal end and case markup usable" {
    try expectCompiles(
        \\export view Card(title: Text)
        \\  <svg>
        \\    <text>end case {title}</text>
        \\    <text><tspan>case end</tspan> {title}</text>
        \\  </svg>
        \\end
    );
}

test "compiler blocks: SVG text keeps line-initial control prose and record braces" {
    try expectCompiles(
        \\export struct Tag
        \\  name: Text
        \\end
        \\
        \\export view Card(title: Text)
        \\  <svg>
        \\    <text>
        \\      end
        \\      else
        \\      if you want then
        \\      for the win do
        \\      match case
        \\      title end
        \\      {Tag { name: title }.name}
        \\    </text>
        \\  </svg>
        \\end
    );
}

test "compiler blocks: legacy brace blocks are rejected across constructs" {
    const sources = [_][]const u8{
        "enum E { a }",
        "struct S { n: Number }",
        "extern \"vim.api\" { opaque Buffer }",
        "function f() { const r = 1 }",
        "store T { state x: Number = 1 }",
        "export view V() { <svg><text>x</text></svg> }",
        "export function g() -> E { return .a }",
        "test \"t\" { eq(1, 1) }",
    };
    for (sources) |src| {
        const brace_offset: u32 = @intCast(std.mem.indexOfScalar(u8, src, '{').?);
        try expectSyntaxError(src, "brace blocks are removed; use 'end' syntax", brace_offset, brace_offset + 1, "{");
    }
}

test "compiler blocks: do block expression compiles" {
    try expectCompiles(
        \\export function add() -> Number
        \\  const value = do
        \\    const a = 2
        \\    a + 3
        \\  end
        \\  return value
        \\end
    );
}

test "function keyword covers declarations closures and types and rejects fn" {
    try expectCompiles("function identity() -> function(Number) -> Number return function(x: Number) -> Number return x end end");
    for ([_][]const u8{
        "fn f() end",
        "async fn f() end",
        "function f() const cb = fn() end end",
        "function f(cb: fn(Number) -> Number) end",
        "store Counter fn reset() end end",
        "extern \"host\" fn read() -> Text end",
    }) |src| {
        const start: u32 = @intCast(std.mem.indexOf(u8, src, "fn").?);
        try expectSyntaxError(src, "legacy 'fn' syntax is removed; use 'function'", start, start + 2, "fn");
    }
}
