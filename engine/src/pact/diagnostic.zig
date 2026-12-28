const std = @import("std");
const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const max_diagnostics: usize = 64;

pub const Severity = enum {
    @"error",
    warning,
};

pub const Diagnostic = struct {
    severity: Severity,
    span: Span,
    message: []const u8,
};

pub const DiagnosticList = struct {
    items: std.ArrayListUnmanaged(Diagnostic) = .empty,

    pub fn deinit(self: *DiagnosticList, allocator: std.mem.Allocator) void {
        for (self.items.items) |diag| {
            allocator.free(diag.message);
        }
        self.items.deinit(allocator);
    }

    pub fn addError(self: *DiagnosticList, allocator: std.mem.Allocator, span: Span, message: []const u8) !void {
        if (self.items.items.len >= max_diagnostics) return;
        const copy = try allocator.dupe(u8, message);
        errdefer allocator.free(copy);
        try self.items.append(allocator, .{
            .severity = .@"error",
            .span = span,
            .message = copy,
        });
    }

    pub fn addErrorFmt(
        self: *DiagnosticList,
        allocator: std.mem.Allocator,
        span: Span,
        comptime fmt: []const u8,
        args: anytype,
    ) !void {
        if (self.items.items.len >= max_diagnostics) return;
        const message = try std.fmt.allocPrint(allocator, fmt, args);
        errdefer allocator.free(message);
        try self.items.append(allocator, .{
            .severity = .@"error",
            .span = span,
            .message = message,
        });
    }

    pub fn hasErrors(self: *const DiagnosticList) bool {
        for (self.items.items) |diag| {
            if (diag.severity == .@"error") return true;
        }
        return false;
    }

    pub fn formatAll(
        self: *const DiagnosticList,
        writer: *std.Io.Writer,
        path: []const u8,
        source: []const u8,
    ) !void {
        for (self.items.items) |diag| {
            const loc = span_mod.locate(source, diag.span.start);
            try writer.print("{s}:{d}:{d}: {s}: {s}\n", .{
                path,
                loc.line,
                loc.column,
                @tagName(diag.severity),
                diag.message,
            });
        }
    }
};

test "DiagnosticList records and formats source-located errors" {
    const allocator = std.testing.allocator;
    var list: DiagnosticList = .{};
    defer list.deinit(allocator);

    const src = "view Tools() {\n  <unknown />\n}";
    try list.addErrorFmt(allocator, .{ .start = 18, .end = 25 }, "unknown element '{s}'", .{"unknown"});
    try std.testing.expect(list.hasErrors());

    var buf = std.Io.Writer.Allocating.init(allocator);
    defer buf.deinit();
    try list.formatAll(&buf.writer, "Tools.pact", src);
    try std.testing.expectEqualStrings("Tools.pact:2:4: error: unknown element 'unknown'\n", buf.written());
}
