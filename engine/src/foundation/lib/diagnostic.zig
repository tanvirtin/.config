const std = @import("std");
const source_mod = @import("source.zig");
pub const Span = source_mod.Span;

pub const Severity = enum {
    err,
    warn,
    hint,
};

pub const Related = struct {
    span: Span,
    message: []const u8,
};

pub const Suggestion = struct {
    span: Span,
    replacement: []const u8,
};

pub const Diagnostic = struct {
    severity: Severity,
    span: Span,
    code: []const u8 = "",
    message: []const u8,
    related: []const Related = &.{},
    suggestions: []const Suggestion = &.{},
};

pub const Bag = struct {
    items: std.ArrayListUnmanaged(Diagnostic) = .empty,
    failed_import: ?[]const u8 = null,

    pub fn deinit(self: *Bag, allocator: std.mem.Allocator) void {
        for (self.items.items) |d| {
            allocator.free(d.message);
        }
        self.items.deinit(allocator);
        if (self.failed_import) |path| allocator.free(path);
    }

    pub fn hasErrors(self: *const Bag) bool {
        for (self.items.items) |d| {
            if (d.severity == .err) return true;
        }
        return false;
    }

    pub fn addError(self: *Bag, allocator: std.mem.Allocator, sp: Span, msg: []const u8) !void {
        const duped = try allocator.dupe(u8, msg);
        errdefer allocator.free(duped);
        try self.items.append(allocator, .{
            .severity = .err,
            .span = sp,
            .message = duped,
        });
    }

    pub fn addErrorFmt(
        self: *Bag,
        allocator: std.mem.Allocator,
        sp: Span,
        comptime fmt: []const u8,
        args: anytype,
    ) !void {
        const msg = try std.fmt.allocPrint(allocator, fmt, args);
        errdefer allocator.free(msg);
        try self.items.append(allocator, .{
            .severity = .err,
            .span = sp,
            .message = msg,
        });
    }

    pub const formatAll = formatText;

    pub fn formatText(self: *const Bag, allocator: std.mem.Allocator, path: []const u8, source: []const u8) ![]u8 {
        const index = try source_mod.LineIndex.init(allocator, source);
        defer index.deinit(allocator);
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        for (self.items.items) |d| {
            const loc = index.locate(d.span.start);
            try out.writer.print("{s}:{d}:{d}: {s}: {s}\n", .{ path, loc.line, loc.col, label(d.severity), d.message });
        }
        return out.toOwnedSlice();
    }

    pub fn formatJson(self: *const Bag, allocator: std.mem.Allocator, path: []const u8, source: []const u8) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        try out.writer.writeByte('[');
        try self.writeJsonEntries(allocator, &out.writer, path, source, false);
        try out.writer.writeByte(']');
        return out.toOwnedSlice();
    }

    pub fn writeJsonEntries(self: *const Bag, allocator: std.mem.Allocator, writer: *std.Io.Writer, path: []const u8, source: []const u8, preceding: bool) !void {
        const index = try source_mod.LineIndex.init(allocator, source);
        defer index.deinit(allocator);
        for (self.items.items, 0..) |d, i| {
            if (preceding or i != 0) try writer.writeByte(',');
            const loc = index.locate(d.span.start);
            try std.json.Stringify.value(.{
                .path = path,
                .line = loc.line,
                .col = loc.col,
                .severity = label(d.severity),
                .message = d.message,
            }, .{}, writer);
        }
    }
};

fn label(severity: Severity) []const u8 {
    return switch (severity) {
        .err => "error",
        .warn => "warning",
        .hint => "hint",
    };
}

test "bag owns messages and renders one-based byte positions" {
    const a = std.testing.allocator;
    var bag: Bag = .{};
    defer bag.deinit(a);
    try std.testing.expect(!bag.hasErrors());
    var message = "bad".*;
    try bag.addError(a, .{ .start = 3, .end = 4 }, &message);
    message[0] = 'X';
    try bag.addErrorFmt(a, .empty, "issue {d}", .{2});
    try std.testing.expect(bag.hasErrors());
    const plain = try bag.formatText(a, "t", "a\nbc");
    defer a.free(plain);
    try std.testing.expectEqualStrings("t:2:2: error: bad\nt:1:1: error: issue 2\n", plain);
    const json = try bag.formatJson(a, "t", "a\nbc");
    defer a.free(json);
    try std.testing.expectEqualStrings(
        \\[{"path":"t","line":2,"col":2,"severity":"error","message":"bad"},{"path":"t","line":1,"col":1,"severity":"error","message":"issue 2"}]
    , json);
}
