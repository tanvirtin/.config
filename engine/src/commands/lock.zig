const std = @import("std");
const output = @import("../lib/output.zig");
const fs = @import("../lib/fs.zig");
const shared = @import("shared.zig");
const Lock = @import("../core/lock.zig");
const Paths = @import("../core/environment/paths.zig");

pub const meta = .{
    .name = "lock",
    .description = "Write or check environment/tin.lock.yml",
};

pub fn present(allocator: std.mem.Allocator, paths: Paths) bool {
    const path = Lock.filePath(allocator, paths) catch return true;
    defer allocator.free(path);
    return fs.pathPresent(path);
}

pub fn prepare(allocator: std.mem.Allocator, paths: Paths, check: bool) ?*const Lock {
    const snapshot = Lock.collect(allocator, paths) catch |err| {
        output.err("cannot collect lock inputs: {s}", .{@errorName(err)});
        return null;
    };
    if (check) {
        snapshot.check(allocator) catch |err| {
            output.err("cannot verify {s}: {s}. Review changes before running tin lock.", .{ snapshot.path, @errorName(err) });
            return null;
        };
    }
    return snapshot;
}

pub fn execute(allocator: std.mem.Allocator, args: []const []const u8) u8 {
    const check = args.len == 1 and std.mem.eql(u8, args[0], "--check");
    const capture = args.len == 1 and std.mem.eql(u8, args[0], "--capture");
    if (!check and !capture and args.len != 0) {
        output.err("usage: tin lock [--check|--capture]", .{});
        return output.ExitCode.usage;
    }
    const paths = shared.paths(allocator) orelse return 1;
    const snapshot = prepare(allocator, paths, check) orelse return 1;
    if (!check) snapshot.save(allocator, capture) catch |err| {
        output.err("cannot write {s}: {s}", .{ snapshot.path, @errorName(err) });
        return 1;
    };
    output.success("{s} {s} ({d} inputs)", .{ if (check) "verified" else "wrote", snapshot.path, snapshot.inputs.items.len });
    return 0;
}
