const std = @import("std");
const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const Severity = enum {
    err,
    warn,
};

pub const Diagnostic = struct {
    severity: Severity,
    span: Span,
    message: []const u8,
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

    pub fn formatAll(
        self: *const Bag,
        allocator: std.mem.Allocator,
        filename: []const u8,
        source: []const u8,
    ) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        for (self.items.items) |d| {
            const loc = span_mod.locate(source, d.span.start);
            const tag = switch (d.severity) {
                .err => "error",
                .warn => "warning",
            };
            try out.writer.print("{s}:{d}:{d}: {s}: {s}\n", .{
                filename,
                loc.line,
                loc.col,
                tag,
                d.message,
            });
        }
        return out.toOwnedSlice();
    }
};
