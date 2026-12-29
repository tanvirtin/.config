const std = @import("std");

pub const SymId = enum(u32) { _ };

pub const InternPool = struct {
    arena: std.heap.ArenaAllocator,
    ids: std.StringHashMapUnmanaged(SymId) = .empty,
    strings: std.ArrayListUnmanaged([]const u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) InternPool {
        return .{ .arena = std.heap.ArenaAllocator.init(allocator) };
    }

    pub fn deinit(self: *InternPool) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn intern(self: *InternPool, text: []const u8) !SymId {
        if (self.ids.get(text)) |id| return id;
        const allocator = self.arena.allocator();
        try self.ids.ensureUnusedCapacity(allocator, 1);
        try self.strings.ensureUnusedCapacity(allocator, 1);
        const owned = try allocator.dupe(u8, text);
        const id: SymId = @fromBackingInt(@intCast(self.strings.items.len));
        self.strings.appendAssumeCapacity(owned);
        self.ids.putAssumeCapacity(owned, id);
        return id;
    }

    pub fn get(self: *const InternPool, id: SymId) []const u8 {
        return self.strings.items[@backingInt(id)];
    }
};

test "InternPool owns bytes and keeps IDs stable across growth" {
    var pool = InternPool.init(std.testing.allocator);
    defer pool.deinit();
    var bytes = "界".*;
    const id = try pool.intern(&bytes);
    bytes[0] = 0;
    const empty = try pool.intern("");
    try std.testing.expect(empty != id);
    for (0..256) |i| {
        const byte = [_]u8{@intCast(i)};
        const symbol = try pool.intern(&byte);
        try std.testing.expectEqualStrings(&byte, pool.get(symbol));
    }
    try std.testing.expectEqualStrings("", pool.get(empty));
    try std.testing.expectEqualStrings("界", pool.get(id));
    try std.testing.expectEqual(id, try pool.intern("界"));
}
