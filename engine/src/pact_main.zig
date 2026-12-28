const std = @import("std");
const output = @import("lib/output.zig");
const runtime = @import("lib/runtime.zig");
const compiler = @import("pact/compiler.zig");

const max_source_bytes: usize = 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    runtime.init(init);
    const allocator = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();

    var mode: compiler.Target = .lua;
    var path: ?[]const u8 = null;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--emit")) {
            const target = args.next() orelse {
                output.err("missing argument after --emit (expected 'lua' or 'ir')", .{});
                std.process.exit(2);
            };
            if (std.mem.eql(u8, target, "lua")) {
                mode = .lua;
            } else if (std.mem.eql(u8, target, "ir")) {
                mode = .ir;
            } else {
                output.err("unknown emit target '{s}' (expected 'lua' or 'ir')", .{target});
                std.process.exit(2);
            }
        } else if (path == null) {
            path = arg;
        } else {
            output.err("unexpected extra argument '{s}'", .{arg});
            std.process.exit(2);
        }
    }

    const source_path = path orelse {
        output.err("usage: pact [--emit lua|ir] <file.pact>", .{});
        std.process.exit(2);
    };

    const source = try std.Io.Dir.cwd().readFileAlloc(
        init.io,
        source_path,
        allocator,
        .limited(max_source_bytes),
    );

    var result = try compiler.compileSource(allocator, source, mode);
    defer result.deinit();

    if (!result.isOk()) {
        var err_buf = std.Io.Writer.Allocating.init(allocator);
        try result.formatDiagnostics(&err_buf.writer, source_path, source);
        output.err("{s}", .{std.mem.trimEnd(u8, err_buf.written(), "\n")});
        std.process.exit(1);
    }

    switch (mode) {
        .lua => output.plain("{s}", .{result.lua_source.?}),
        .ir => {
            var ir_buf = std.Io.Writer.Allocating.init(allocator);
            try result.formatIr(&ir_buf.writer);
            output.plain("{s}", .{ir_buf.written()});
        },
    }
}
