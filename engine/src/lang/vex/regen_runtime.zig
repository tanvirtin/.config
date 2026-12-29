//! Run from engine/ with zig run src/lang/vex/regen_runtime.zig after editing runtime helpers.
const std = @import("std");
const runtime = @import("backend/runtime.zig");

fn readLength(bytes: []const u8, pos: *usize) !usize {
    var value: usize = 0;
    for (0..5) |i| {
        if (pos.* >= bytes.len) return error.TruncatedDump;
        const b = bytes[pos.*];
        pos.* += 1;
        value |= @as(usize, b & 127) << @intCast(i * 7);
        if (b < 128) return value;
    }
    return error.InvalidLength;
}

fn writeLength(w: *std.Io.Writer, length: usize) !void {
    var n = length;
    while (n >= 128) : (n >>= 7) try w.writeByte(@as(u8, @truncate(n)) | 128);
    try w.writeByte(@intCast(n));
}

/// A Vex dump includes debug information. Each stripped child therefore
/// needs an explicit empty debug section, without changing its instructions.
fn linkable(w: *std.Io.Writer, bytes: []const u8) !void {
    if (!std.mem.startsWith(u8, bytes, "\x1bLJ\x02\x0a")) return error.ExpectedLittleEndianLuaJit21FR2;
    var pos: usize = 5;
    var last_upvalues: ?u8 = null;
    while (true) {
        const len = try readLength(bytes, &pos);
        if (len == 0) break;
        if (len < 7 or len > bytes.len - pos) return error.InvalidPrototype;
        const proto = bytes[pos..][0..len];
        pos += len;
        last_upvalues = proto[3];
        var cursor: usize = 4;
        for (0..3) |_| _ = try readLength(proto, &cursor);
        try writeLength(w, len + 1);
        try w.writeAll(proto[0..cursor]);
        try w.writeByte(0);
        try w.writeAll(proto[cursor..]);
    }
    if (pos != bytes.len or last_upvalues != 0) return error.InvalidRootPrototype;
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    for (std.enums.values(runtime.Helper)) |helper| {
        const source = try helper.source(alloc);
        const script = try std.mem.concat(alloc, u8, &.{ "io.write(string.dump(", source, ", 'sd'))" });
        const result = try std.process.run(alloc, init.io, .{ .argv = &.{ "luajit", "-e", script } });
        if (result.term != .exited or result.term.exited != 0) {
            try std.Io.File.stderr().writeStreamingAll(init.io, result.stderr);
            return error.RuntimeCompileFailed;
        }
        var out: std.Io.Writer.Allocating = .init(alloc);
        try out.writer.writeInt(u64, std.hash.Wyhash.hash(0, source), .little);
        try linkable(&out.writer, result.stdout);
        const path = try std.fmt.allocPrint(alloc, "src/lang/vex/backend/{s}.ljproto", .{@tagName(helper)});
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = out.written() });
    }
}
