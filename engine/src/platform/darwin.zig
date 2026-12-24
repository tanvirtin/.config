const std = @import("std");
const process = @import("../lib/process.zig");
const runtime = @import("../lib/runtime.zig");

pub const BrewNotFoundError = error{BrewNotFound};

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

pub fn installPackage(allocator: std.mem.Allocator, name: []const u8) !void {
    const brew = try brewPath(allocator);
    defer allocator.free(brew);
    try process.run(allocator, &.{ brew, "install", name });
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
