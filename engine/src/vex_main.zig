const std = @import("std");
const compiler = @import("vex/compiler.zig");
const diag_mod = @import("vex/diagnostic.zig");

const max_source_bytes: usize = 4 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var args_it = try init.minimal.args.iterateAllocator(allocator);
    defer args_it.deinit();

    _ = args_it.next(); // program name

    var target: compiler.EmitTarget = .ljbc;
    var out_path: ?[]const u8 = null;
    var input_path: ?[]const u8 = null;
    var check_only = false;

    while (args_it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--emit")) {
            const val = args_it.next() orelse {
                try writeErr(io, "vex: --emit requires 'ljbc' or 'nvim'\n");
                std.process.exit(2);
            };
            if (std.mem.eql(u8, val, "ljbc")) {
                target = .ljbc;
            } else if (std.mem.eql(u8, val, "nvim")) {
                target = .nvim;
            } else {
                try writeErr(io, "vex: unsupported --emit target (expected 'ljbc' or 'nvim')\n");
                std.process.exit(2);
            }
        } else if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            out_path = args_it.next() orelse {
                try writeErr(io, "vex: -o requires an output path\n");
                std.process.exit(2);
            };
        } else if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (!std.mem.startsWith(u8, arg, "-")) {
            input_path = arg;
        } else {
            try writeErr(io, "vex: unknown option\n");
            std.process.exit(2);
        }
    }

    const path = input_path orelse {
        try writeErr(io, "usage: vex [--emit ljbc|nvim] [--check] [-o out] <file.vex>\n");
        std.process.exit(2);
    };

    const source = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_source_bytes)) catch |err| {
        var msg_buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&msg_buf, "vex: cannot read '{s}': {s}\n", .{ path, @errorName(err) }) catch "vex: read failed\n";
        try writeErr(io, msg);
        std.process.exit(1);
    };
    defer allocator.free(source);

    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);

    var res = compiler.compileSource(allocator, path, source, target, &diags) catch {
        const formatted = try diags.formatAll(allocator, path, source);
        defer allocator.free(formatted);
        try writeErr(io, formatted);
        std.process.exit(1);
    };
    defer res.deinit();

    if (check_only) return;

    if (out_path) |op| {
        var f = try std.Io.Dir.cwd().createFile(io, op, .{ .truncate = true });
        defer f.close(io);
        try f.writeStreamingAll(io, res.output);
    } else {
        try std.Io.File.stdout().writeStreamingAll(io, res.output);
    }
}

fn writeErr(io: std.Io, msg: []const u8) !void {
    try std.Io.File.stderr().writeStreamingAll(io, msg);
}
