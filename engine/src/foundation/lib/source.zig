const std = @import("std");

pub const Span = struct {
    file_id: u32 = 0,
    start: u32,
    end: u32,

    pub const empty: Span = .{ .start = 0, .end = 0 };

    pub fn join(a: Span, b: Span) Span {
        std.debug.assert(a.file_id == b.file_id);
        return .{
            .file_id = a.file_id,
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

fn referenceLocation(source: []const u8, offset: u32) Location {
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

pub const LineIndex = struct {
    starts: []const u32,
    len: u32,

    pub fn init(allocator: std.mem.Allocator, source: []const u8) !LineIndex {
        if (source.len >= std.math.maxInt(u32)) return error.SourceTooLarge;
        var starts: std.ArrayListUnmanaged(u32) = .empty;
        errdefer starts.deinit(allocator);
        try starts.append(allocator, 0);
        for (source, 0..) |byte, i| {
            if (byte == '\n') try starts.append(allocator, @intCast(i + 1));
        }
        return .{ .starts = try starts.toOwnedSlice(allocator), .len = @intCast(source.len) };
    }

    pub fn deinit(self: LineIndex, allocator: std.mem.Allocator) void {
        allocator.free(self.starts);
    }

    fn compare(offset: u32, start: u32) std.math.Order {
        return std.math.order(offset, start);
    }

    pub fn locate(self: LineIndex, offset: u32) Location {
        const pos = @min(offset, self.len);
        const line = std.sort.upperBound(u32, self.starts, pos, compare);
        return .{ .line = @intCast(line), .col = pos - self.starts[line - 1] + 1 };
    }
};

pub const SourceMap = struct {
    entries: []const Entry,

    pub const Entry = struct {
        parsed: u32,
        source: u32,
    };

    pub fn map(self: SourceMap, offset: u32) u32 {
        if (self.entries.len == 0) return offset;

        var low: usize = 0;
        var high: usize = self.entries.len;

        while (low < high) {
            const mid = low + (high - low) / 2;
            if (self.entries[mid].parsed <= offset) {
                low = mid + 1;
            } else {
                high = mid;
            }
        }

        if (low == 0) return self.entries[0].source + offset;
        const entry = self.entries[low - 1];
        return entry.source + (offset - entry.parsed);
    }
};

test "LineIndex agrees with byte locations through EOF and beyond" {
    const allocator = std.testing.allocator;
    for ([_][]const u8{ "", "\n", "a\n\nb", "界\r\né\n" }) |source| {
        const index = try LineIndex.init(allocator, source);
        defer index.deinit(allocator);
        for (0..source.len + 2) |i| {
            const offset: u32 = @intCast(i);
            try std.testing.expectEqual(referenceLocation(source, offset), index.locate(offset));
        }
    }
}

test "Span joins preserve file identity and clamp slices" {
    const a: Span = .{ .file_id = 7, .start = 3, .end = 9 };
    const joined = a.join(.{ .file_id = 7, .start = 1, .end = 2 });
    try std.testing.expectEqual(7, joined.file_id);
    try std.testing.expectEqualStrings("bcd", joined.slice("abcd"));
}

test "SourceMap tracks escaped newline and UTF-8 bytes" {
    const identity: SourceMap = .{ .entries = &.{} };
    try std.testing.expectEqual(9, identity.map(9));
    const mapping: SourceMap = .{ .entries = &.{
        .{ .parsed = 0, .source = 1 },
        .{ .parsed = 2, .source = 4 },
    } };
    for ([_]u32{ 1, 2, 4, 5, 6 }, 0..) |expected, i| {
        try std.testing.expectEqual(expected, mapping.map(@intCast(i)));
    }
}
