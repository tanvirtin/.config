const std = @import("std");
const process = @import("../lib/process.zig");

pub fn getFontDir(allocator: std.mem.Allocator, home: []const u8) ![]const u8 {
    return std.fs.path.join(allocator, &.{ home, ".local", "share", "fonts" });
}

pub fn postFontInstall(allocator: std.mem.Allocator) !void {
    try process.run(allocator, &.{ "fc-cache", "-f" });
}

pub fn appendRunEnv(_: std.mem.Allocator, _: *std.ArrayListUnmanaged(process.EnvVar)) !void {}

pub fn installPackage(allocator: std.mem.Allocator, name: []const u8) !void {
    const status = try process.capture(allocator, &.{ "dpkg-query", "-W", "-f=${Status}", name });
    defer status.deinit(allocator);
    if (status.code == 0 and std.mem.eql(u8, status.stdout, "install ok installed")) return;
    try process.run(allocator, &.{ "apt-get", "-y", "install", name });
}
pub fn packageVersion(allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    const result = try process.capture(allocator, &.{ "dpkg-query", "-W", "-f=${Status} ${Version}", name });
    defer result.deinit(allocator);
    const prefix = "install ok installed ";
    if (result.code != 0 or !std.mem.startsWith(u8, result.stdout, prefix)) return error.PackageNotInstalled;
    return allocator.dupe(u8, result.stdout[prefix.len..]);
}
