const std = @import("std");
const output = @import("lib/output.zig");
const runtime = @import("lib/runtime.zig");
const compiler = @import("pact/compiler.zig");

fn writeResult(io: std.Io, out_path: ?[]const u8, content: []const u8) !void {
    if (out_path) |path| {
        if (std.fs.path.dirname(path)) |dir| {
            try std.Io.Dir.cwd().createDirPath(io, dir);
        }
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = path,
            .data = content,
        });
        return;
    }
    output.plain("{s}", .{content});
}

pub fn main(init: std.process.Init) !void {
    runtime.init(init);
    const allocator = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();

    var mode: compiler.Target = .lua;
    var emit_explicit = false;
    var bundle_mode = false;
    var out_path: ?[]const u8 = null;
    var paths: std.ArrayListUnmanaged([]const u8) = .empty;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--emit")) {
            const target = args.next() orelse {
                output.err("missing argument after --emit (expected 'lua', 'nvim', 'zig', or 'ir')", .{});
                std.process.exit(2);
            };
            emit_explicit = true;
            if (std.mem.eql(u8, target, "lua")) {
                mode = .lua;
            } else if (std.mem.eql(u8, target, "nvim")) {
                mode = .nvim;
            } else if (std.mem.eql(u8, target, "zig")) {
                mode = .zig;
            } else if (std.mem.eql(u8, target, "ir")) {
                mode = .ir;
            } else {
                output.err("unknown emit target '{s}' (expected 'lua', 'nvim', 'zig', or 'ir')", .{target});
                std.process.exit(2);
            }
        } else if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out")) {
            out_path = args.next() orelse {
                output.err("missing output path after {s}", .{arg});
                std.process.exit(2);
            };
        } else if (std.mem.eql(u8, arg, "--bundle")) {
            bundle_mode = true;
        } else {
            try paths.append(allocator, arg);
        }
    }

    if (bundle_mode) {
        if (emit_explicit and mode != .nvim) {
            output.err("--bundle only supports the 'nvim' emit target", .{});
            std.process.exit(2);
        }
        if (paths.items.len == 0) {
            output.err("usage: pact --bundle <file1.pact> [file2.pact ...]", .{});
            std.process.exit(2);
        }

        var result = try compiler.compileBundleFiles(allocator, init.io, paths.items);
        defer result.deinit();

        if (!result.isOk()) {
            var err_buf = std.Io.Writer.Allocating.init(allocator);
            const diag_path = result.error_path orelse paths.items[0];
            try result.formatDiagnostics(&err_buf.writer, diag_path, result.source_text orelse "");
            output.err("{s}", .{std.mem.trimEnd(u8, err_buf.written(), "\n")});
            std.process.exit(1);
        }

        try writeResult(init.io, out_path, result.lua_source.?);
        return;
    }

    if (paths.items.len == 0) {
        output.err("usage: pact [--emit lua|nvim|zig|ir] [-o <out>] <file.pact> | pact --bundle <file1.pact> ...", .{});
        std.process.exit(2);
    }
    if (paths.items.len > 1) {
        output.err("unexpected extra argument '{s}'", .{paths.items[1]});
        std.process.exit(2);
    }

    const source_path = paths.items[0];

    var result = try compiler.compileFile(allocator, init.io, source_path, mode);
    defer result.deinit();

    if (!result.isOk()) {
        var err_buf = std.Io.Writer.Allocating.init(allocator);
        try result.formatDiagnostics(&err_buf.writer, source_path, result.source_text orelse "");
        output.err("{s}", .{std.mem.trimEnd(u8, err_buf.written(), "\n")});
        std.process.exit(1);
    }

    switch (mode) {
        .lua, .nvim => try writeResult(init.io, out_path, result.lua_source.?),
        .zig => try writeResult(init.io, out_path, result.zig_source.?),
        .ir => {
            var ir_buf = std.Io.Writer.Allocating.init(allocator);
            try result.formatIr(&ir_buf.writer);
            try writeResult(init.io, out_path, ir_buf.written());
        },
    }
}
