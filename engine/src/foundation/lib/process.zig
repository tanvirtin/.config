const std = @import("std");
const runtime = @import("runtime.zig");

pub const ProcessError = error{
    CommandFailed,
};

pub fn run(allocator: std.mem.Allocator, argv: []const []const u8) !void {
    const code = try runCode(allocator, argv);
    if (code != 0) return ProcessError.CommandFailed;
}

pub fn runCode(_: std.mem.Allocator, argv: []const []const u8) !u8 {
    var child = try std.process.spawn(runtime.io(), .{ .argv = argv });
    errdefer child.kill(runtime.io());
    const term = try child.wait(runtime.io());
    return switch (term) {
        .exited => |code| code,
        else => 255,
    };
}

pub const Capture = struct {
    stdout: []u8,
    stderr: []u8,
    code: u8,

    pub fn deinit(self: Capture, allocator: std.mem.Allocator) void {
        allocator.free(self.stdout);
        allocator.free(self.stderr);
    }
};

pub fn capture(allocator: std.mem.Allocator, argv: []const []const u8) !Capture {
    const result = try std.process.run(allocator, runtime.io(), .{
        .argv = argv,
        .stdout_limit = .limited(512 * 1024),
        .stderr_limit = .limited(512 * 1024),
    });
    return .{
        .stdout = result.stdout,
        .stderr = result.stderr,
        .code = switch (result.term) {
            .exited => |code| code,
            else => 255,
        },
    };
}

pub fn runShell(allocator: std.mem.Allocator, cmd: []const u8) !void {
    try run(allocator, &.{ "sh", "-c", cmd });
}

pub const EnvVar = struct {
    key: []const u8,
    value: []const u8,
};

pub fn runWithEnv(allocator: std.mem.Allocator, argv: []const []const u8, extra: []const EnvVar) !void {
    var env_map = try runtime.cloneEnvMap(allocator);
    defer env_map.deinit();
    for (extra) |entry| {
        try env_map.put(entry.key, entry.value);
    }
    var child = try std.process.spawn(runtime.io(), .{
        .argv = argv,
        .environ_map = &env_map,
    });
    errdefer child.kill(runtime.io());
    const term = try child.wait(runtime.io());
    const code: u8 = switch (term) {
        .exited => |c| c,
        else => 255,
    };
    if (code != 0) return ProcessError.CommandFailed;
}

pub fn runShellWithEnv(allocator: std.mem.Allocator, cmd: []const u8, extra: []const EnvVar) !void {
    try runWithEnv(allocator, &.{ "sh", "-c", cmd }, extra);
}

test "runShell succeeds for true" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try runShell(arena.allocator(), "true");
}

test "runShell fails for false" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(ProcessError.CommandFailed, runShell(arena.allocator(), "false"));
}

test "runCode returns the child exit code" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(@as(u8, 0), try runCode(arena.allocator(), &.{"true"}));
    try std.testing.expectEqual(@as(u8, 1), try runCode(arena.allocator(), &.{"false"}));
}

test "capture returns stdout and a zero exit code" {
    const result = try capture(std.testing.allocator, &.{ "sh", "-c", "printf hello" });
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u8, 0), result.code);
    try std.testing.expectEqualStrings("hello", result.stdout);
}

test "capture reports a non-zero exit code" {
    const result = try capture(std.testing.allocator, &.{ "sh", "-c", "exit 3" });
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u8, 3), result.code);
}

test "runWithEnv passes extra environment variables to child process" {
    try runWithEnv(
        std.testing.allocator,
        &.{ "sh", "-c", "test \"$TIN_TEST_ENV_VAR\" = 'ok'" },
        &.{.{ .key = "TIN_TEST_ENV_VAR", .value = "ok" }},
    );
}
