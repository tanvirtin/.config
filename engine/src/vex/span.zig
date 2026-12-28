const std = @import("std");

pub const Span = struct {
    start: u32,
    end: u32,

    pub const empty: Span = .{ .start = 0, .end = 0 };

    pub fn join(a: Span, b: Span) Span {
        return .{
            .start = @min(a.start, b.start),
            .end = @max(a.end, b.end),
        };
    }

    pub fn slice(self: Span, source: []const u8) []const u8 {
        const s: usize = @min(@as(usize, self.start), source.len);
        const e: usize = @min(@as(usize, self.end), source.len);
        if (e < s) return source[s..s];
        return source[s..e];
    }
};

pub const Location = struct {
    line: u32,
    col: u32,
};

pub fn locate(source: []const u8, offset: u32) Location {
    const limit: usize = @min(@as(usize, offset), source.len);
    var line: u32 = 1;
    var col: u32 = 1;
    for (source[0..limit]) |ch| {
        if (ch == '\n') {
            line += 1;
            col = 1;
        } else {
            col += 1;
        }
    }
    return .{ .line = line, .col = col };
}
