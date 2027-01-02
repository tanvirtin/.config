const std = @import("std");

const Expr = struct {
    source: []const u8,
    value: i64,
};

pub const Program = struct {
    source: []const u8,
    expected: []const u8,
};

const Generator = struct {
    alloc: std.mem.Allocator,
    random: std.Random,
    input: i64,

    fn expression(self: Generator, depth: u8) error{OutOfMemory}!Expr {
        if (depth == 0 or self.random.uintLessThan(u8, 5) == 0) {
            if (self.random.boolean()) return .{ .source = "x", .value = self.input };
            const number = self.random.uintLessThan(u8, 8);
            return .{ .source = try std.fmt.allocPrint(self.alloc, "{d}", .{number}), .value = number };
        }

        const Op = enum { sum, difference, negate, twice, element, choose, less, equal };
        const op = self.random.enumValue(Op);
        const a = try self.expression(depth - 1);
        switch (op) {
            .negate => return .{ .source = try std.fmt.allocPrint(self.alloc, "(-{s})", .{a.source}), .value = -a.value },
            .twice => return .{ .source = try std.fmt.allocPrint(self.alloc, "twice({s})", .{a.source}), .value = a.value * 2 },
            else => {},
        }
        const b = try self.expression(depth - 1);
        switch (op) {
            .sum, .difference => {
                const sum = op == .sum;
                return .{
                    .source = try std.fmt.allocPrint(self.alloc, "({s} {s} {s})", .{ a.source, if (sum) "+" else "-", b.source }),
                    .value = if (sum) a.value + b.value else a.value - b.value,
                };
            },
            .element => {
                const index = self.random.uintLessThan(u8, 2);
                return .{
                    .source = try std.fmt.allocPrint(self.alloc, "[{s}, {s}][{d}]", .{ a.source, b.source, index }),
                    .value = if (index == 0) a.value else b.value,
                };
            },
            .choose, .less, .equal => {
                const condition = switch (op) {
                    .choose => "x < 0",
                    .less => try std.fmt.allocPrint(self.alloc, "{s} < {s}", .{ a.source, b.source }),
                    .equal => try std.fmt.allocPrint(self.alloc, "{s} == {s}", .{ a.source, b.source }),
                    else => unreachable,
                };
                const pick = switch (op) {
                    .choose => self.input < 0,
                    .less => a.value < b.value,
                    .equal => a.value == b.value,
                    else => unreachable,
                };
                return .{
                    .source = try std.fmt.allocPrint(self.alloc, "(if {s} then {s} else {s} end)", .{ condition, a.source, b.source }),
                    .value = if (pick) a.value else b.value,
                };
            },
            .negate, .twice => unreachable,
        }
    }
};

/// Keep values exactly representable as Lua numbers. Each case has its own seed
/// so it can be reproduced without generating any earlier cases.
pub fn generate(alloc: std.mem.Allocator, seed: u64) !Program {
    var rng = std.Random.DefaultPrng.init(seed);
    const random = rng.random();
    const input = @as(i64, random.uintLessThan(u8, 11)) - 5;
    const generator = Generator{ .alloc = alloc, .random = random, .input = input };
    const expr = try generator.expression(4);
    const iterations = random.uintLessThan(u8, 7);
    const source = try std.fmt.allocPrint(alloc,
        \\function twice(v: Number) -> Number
        \\  return v * 2
        \\end
        \\function evaluate(x: Number) -> Number
        \\  return {s}
        \\end
        \\export function main() -> Number
        \\  let total = evaluate({d})
        \\  for i in 0..{d} do
        \\    total += i
        \\  end
        \\  return total
        \\end
    , .{ expr.source, input, iterations });
    const n: i64 = iterations;
    const expected = expr.value + @divExact(n * (n - 1), 2);
    return .{ .source = source, .expected = try std.fmt.allocPrint(alloc, "{d}", .{expected}) };
}
