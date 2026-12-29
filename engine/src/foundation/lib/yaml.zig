const std = @import("std");
const scanner_mod = @import("yaml/scanner.zig");
const parser_mod = @import("yaml/parser.zig");
const composer_mod = @import("yaml/composer.zig");
const value_mod = @import("yaml/value.zig");
const decode_mod = @import("yaml/decode.zig");

const Bag = @import("foundation").diagnostic.Bag;
const Token = @import("yaml/token.zig").Token;
const Tree = value_mod.Tree;

pub const Value = value_mod.Value;
pub const DecodeError = decode_mod.DecodeError;
pub const SourceMap = @import("yaml/token.zig").SourceMap;

pub const DocNode = struct {
    value: Value,
    arena: *std.heap.ArenaAllocator,
    source: []u8,

    pub fn deinit(self: *DocNode) void {
        var t = @constCast(self.value.tree);
        t.deinit(self.arena.child_allocator);
        self.arena.child_allocator.free(self.source);
        const a = self.arena;
        a.deinit();
        a.child_allocator.destroy(a);
    }

    pub fn getMapping(self: DocNode, key: []const u8) ?Value {
        return self.value.getMapping(key);
    }
};

pub fn parse(allocator: std.mem.Allocator, input: []const u8) !DocNode {
    return parseImpl(allocator, input, null);
}

pub fn parseWithDiagnostics(allocator: std.mem.Allocator, input: []const u8, bag: *Bag) !DocNode {
    return parseImpl(allocator, input, bag);
}

fn tokenOffset(tokens: []const Token, pos: usize, source: []const u8) usize {
    if (pos >= tokens.len) return source.len;
    const token = tokens[pos];
    switch (token.tag) {
        // Scanner stores these names as source slices without their sigil or span.
        .anchor, .alias => if (token.value) |name| {
            return (@intFromPtr(name.ptr) - @intFromPtr(source.ptr)) -| 1;
        },
        .value_token => return token.start -| 1,
        else => {},
    }
    return token.start;
}

fn reportInvalid(allocator: std.mem.Allocator, bag: ?*Bag, len: usize, offset: usize, message: []const u8) !void {
    const diagnostics = bag orelse return;
    const start: u32 = @intCast(@min(offset, len));
    try diagnostics.addError(allocator, .{ .start = start, .end = if (start < len) start +| 1 else start }, message);
}

fn parseImpl(allocator: std.mem.Allocator, input: []const u8, bag: ?*Bag) !DocNode {
    const mutable = try allocator.dupe(u8, input);
    errdefer allocator.free(mutable);

    var arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = std.heap.ArenaAllocator.init(allocator);
    errdefer {
        arena.deinit();
        allocator.destroy(arena);
    }

    var scanner = scanner_mod.Scanner{ .alloc = allocator, .src = mutable };
    const tokens = scanner.scan() catch |err| {
        if (err == error.InvalidYaml) try reportInvalid(allocator, bag, input.len, scanner.pos, "Invalid YAML token");
        return err;
    };
    errdefer {
        for (tokens) |t| {
            if (t.value) |v| {
                const vp = @intFromPtr(v.ptr);
                const sp = @intFromPtr(mutable.ptr);
                if (vp < sp or vp >= sp + mutable.len) allocator.free(v);
            }
            if (t.source_map) |sm| allocator.free(sm.entries);
        }
        allocator.free(tokens);
    }

    var parser = parser_mod.Parser{ .tokens = tokens };
    parser.validate() catch |err| {
        if (err == error.InvalidYaml) try reportInvalid(allocator, bag, input.len, tokenOffset(tokens, parser.pos, mutable), "Unexpected YAML token");
        return err;
    };

    var tree = try Tree.init(allocator, mutable);
    errdefer tree.deinit(allocator);

    var composer = composer_mod.Composer.init(allocator, tokens, mutable, tree);
    defer composer.deinit();
    composer.compose() catch |err| {
        if (err == error.InvalidYaml) try reportInvalid(allocator, bag, input.len, tokenOffset(tokens, composer.pos, mutable), "Invalid YAML anchor or alias");
        return err;
    };
    tree.tokens = tokens;

    const root_value = Value{ .tree = tree, .idx = 0, .arena = arena };
    return .{ .value = root_value, .arena = arena, .source = mutable };
}

pub fn decode(comptime T: type, allocator: std.mem.Allocator, doc: DocNode) DecodeError!T {
    return decode_mod.decode(T, allocator, doc.value);
}

pub fn decodeValue(comptime T: type, allocator: std.mem.Allocator, val: Value) DecodeError!T {
    return decode_mod.decode(T, allocator, val);
}

test "source map: basic plain" {
    const allocator = std.testing.allocator;
    const source = "run: echo hello";
    var doc = try parse(allocator, source);
    defer doc.deinit();

    const run = doc.value.get("run").?;
    const parsed = run.getString().?;
    const map = run.getSourceMap().?;

    try std.testing.expectEqualStrings("echo hello", parsed);
    try std.testing.expectEqual(@as(u32, 5), map.map(0));
    try std.testing.expectEqual(@as(u32, 14), map.map(9));
}

test "source map: single quoted with escape" {
    const allocator = std.testing.allocator;
    const source = "run: 'can''t stop'";
    var doc = try parse(allocator, source);
    defer doc.deinit();

    const run = doc.value.get("run").?;
    const parsed = run.getString().?;
    const map = run.getSourceMap().?;

    try std.testing.expectEqualStrings("can't stop", parsed);
    try std.testing.expectEqual(@as(u32, 6), map.map(0));
    try std.testing.expectEqual(@as(u32, 11), map.map(4));
}

test "source map: double quoted with escapes" {
    const allocator = std.testing.allocator;
    const source = "run: \"line\\nnext\"";
    var doc = try parse(allocator, source);
    defer doc.deinit();

    const run = doc.value.get("run").?;
    const parsed = run.getString().?;
    const map = run.getSourceMap().?;

    try std.testing.expectEqualStrings("line\nnext", parsed);
    try std.testing.expectEqual(@as(u32, 6), map.map(0));
    try std.testing.expectEqual(@as(u32, 10), map.map(4));
    try std.testing.expectEqual(@as(u32, 12), map.map(5));
}

test "source map: literal block" {
    const allocator = std.testing.allocator;
    const source =
        \\run: |
        \\  first
        \\  second
    ;
    var doc = try parse(allocator, source);
    defer doc.deinit();

    const run = doc.value.get("run").?;
    const parsed = run.getString().?;
    const map = run.getSourceMap().?;

    try std.testing.expectEqualStrings("first\nsecond\n", parsed);
    try std.testing.expectEqual(@as(u32, 9), map.map(0));
    try std.testing.expectEqual(@as(u32, 14), map.map(5));
    try std.testing.expectEqual(@as(u32, 17), map.map(6));
}

test "source map: folded block" {
    const allocator = std.testing.allocator;
    const source =
        \\run: >
        \\  line1
        \\
        \\  line2
    ;
    var doc = try parse(allocator, source);
    defer doc.deinit();

    const run = doc.value.get("run").?;
    const parsed = run.getString().?;
    const map = run.getSourceMap().?;

    try std.testing.expectEqualStrings("line1\n\nline2\n", parsed);
    try std.testing.expectEqual(@as(u32, 9), map.map(0));
    try std.testing.expectEqual(@as(u32, 14), map.map(5));
    try std.testing.expectEqual(@as(u32, 15), map.map(6));
    try std.testing.expectEqual(@as(u32, 18), map.map(7));
}

test "parse accepts escaped tab and tab separated values" {
    var doc = try parse(std.testing.allocator, "key: \"a\\\tb\"\nother:\tvalue\n");
    defer doc.deinit();

    try std.testing.expectEqualStrings("a\tb", doc.value.get("key").?.getString().?);
    try std.testing.expectEqualStrings("value", doc.value.get("other").?.getString().?);
}

test "parse accepts flow mapping key with value indicator on next line" {
    var doc = try parse(std.testing.allocator, "{foo\n: bar}\n");
    defer doc.deinit();

    try std.testing.expectEqualStrings("bar", doc.value.get("foo").?.getString().?);
}

test "parse rejects flow sequence key with value indicator on next line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.InvalidYaml, parse(arena.allocator(), "[foo\n: bar]\n"));
}

test "parse accepts tab-only line before document start" {
    var doc = try parse(std.testing.allocator, "%YAML 1.2\n\t\n---\n");
    defer doc.deinit();
}

test "parse rejects flow sequence key with line break before value indicator" {
    try std.testing.expectError(error.InvalidYaml, parse(std.testing.allocator, "[ \"a\"\n: b ]\n"));
}

test "parse accepts multi-line implicit key in flow mapping" {
    var doc = try parse(std.testing.allocator, "{ a\n  b: c }\n");
    defer doc.deinit();

    try std.testing.expectEqualStrings("c", doc.value.get("a b").?.getString().?);
}

test "parse rejects invalid inputs without leaking scanner allocations" {
    const bad_inputs = [_][]const u8{
        "a: [b\n",
        "a: {b: c\n",
        "key: \"unterminated\n",
        "key: 'unterminated\n",
        "a: {b: [c}\n",
        "[foo\n: bar]\n",
        "[ \"a\"\n: b ]\n",
        "[ {a: b}, c\n  d: e ]\n",
        "a: !e!x b\n",
        "a: &x &y b\n",
    };
    for (bad_inputs) |input| {
        if (parse(std.testing.allocator, input)) |doc| {
            var d = doc;
            d.deinit();
            return error.ExpectedInvalid;
        } else |_| {}
    }
}

test "parse handles flow mapping values containing braces" {
    var doc = try parse(std.testing.allocator, "{\"a\":\"b{c}\"}");
    defer doc.deinit();
    try std.testing.expectEqualStrings("b{c}", doc.value.getMapping("a").?.getString().?);

    var doc2 = try parse(std.testing.allocator, "{\"pattern\":\"^\\\\$\\\\{\\\\{\"}");
    defer doc2.deinit();
    try std.testing.expect(doc2.value.getMapping("pattern") != null);
}

test "optional fields distinguish absence from invalid data and allocation failure" {
    var doc = try parse(std.testing.allocator, "name: demo\ninvalid: [one, two]\n");
    defer doc.deinit();

    const fields = try decode(struct { missing: ?bool }, std.testing.allocator, doc);
    try std.testing.expect(fields.missing == null);
    try std.testing.expectError(error.TypeMismatch, decode(struct { invalid: ?[]const u8 }, std.testing.allocator, doc));
    var empty = std.heap.FixedBufferAllocator.init(&.{});
    try std.testing.expectError(error.OutOfMemory, decode(struct { name: ?[]const u8 }, empty.allocator(), doc));
}

test "sequence allocation failure is not a type mismatch" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    var doc = try parse(failing.allocator(), "steps: [one, two]\n");
    defer doc.deinit();
    failing.fail_index = failing.alloc_index;

    const steps = doc.value.get("steps").?;
    try std.testing.expectError(error.OutOfMemory, decodeValue([]const []const u8, std.testing.allocator, steps));
}

test "Value.getBool parses YAML booleans consistently" {
    var doc = try parse(std.testing.allocator, "a: true\nb: yes\nc: on\nd: false\ne: no\nf: off\ng: maybe\n");
    defer doc.deinit();

    try std.testing.expectEqual(@as(?bool, true), doc.value.get("a").?.getBool());
    try std.testing.expectEqual(@as(?bool, true), doc.value.get("b").?.getBool());
    try std.testing.expectEqual(@as(?bool, true), doc.value.get("c").?.getBool());
    try std.testing.expectEqual(@as(?bool, false), doc.value.get("d").?.getBool());
    try std.testing.expectEqual(@as(?bool, false), doc.value.get("e").?.getBool());
    try std.testing.expectEqual(@as(?bool, false), doc.value.get("f").?.getBool());
    try std.testing.expectEqual(@as(?bool, null), doc.value.get("g").?.getBool());
}

test "parseWithDiagnostics releases successful document without errors" {
    const allocator = std.testing.allocator;
    var bag: Bag = .{};
    defer bag.deinit(allocator);
    var doc = try parseWithDiagnostics(allocator, "key: 'can''t'", &bag);
    defer doc.deinit();
    try std.testing.expect(!bag.hasErrors());
    try std.testing.expectEqualStrings("can't", doc.value.get("key").?.getString().?);
}

test "parseWithDiagnostics reports scanner parser and composer failures without leaks" {
    const allocator = std.testing.allocator;
    for ([_][]const u8{ "key: [1", "[ \"a\"\n: b ]\n", "key: &one &two value" }, [_]u32{ 7, 6, 10 }) |input, offset| {
        var bag: Bag = .{};
        defer bag.deinit(allocator);
        try std.testing.expectError(error.InvalidYaml, parseWithDiagnostics(allocator, input, &bag));
        try std.testing.expect(bag.hasErrors());
        try std.testing.expectEqual(1, bag.items.items.len);
        const span = bag.items.items[0].span;
        try std.testing.expectEqual(offset, span.start);
        try std.testing.expectEqual(@min(input.len, offset + 1), span.end);
    }
}
