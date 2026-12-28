const std = @import("std");
const diag_mod = @import("diagnostic.zig");
const parser = @import("parser.zig");
const lower_mod = @import("lower.zig");
const ljbc = @import("backend/ljbc.zig");
const nvim = @import("backend/nvim.zig");

pub const EmitTarget = enum {
    ljbc,
    nvim,
};

pub const CompileResult = struct {
    output: []u8,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *CompileResult) void {
        self.allocator.free(self.output);
    }
};

pub fn compileSource(
    allocator: std.mem.Allocator,
    filename: []const u8,
    source: []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
) !CompileResult {
    var parsed = try parser.parse(allocator, source, diags);
    defer parsed.deinit();

    var compiled = try lower_mod.lower(allocator, filename, source, parsed.program, diags);
    defer compiled.deinit();

    const bytes = switch (target) {
        .ljbc => try ljbc.emit(allocator, &compiled.module),
        .nvim => try nvim.emit(allocator, &compiled.module),
    };
    return .{
        .output = bytes,
        .allocator = allocator,
    };
}

test "vex: compiles core language to valid LuaJIT 2.1 FR2 header and Lua oracle" {
    const allocator = std.testing.allocator;
    const src =
        \\enum Decision: Text { allow, ask, deny }
        \\enum TurnState {
        \\  idle,
        \\  running(step: Text),
        \\}
        \\struct Item {
        \\  id: Number
        \\  name: Text
        \\}
        \\export fn run(x: Number) -> Number {
        \\  let total = 0
        \\  for i in 0..x {
        \\    if i == 2 { continue }
        \\    total += i
        \\  }
        \\  total
        \\}
    ;

    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);

    var bc = try compileSource(allocator, "sample.vex", src, .ljbc, &diags);
    defer bc.deinit();
    try std.testing.expect(bc.output.len > 16);
    try std.testing.expectEqualSlices(u8, &.{ 0x1b, 'L', 'J', 0x02, 0x08 }, bc.output[0..5]);

    var lua = try compileSource(allocator, "sample.vex", src, .nvim, &diags);
    defer lua.deinit();
    try std.testing.expect(std.mem.indexOf(u8, lua.output, "return _E") != null);
}

test "vex: rejects deep const mutation, List<T?>, unchecked err, and non-exhaustive match" {
    const allocator = std.testing.allocator;

    const bad_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn f() {
            \\  const xs: List<Number> = [1, 2]
            \\  xs.push(3)
            \\}
            ,
            .needle = "const",
        },
        .{
            .src =
            \\fn f() {
            \\  let xs: List<Number?> = []
            \\}
            ,
            .needle = "List<T?>",
        },
        .{
            .src =
            \\fn may_fail() -> Number, Error? { return 1, none }
            \\fn caller() -> Number {
            \\  const v, err = may_fail()
            \\  return v + 1
            \\}
            ,
            .needle = "arithmetic",
        },
        .{
            .src =
            \\enum Color { red, green, blue }
            \\fn name(c: Color) -> Text {
            \\  match c {
            \\    .red => "r",
            \\    .green => "g",
            \\  }
            \\}
            ,
            .needle = "non-exhaustive",
        },
        .{
            .src =
            \\fn bad_defer() -> Number {
            \\  defer return 1
            \\  return 0
            \\}
            ,
            .needle = "'return' is not allowed inside 'defer'",
        },
        .{
            .src =
            \\fn bad_str(s: Text) -> Number {
            \\  return s[0]
            \\}
            ,
            .needle = "indexing Text",
        },
        .{
            .src =
            \\store Cycle {
            \\  state x: Number = 1
            \\  derive a: Number = b + 1
            \\  derive b: Number = a + 1
            \\}
            ,
            .needle = "cyclic derive",
        },
        .{
            .src =
            \\store MutInDerive {
            \\  state x: Number = 1
            \\  derive bad: Number = {
            \\    x = 2
            \\    x
            \\  }
            \\}
            ,
            .needle = "cannot mutate",
        },
        .{
            .src =
            \\store S {
            \\  state items: List<Number> = [1, 2]
            \\}
            \\fn hacker() {
            \\  S.items.push(3)
            \\}
            ,
            .needle = "const",
        },
        .{
            .src =
            \\fn bad_jump() {
            \\  editor.jump(1, 1, 0)
            \\}
            ,
            .needle = "BufferId",
        },
        .{
            .src =
            \\popup BadMut {
            \\  state n: Number = 0
            \\  derive bad: Number = {
            \\    n = 1
            \\    n
            \\  }
            \\  <svg><text>{bad}</text></svg>
            \\}
            ,
            .needle = "const",
        },
    };

    for (bad_cases) |tc| {
        var diags = diag_mod.Bag{};
        defer diags.deinit(allocator);
        const res = compileSource(allocator, "bad.vex", tc.src, .ljbc, &diags);
        try std.testing.expectError(error.TypeError, res);
        const formatted = try diags.formatAll(allocator, "bad.vex", tc.src);
        defer allocator.free(formatted);
        try std.testing.expect(std.mem.indexOf(u8, formatted, tc.needle) != null);
    }
}
