const std = @import("std");
const formatter = @import("fmt.zig");
const compiler = @import("compiler.zig");
const parser_mod = @import("parser.zig");
const span_mod = @import("span.zig");
const test_runner = @import("test_runner.zig");
const diag_mod = @import("diagnostic.zig");

const max_source_bytes: usize = 4 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var args_it = try init.minimal.args.iterateAllocator(allocator);
    defer args_it.deinit();

    _ = args_it.next(); // program name

    var target: compiler.EmitTarget = .ljbc;
    var out_path: ?[]const u8 = null;
    var root_dir: ?[]const u8 = null;
    var inputs: std.ArrayListUnmanaged([]const u8) = .empty;
    defer inputs.deinit(allocator);
    var formatting = false;
    var check_only = false;
    var inventory_mode = false;
    var audit_aliases = false;
    var testing = false;
    var pure_only = false;
    var differential = false;
    var rattle: u32 = 0;
    var first_seed: u32 = 1;
    var filter: ?[]const u8 = null;
    var bundle_mode = false;
    var json = false;
    var first = true;

    while (args_it.next()) |arg| {
        const command = first;
        first = false;
        if (command and std.mem.eql(u8, arg, "lsp")) return @import("lsp.zig").run(allocator, io);
        if (command and std.mem.eql(u8, arg, "inventory")) {
            inventory_mode = true;
        } else if (command and std.mem.eql(u8, arg, "test")) {
            testing = true;
        } else if (command and std.mem.eql(u8, arg, "fmt")) {
            formatting = true;
        } else if (command and std.mem.eql(u8, arg, "check")) {
            check_only = true;
        } else if (testing and std.mem.eql(u8, arg, "--pure")) {
            pure_only = true;
        } else if (testing and std.mem.eql(u8, arg, "--differential")) {
            differential = true;
        } else if (testing and (std.mem.eql(u8, arg, "--rattle") or std.mem.eql(u8, arg, "--rattle-seed"))) {
            const value = std.fmt.parseInt(u32, args_it.next() orelse "", 10) catch 0;
            if (value == 0 or value > 2147483646 or rattle != 0) {
                try writeErr(io, "vex test: supply either --rattle N or --rattle-seed N (1..2147483646)\n");
                std.process.exit(2);
            }
            if (std.mem.eql(u8, arg, "--rattle-seed")) {
                first_seed = value;
                rattle = 1;
            } else rattle = value;
        } else if (testing and std.mem.eql(u8, arg, "--filter")) {
            filter = args_it.next() orelse {
                try writeErr(io, "vex test: --filter requires a pattern\n");
                std.process.exit(2);
            };
        } else if ((check_only or inventory_mode) and std.mem.eql(u8, arg, "--json")) {
            json = true;
        } else if (check_only and std.mem.eql(u8, arg, "--audit-aliases")) {
            audit_aliases = true;
        } else if (std.mem.eql(u8, arg, "--emit")) {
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
        } else if (std.mem.eql(u8, arg, "--root")) {
            root_dir = args_it.next() orelse {
                try writeErr(io, "vex: --root requires a directory path\n");
                std.process.exit(2);
            };
        } else if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (std.mem.eql(u8, arg, "--bundle")) {
            bundle_mode = true;
        } else if (!std.mem.startsWith(u8, arg, "-")) {
            try inputs.append(allocator, arg);
        } else {
            try writeErr(io, "vex: unknown option\n");
            std.process.exit(2);
        }
    }

    if (audit_aliases and (bundle_mode or testing or formatting or inventory_mode)) {
        try writeErr(io, "vex: --audit-aliases is only available for standalone checks\n");
        std.process.exit(2);
    }

    var discovered = std.ArrayListUnmanaged([]const u8).empty;
    defer {
        for (discovered.items) |path| allocator.free(path);
        discovered.deinit(allocator);
    }
    if ((check_only or formatting or inventory_mode) and inputs.items.len == 0 and root_dir != null) {
        const root = root_dir.?;
        var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(allocator);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".vex")) continue;
            try discovered.ensureUnusedCapacity(allocator, 1);
            discovered.appendAssumeCapacity(try std.fs.path.join(allocator, &.{ root, entry.path }));
        }
        std.mem.sort([]const u8, discovered.items, {}, lessThanPath);
        try inputs.appendSlice(allocator, discovered.items);
    }

    if (testing) {
        const ok = try test_runner.run(allocator, io, .{
            .root_dir = root_dir,
            .filter = filter,
            .pure_only = pure_only,
            .differential = differential,
            .rattle = rattle,
            .first_seed = first_seed,
            .inputs = inputs.items,
        });
        if (!ok) std.process.exit(1);
        return;
    }

    if (inputs.items.len == 0) {
        try writeErr(io, "usage: vex lsp\n       vex test [paths...] [--root dir] [--filter substr] [--pure] [--differential] [--rattle N | --rattle-seed N]\n       vex fmt [--check] (--root dir | <file.vex>...)\n       vex check [--json] [--audit-aliases] (--root dir | <file.vex>...)\n       vex inventory [--json] (--root dir | <file.vex>...)\n       vex [--bundle] [--root dir] [--emit ljbc|nvim] [--check] [-o out] <file.vex>...\n");
        std.process.exit(2);
    }

    if (inventory_mode) {
        if (testing or formatting or bundle_mode or out_path != null or audit_aliases) {
            try writeErr(io, "vex inventory accepts --json, --root and source paths\n");
            std.process.exit(2);
        }
        if (!try inventoryFiles(allocator, io, inputs.items, json)) std.process.exit(1);
        return;
    }

    if (formatting) {
        if (json or bundle_mode or out_path != null) {
            try writeErr(io, "vex fmt accepts --check, --root and source paths\n");
            std.process.exit(2);
        }
        if (!try formatFiles(allocator, io, inputs.items, check_only)) std.process.exit(1);
        return;
    }
    if (check_only and !bundle_mode) {
        if (!try checkFiles(allocator, io, inputs.items, json, audit_aliases)) std.process.exit(1);
        return;
    }

    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);

    var failed_path: []const u8 = inputs.items[0];
    var res = (if (bundle_mode)
        compiler.compileBundleWithRoot(allocator, io, inputs.items, root_dir, target, &diags, &failed_path)
    else
        compiler.compileFile(allocator, io, inputs.items[0], target, &diags)) catch {
        failed_path = diags.failed_import orelse failed_path;
        const src = std.Io.Dir.cwd().readFileAlloc(io, failed_path, allocator, .limited(max_source_bytes)) catch "";
        defer if (src.len > 0) allocator.free(src);
        const formatted = try diags.formatAll(allocator, failed_path, src);
        defer allocator.free(formatted);
        try writeErr(io, formatted);
        std.process.exit(1);
    };
    defer res.deinit();

    if (check_only) return;

    if (out_path) |op| {
        try replaceFile(io, op, res.output);
    } else {
        try std.Io.File.stdout().writeStreamingAll(io, res.output);
    }
}

fn replaceFile(io: std.Io, path: []const u8, bytes: []const u8) !void {
    var output = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer output.deinit(io);
    try output.file.writeStreamingAll(io, bytes);
    try output.replace(io);
}

fn formatFiles(allocator: std.mem.Allocator, io: std.Io, paths: []const []const u8, check: bool) !bool {
    var valid = true;
    for (paths) |path| {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_source_bytes));
        defer allocator.free(source);
        var diagnostics = diag_mod.Bag{};
        defer diagnostics.deinit(allocator);
        const formatted = formatter.format(allocator, source, &diagnostics) catch |err| {
            if (!diagnostics.hasErrors()) return err;
            const message = try diagnostics.formatAll(allocator, path, source);
            defer allocator.free(message);
            try writeErr(io, message);
            valid = false;
            continue;
        };
        defer allocator.free(formatted);
        if (std.mem.eql(u8, source, formatted)) continue;
        if (check) {
            valid = false;
        } else {
            try replaceFile(io, path, formatted);
        }
        try writeErr(io, path);
        try writeErr(io, "\n");
    }
    return valid;
}

fn lessThanPath(_: void, lhs: []const u8, rhs: []const u8) bool {
    return std.mem.lessThan(u8, lhs, rhs);
}

fn inventoryFiles(allocator: std.mem.Allocator, io: std.Io, paths: []const []const u8, json: bool) !bool {
    var valid = true;
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    const writer = &output.writer;
    var entries: usize = 0;
    const LegacyBlock = struct { start: u32, end: u32 };
    if (json) try writer.writeByte('[');
    for (paths) |path| {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_source_bytes));
        defer allocator.free(source);
        var diagnostics = diag_mod.Bag{};
        defer diagnostics.deinit(allocator);
        var parsed = parser_mod.parse(allocator, source, &diagnostics) catch |err| {
            if (!diagnostics.hasErrors()) return err;
            const message = try diagnostics.formatAll(allocator, path, source);
            defer allocator.free(message);
            try writeErr(io, message);
            valid = false;
            continue;
        };
        defer parsed.deinit();
        const index = try span_mod.LineIndex.init(allocator, source);
        defer index.deinit(allocator);
        var blocks: std.ArrayListUnmanaged(LegacyBlock) = .empty;
        defer blocks.deinit(allocator);
        var open_stack: std.ArrayListUnmanaged(usize) = .empty;
        defer open_stack.deinit(allocator);
        for (parsed.tokens) |token| {
            if (token.role != .legacy_brace) continue;
            switch (token.kind) {
                .l_brace => {
                    try blocks.append(allocator, .{ .start = token.span.start, .end = token.span.start });
                    try open_stack.append(allocator, blocks.items.len - 1);
                },
                .r_brace => if (open_stack.pop()) |block_index| {
                    blocks.items[block_index].end = token.span.start;
                },
                else => {},
            }
        }
        for (blocks.items) |block| {
            const start_loc = index.locate(block.start);
            if (json) {
                const end_loc = index.locate(block.end);
                if (entries > 0) try writer.writeByte(',');
                try std.json.Stringify.value(.{
                    .path = path,
                    .line = start_loc.line,
                    .col = start_loc.col,
                    .end_line = end_loc.line,
                    .end_col = end_loc.col,
                }, .{}, writer);
            } else {
                try writer.print("{s}:{d}:{d}\n", .{ path, start_loc.line, start_loc.col });
            }
            entries += 1;
        }
    }
    if (json) try writer.writeAll("]\n");
    std.Io.File.stdout().writeStreamingAll(io, output.written()) catch |err| switch (err) {
        error.BrokenPipe => {},
        else => return err,
    };
    return valid;
}

fn checkFiles(allocator: std.mem.Allocator, io: std.Io, paths: []const []const u8, json: bool, audit_aliases: bool) !bool {
    var valid = true;
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    const writer = &output.writer;
    if (json) try writer.writeByte('[');
    for (paths) |path| {
        var diagnostics = diag_mod.Bag{};
        defer diagnostics.deinit(allocator);
        compiler.checkFileWithAliasAudit(allocator, io, path, &diagnostics, audit_aliases) catch |err| {
            if (!diagnostics.hasErrors()) return err;
        };
        if (!diagnostics.hasErrors()) continue;
        valid = false;
        const filename = diagnostics.failed_import orelse path;
        const source = std.Io.Dir.cwd().readFileAlloc(io, filename, allocator, .limited(max_source_bytes)) catch "";
        defer allocator.free(source);
        if (!json) {
            const message = try diagnostics.formatAll(allocator, filename, source);
            defer allocator.free(message);
            try writeErr(io, message);
            continue;
        }
        try diagnostics.writeJsonEntries(allocator, writer, filename, source, output.written().len > 1);
    }
    if (json) {
        try writer.writeAll("]\n");
        try std.Io.File.stdout().writeStreamingAll(io, output.written());
    }
    return valid;
}

fn writeErr(io: std.Io, msg: []const u8) !void {
    try std.Io.File.stderr().writeStreamingAll(io, msg);
}
