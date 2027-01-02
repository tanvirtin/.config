const std = @import("std");
const compiler = @import("vex");
const Bag = compiler.DiagnosticBag;
const io = std.testing.io;
const seed = @import("vex_options").seed;
const Str = []const u8;

const Case = struct {
    name: Str,
    artifact: Str,
    entry: Str = "main",
    index: ?Str = null,
    expected: Str,
    opcodes: Str = "",
    source: Str = "",
    trace: []const Observation = &.{},
};

const Action = enum { add, select, clear, fail };
const Observation = struct {
    action: Action,
    count: usize,
    selection: ?usize,
    notifications: usize,
};

fn model(alloc: std.mem.Allocator, actions: []const Action) ![]const Observation {
    const trace = try alloc.alloc(Observation, actions.len);
    var state = Observation{ .action = .clear, .count = 1, .selection = null, .notifications = 0 };
    for (actions, trace) |action, *step| {
        state.action = action;
        switch (action) {
            .add => state.count += 1,
            .select => state.selection = 1,
            .clear => state.selection = null,
            .fail => {},
        }
        if (action != .fail) state.notifications += 1;
        step.* = state;
    }
    return trace;
}

const Suite = struct {
    alloc: std.mem.Allocator,
    dir: std.Io.Dir,
    cases: std.ArrayList(Case) = .empty,
    errors: usize = 0,

    fn compile(self: *Suite, name: Str, src: Str, target: compiler.EmitTarget, diagnostic: ?Str) !?Str {
        var bag: Bag = .{};
        const result = compiler.compileSource(self.alloc, name, src, target, &bag) catch |err| {
            const actual = try bag.formatAll(self.alloc, name, src);
            if (diagnostic) |expected| {
                try std.testing.expectEqualStrings(try std.fmt.allocPrint(self.alloc, "{s}:{s}\n", .{ name, expected }), actual);
                self.errors += 1;
                return null;
            }
            std.debug.print("{s}", .{actual});
            return err;
        };
        if (diagnostic != null) {
            std.debug.print("{s}: expected rejection\n", .{name});
            return error.ExpectedDiagnostic;
        }
        const path = try std.fmt.allocPrint(self.alloc, "{d}.{s}", .{ self.cases.items.len, @tagName(target) });
        try self.dir.writeFile(io, .{ .sub_path = path, .data = result.output });
        return path;
    }

    fn discover(self: *Suite) !void {
        var root = try std.Io.Dir.cwd().openDir(io, "tests/lang/vex/fixtures", .{ .iterate = true });
        defer root.close(io);
        var walker = try root.walk(self.alloc);
        defer walker.deinit();
        var names: std.ArrayList(Str) = .empty;
        while (try walker.next(io)) |ent| {
            if (std.mem.startsWith(u8, ent.path, "hosts/")) continue;
            if (ent.kind == .file and std.mem.endsWith(u8, ent.path, ".vex"))
                try names.append(self.alloc, try self.alloc.dupe(u8, ent.path));
        }
        if (names.items.len == 0) return error.NoFixtures;
        std.mem.sort(Str, names.items, {}, struct {
            fn less(_: void, a: Str, b: Str) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        for (names.items) |name| {
            const src = try root.readFileAlloc(io, name, self.alloc, .limited(1024 * 1024));
            const trimmed = std.mem.trimEnd(u8, src, " \r\n\t");
            const line = trimmed[if (std.mem.lastIndexOfScalar(u8, trimmed, '\n')) |pos| pos + 1 else 0..];
            const reject = std.mem.startsWith(u8, line, "// error: ");
            const cart = std.mem.eql(u8, line, "// model: cart");
            if (!cart and !reject and !std.mem.startsWith(u8, line, "// expect: ")) {
                std.debug.print("{s}: missing final test directive\n", .{name});
                return error.MissingExpectation;
            }
            const expected = if (cart) "" else if (reject) line["// error: ".len..] else line["// expect: ".len..];
            const prefix = "// bytecode: ";
            var lines = std.mem.tokenizeAny(u8, src, "\r\n");
            var opcodes: Str = "";
            while (lines.next()) |directive| {
                if (std.mem.startsWith(u8, directive, prefix)) opcodes = directive[prefix.len..];
            }
            for (std.enums.values(compiler.EmitTarget)) |target| {
                const path = try self.compile(name, src, target, if (reject) expected else null) orelse continue;
                if (cart) {
                    try self.cartCases(name, path, src);
                } else {
                    try self.cases.append(self.alloc, .{ .name = name, .artifact = path, .expected = expected, .opcodes = if (target == .ljbc) opcodes else "" });
                }
            }
        }
    }

    fn cartCases(self: *Suite, name: Str, path: Str, src: Str) !void {
        const choices = std.enums.values(Action);
        var actions: [24]Action = undefined;
        var lines = std.mem.tokenizeAny(u8, src, "\r\n");
        while (lines.next()) |line| {
            if (!std.mem.startsWith(u8, line, "// replay: ")) continue;
            var words = std.mem.tokenizeScalar(u8, line["// replay: ".len..], ' ');
            var replay: std.ArrayList(Action) = .empty;
            while (words.next()) |word| {
                const action = std.meta.stringToEnum(Action, word) orelse return error.UnknownAction;
                try replay.append(self.alloc, action);
            }
            if (replay.items.len == 0) return error.EmptyReplay;
            try self.cases.append(self.alloc, .{ .name = name, .artifact = path, .expected = "", .trace = try model(self.alloc, replay.items) });
        }
        var combinations: usize = 1;
        for (1..4) |depth| {
            combinations *= choices.len;
            for (0..combinations) |id| {
                var n = id;
                for (actions[0..depth]) |*action| {
                    action.* = choices[n % choices.len];
                    n /= choices.len;
                }
                try self.cases.append(self.alloc, .{ .name = name, .artifact = path, .expected = "", .trace = try model(self.alloc, actions[0..depth]) });
            }
        }
        var rng = std.Random.DefaultPrng.init(seed);
        for (0..16) |_| {
            for (&actions) |*action| action.* = rng.random().enumValue(Action);
            try self.cases.append(self.alloc, .{ .name = name, .artifact = path, .expected = "", .trace = try model(self.alloc, &actions) });
        }
    }

    fn indices(self: *Suite) !void {
        const Kind = struct { ty: Str, values: [3]Str };
        for ([_]Kind{
            .{ .ty = "Number", .values = .{ "0", "11", "-2" } },
            .{ .ty = "Bool", .values = .{ "false", "true", "false" } },
            .{ .ty = "Text", .values = .{ "\"\"", "\"b\"", "\"界\"" } },
        }) |kind| {
            for ([_]usize{ 0, 1, 3 }) |len| {
                const name = try std.fmt.allocPrint(self.alloc, "index_{s}_{d}.vex", .{ kind.ty, len });
                const list = try std.mem.join(self.alloc, ", ", kind.values[0..len]);
                const src = try std.fmt.allocPrint(self.alloc,
                    \\export function read(i: Number) -> {0s}
                    \\  const xs: List<{0s}> = [{1s}]
                    \\  return xs[i]
                    \\end
                    \\export function lookup(i: Number) -> {0s}?
                    \\  const xs: List<{0s}> = [{1s}]
                    \\  return xs.get(i)
                    \\end
                    \\export function write(i: Number) -> List<{0s}>
                    \\  let xs: List<{0s}> = [{1s}]
                    \\  xs[i] = {2s}
                    \\  return xs
                    \\end
                , .{ kind.ty, list, kind.values[1] });
                for (std.enums.values(compiler.EmitTarget)) |target| {
                    const path = (try self.compile(name, src, target, null)).?;
                    for ([_]Str{ "-1", "0", "1", "2", "3", "4", "-0.5", "0.5", "nan", "inf", "-inf" }) |index| {
                        const slot = std.fmt.parseInt(usize, index, 10) catch len;
                        for ([_]Str{ "read", "lookup", "write" }) |op| {
                            const expected = if (slot >= len)
                                (if (std.mem.eql(u8, op, "lookup")) @as(Str, "null") else "bounds")
                            else if (std.mem.eql(u8, op, "write")) blk: {
                                var updated = kind.values;
                                updated[slot] = kind.values[1];
                                break :blk try std.fmt.allocPrint(self.alloc, "[{s}]", .{try std.mem.join(self.alloc, ", ", updated[0..len])});
                            } else kind.values[slot];
                            try self.cases.append(self.alloc, .{ .name = name, .artifact = path, .entry = op, .index = index, .expected = expected });
                        }
                    }
                }
            }
        }
    }

    fn programs(self: *Suite, start: usize, count: usize) !void {
        for (start..start + count) |id| {
            const case_seed = seed +% id;
            const program = try @import("generate.zig").generate(self.alloc, case_seed);
            const name = try std.fmt.allocPrint(self.alloc, "generated_{d}.vex", .{case_seed});
            for (std.enums.values(compiler.EmitTarget)) |target| {
                const path = self.compile(name, program.source, target, null) catch |err| {
                    std.debug.print("{s} {s}\n{s}\n// expect: {s}\n", .{ name, @tagName(target), program.source, program.expected });
                    return err;
                };
                try self.cases.append(self.alloc, .{ .name = name, .artifact = path.?, .expected = program.expected, .source = program.source });
            }
        }
    }

    fn run(self: *Suite, mode: Str, cases: []const Case) !std.process.RunResult {
        const manifest = try std.json.Stringify.valueAlloc(self.alloc, cases, .{});
        try self.dir.writeFile(io, .{ .sub_path = "cases.json", .data = manifest });
        const path = try self.dir.realPathFileAlloc(io, ".", self.alloc);
        return std.process.run(self.alloc, io, .{
            .argv = &.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", "tests/lang/vex/driver.lua", path, mode },
            .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } },
        });
    }

    fn shrink(self: *Suite, mode: Str, original: Case, category: Str) !void {
        const actions = try self.alloc.alloc(Action, original.trace.len);
        for (original.trace, actions) |step, *action| action.* = step.action;
        const marker = try std.fmt.allocPrint(self.alloc, "VEX-TRACE 1 {s}\n", .{category});
        var reduced: std.ArrayList(Action) = .fromOwnedSlice(actions);
        var i: usize = 0;
        while (reduced.items.len > 1 and i < reduced.items.len) {
            const removed = reduced.orderedRemove(i);
            var candidate = original;
            candidate.trace = try model(self.alloc, reduced.items);
            const result = try self.run(mode, &.{candidate});
            if (std.mem.indexOf(u8, result.stderr, marker) != null) {
                i = 0;
            } else {
                try reduced.insert(self.alloc, i, removed);
                i += 1;
            }
        }
        std.debug.print("{s} ({s}, JIT {s}, seed {d}) {s}\n// replay:", .{ original.name, original.artifact, mode, seed, category });
        for (reduced.items) |action| std.debug.print(" {s}", .{@tagName(action)});
        std.debug.print("\n", .{});
    }

    fn execute(self: *Suite, mode: Str) !void {
        const result = try self.run(mode, self.cases.items);
        std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        if (std.mem.indexOf(u8, result.stderr, "VEX-TRACE ")) |offset| {
            var parts = std.mem.tokenizeAny(u8, result.stderr[offset + "VEX-TRACE ".len ..], " \r\n");
            const id = try std.fmt.parseInt(usize, parts.next() orelse return error.InvalidTrace, 10);
            if (id == 0 or id > self.cases.items.len) return error.InvalidTrace;
            try self.shrink(mode, self.cases.items[id - 1], parts.next() orelse return error.InvalidTrace);
            return error.ModelMismatch;
        }
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    }
};

test "Vex fixtures and generated index matrix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var suite = Suite{ .alloc = arena.allocator(), .dir = tmp.dir };
    try suite.discover();
    try suite.indices();
    std.debug.print("Vex diagnostics: {d} passed\n", .{suite.errors});
    try suite.execute("off");
    try suite.execute("on");
}

test "seeded Vex program generation" {
    const count = @import("vex_options").programs;
    var start: usize = 0;
    while (start < count) : (start += 128) {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        var suite = Suite{ .alloc = arena.allocator(), .dir = tmp.dir };
        try suite.programs(start, @min(128, count - start));
        try suite.execute("off");
        try suite.execute("on");
    }
}
