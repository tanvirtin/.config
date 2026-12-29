const std = @import("std");
const process = @import("../lib/process.zig");
const runtime = @import("../lib/runtime.zig");

pub const BrewNotFoundError = error{BrewNotFound};

const brew_env = [_]process.EnvVar{
    .{ .key = "NONINTERACTIVE", .value = "1" },
    .{ .key = "HOMEBREW_NO_AUTO_UPDATE", .value = "1" },
};

pub fn brewPath(allocator: std.mem.Allocator) ![]const u8 {
    const candidates = [_][]const u8{ "/opt/homebrew/bin/brew", "/usr/local/bin/brew" };
    for (candidates) |candidate| {
        std.Io.Dir.accessAbsolute(runtime.io(), candidate, .{}) catch continue;
        return allocator.dupe(u8, candidate);
    }
    return BrewNotFoundError.BrewNotFound;
}

pub fn getFontDir(allocator: std.mem.Allocator, home: []const u8) ![]const u8 {
    return std.fs.path.join(allocator, &.{ home, "Library", "Fonts" });
}

pub fn postFontInstall(_: std.mem.Allocator) !void {}

pub fn appendRunEnv(allocator: std.mem.Allocator, env_vars: *std.ArrayListUnmanaged(process.EnvVar)) !void {
    try env_vars.appendSlice(allocator, &brew_env);

    const brew = brewPath(allocator) catch |err| switch (err) {
        BrewNotFoundError.BrewNotFound => return,
        else => return err,
    };
    const brew_dir = std.fs.path.dirname(brew) orelse return;
    const current_path = runtime.getEnvVarOwned(allocator, "PATH") catch |err| switch (err) {
        error.EnvironmentVariableNotFound => "",
        else => return err,
    };
    var iter = std.mem.splitScalar(u8, current_path, ':');
    while (iter.next()) |entry| {
        if (std.mem.eql(u8, entry, brew_dir)) return;
    }
    const updated = if (current_path.len > 0)
        try std.fmt.allocPrint(allocator, "{s}:{s}", .{ brew_dir, current_path })
    else
        brew_dir;
    try env_vars.append(allocator, .{ .key = "PATH", .value = updated });
}

fn isPackageInstalled(allocator: std.mem.Allocator, brew: []const u8, name: []const u8) !bool {
    const result = try process.capture(allocator, &.{ brew, "list", "--versions", name });
    defer result.deinit(allocator);
    return result.code == 0 and std.mem.trim(u8, result.stdout, " \t\r\n").len > 0;
}

pub fn installPackage(allocator: std.mem.Allocator, name: []const u8) !void {
    const brew = try brewPath(allocator);
    defer allocator.free(brew);
    if (try isPackageInstalled(allocator, brew, name)) return;
    try process.runWithEnv(allocator, &.{ brew, "install", name }, &brew_env);
}

pub fn packageVersion(allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    const brew = try brewPath(allocator);
    defer allocator.free(brew);
    const result = try process.capture(allocator, &.{ brew, "list", "--versions", name });
    defer result.deinit(allocator);
    var fields = std.mem.tokenizeAny(u8, result.stdout, " \t\r\n");
    if (result.code != 0 or fields.next() == null) return error.PackageNotInstalled;
    const version = fields.next() orelse return error.PackageNotInstalled;
    if (fields.next() != null) return error.AmbiguousInstalledVersion;
    return allocator.dupe(u8, version);
}

test "appendRunEnv adds non-interactive Homebrew defaults without leaks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var vars: std.ArrayListUnmanaged(process.EnvVar) = .empty;
    try appendRunEnv(arena.allocator(), &vars);
    try std.testing.expect(vars.items.len >= 2);
    try std.testing.expectEqualStrings("NONINTERACTIVE", vars.items[0].key);
    try std.testing.expectEqualStrings("1", vars.items[0].value);
    try std.testing.expectEqualStrings("HOMEBREW_NO_AUTO_UPDATE", vars.items[1].key);
}
