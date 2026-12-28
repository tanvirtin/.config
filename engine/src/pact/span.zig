const std = @import("std");

pub const Span = struct {
    start: u32,
    end: u32,

    pub fn point(offset: u32) Span {
        return .{ .start = offset, .end = offset };
    }

    pub fn join(first: Span, last: Span) Span {
        return .{
            .start = @min(first.start, last.start),
            .end = @max(first.end, last.end),
        };
    }
};

pub const LineCol = struct {
    line: u32,
    column: u32,
};

pub fn locate(source: []const u8, offset: u32) LineCol {
    const clamped: usize = @min(@as(usize, offset), source.len);
    const prefix = source[0..clamped];
    const newlines = std.mem.count(u8, prefix, "\n");
    const col: usize = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |idx|
        clamped - idx
    else
        clamped + 1;
    return .{
        .line = @intCast(newlines + 1),
        .column = @intCast(col),
    };
}

test "locate computes 1-based line and column" {
    const src = "abc\ndef\nghi";
    try std.testing.expectEqual(LineCol{ .line = 1, .column = 1 }, locate(src, 0));
    try std.testing.expectEqual(LineCol{ .line = 1, .column = 3 }, locate(src, 2));
    try std.testing.expectEqual(LineCol{ .line = 2, .column = 1 }, locate(src, 4));
    try std.testing.expectEqual(LineCol{ .line = 3, .column = 2 }, locate(src, 9));
}
