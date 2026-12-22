const std = @import("std");

pub const AllowEntry = struct {
    key: []const u8,
    count: usize = 1,
};

pub const Finding = struct {
    path: []const u8,
    line: usize,
    message: []const u8,
    key: []const u8,
};

pub const Collector = struct {
    allocator: std.mem.Allocator,
    findings: std.ArrayListUnmanaged(Finding) = .empty,

    pub fn init(allocator: std.mem.Allocator) Collector {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Collector) void {
        for (self.findings.items) |f| {
            self.allocator.free(f.path);
            self.allocator.free(f.message);
            self.allocator.free(f.key);
        }
        self.findings.deinit(self.allocator);
    }

    pub fn report(self: *Collector, path: []const u8, line: usize, message: []const u8, key: ?[]const u8) !void {
        const path_copy = try self.allocator.dupe(u8, path);
        errdefer self.allocator.free(path_copy);
        const msg_copy = try self.allocator.dupe(u8, message);
        errdefer self.allocator.free(msg_copy);
        const key_copy = try self.allocator.dupe(u8, key orelse path);
        errdefer self.allocator.free(key_copy);

        try self.findings.append(self.allocator, .{
            .path = path_copy,
            .line = line,
            .message = msg_copy,
            .key = key_copy,
        });
    }

    pub fn reportFmt(
        self: *Collector,
        path: []const u8,
        line: usize,
        comptime fmt: []const u8,
        args: anytype,
        key: ?[]const u8,
    ) !void {
        const msg = try std.fmt.allocPrint(self.allocator, fmt, args);
        defer self.allocator.free(msg);
        try self.report(path, line, msg, key);
    }

    pub fn verify(self: *Collector, allow: []const AllowEntry) !void {
        const failures = try self.collectFailures(allow);
        defer {
            for (failures) |line| self.allocator.free(line);
            self.allocator.free(failures);
        }
        if (failures.len == 0) return;

        for (failures) |line| {
            std.debug.print("  [arch] {s}\n", .{line});
        }
        return error.ArchitectureViolation;
    }

    pub fn collectFailures(self: *Collector, allow: []const AllowEntry) ![]const []const u8 {
        std.mem.sort(Finding, self.findings.items, {}, lessThanFinding);

        var budget: std.StringHashMapUnmanaged(usize) = .empty;
        defer budget.deinit(self.allocator);

        for (allow) |entry| {
            const gop = try budget.getOrPut(self.allocator, entry.key);
            if (gop.found_existing) {
                gop.value_ptr.* += entry.count;
            } else {
                gop.value_ptr.* = entry.count;
            }
        }

        var failures: std.ArrayListUnmanaged([]const u8) = .empty;
        errdefer {
            for (failures.items) |line| self.allocator.free(line);
            failures.deinit(self.allocator);
        }

        for (self.findings.items) |f| {
            if (budget.getPtr(f.key)) |rem| {
                if (rem.* > 0) {
                    rem.* -= 1;
                    continue;
                }
            }
            const formatted = if (f.line > 0)
                try std.fmt.allocPrint(self.allocator, "{s}:{d}: {s}", .{ f.path, f.line, f.message })
            else
                try std.fmt.allocPrint(self.allocator, "{s}: {s}", .{ f.path, f.message });
            try failures.append(self.allocator, formatted);
        }

        var stale_keys: std.ArrayListUnmanaged([]const u8) = .empty;
        defer stale_keys.deinit(self.allocator);

        var it = budget.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.* > 0) {
                try stale_keys.append(self.allocator, entry.key_ptr.*);
            }
        }
        std.mem.sort([]const u8, stale_keys.items, {}, lessThanStr);

        for (stale_keys.items) |key| {
            const rem = budget.get(key).?;
            const msg = try std.fmt.allocPrint(
                self.allocator,
                "stale allowlist entry '{s}' ({d} unused)",
                .{ key, rem },
            );
            try failures.append(self.allocator, msg);
        }

        return failures.toOwnedSlice(self.allocator);
    }
};

fn lessThanStr(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn lessThanFinding(_: void, a: Finding, b: Finding) bool {
    const path_ord = std.mem.order(u8, a.path, b.path);
    if (path_ord != .eq) return path_ord == .lt;
    if (a.line != b.line) return a.line < b.line;
    return std.mem.order(u8, a.message, b.message) == .lt;
}

test "architecture check runner consumes allowance and reports excess and stale entries" {
    const allocator = std.testing.allocator;
    var c = Collector.init(allocator);
    defer c.deinit();

    try c.report("src/a.zig", 10, "first", "src/a.zig");
    try c.report("src/a.zig", 20, "second", "src/a.zig");

    const failures = try c.collectFailures(&.{
        .{ .key = "src/a.zig", .count = 1 },
        .{ .key = "src/deleted.zig", .count = 1 },
    });
    defer {
        for (failures) |line| allocator.free(line);
        allocator.free(failures);
    }

    try std.testing.expectEqual(@as(usize, 2), failures.len);
    try std.testing.expectEqualStrings("src/a.zig:20: second", failures[0]);
    try std.testing.expectEqualStrings("stale allowlist entry 'src/deleted.zig' (1 unused)", failures[1]);
}
