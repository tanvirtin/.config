const std = @import("std");
const Ast = std.zig.Ast;
const project = @import("project.zig");
const check = @import("check.zig");

const Project = project.Project;
const SourceFile = project.SourceFile;
const Layer = project.Layer;
const Collector = check.Collector;

comptime {
    _ = check;
}

fn isSnakeCase(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn isCamelCase(name: []const u8) bool {
    if (name.len == 0) return false;
    if (name[0] < 'a' or name[0] > 'z') return false;
    return std.mem.indexOfScalar(u8, name, '_') == null;
}

fn isTitleCase(name: []const u8) bool {
    if (name.len == 0) return false;
    if (name[0] < 'A' or name[0] > 'Z') return false;
    return std.mem.indexOfScalar(u8, name, '_') == null;
}

fn isForbiddenImport(from: Layer, to: Layer) bool {
    return switch (from) {
        .foundation => to != .foundation,
        .yaml, .vex, .gfx => to != from and to != .foundation,
        .schema => to != .schema and to != .foundation and to != .yaml,
        .core => to != .foundation and to != .yaml and to != .schema and to != .core,
        .tin, .commands => to == .vex or to == .gfx or to == .tests or to == .root,
        .root, .tests => false,
    };
}

fn vexRing(path: []const u8) ?u8 {
    if (!std.mem.startsWith(u8, path, "src/lang/vex/")) return null;
    if (std.mem.eql(u8, path, "src/lang/vex/span.zig") or
        std.mem.eql(u8, path, "src/lang/vex/diagnostic.zig") or
        std.mem.eql(u8, path, "src/lang/vex/token.zig")) return 0;
    if (std.mem.eql(u8, path, "src/lang/vex/lexer.zig") or
        std.mem.eql(u8, path, "src/lang/vex/ast.zig") or
        std.mem.startsWith(u8, path, "src/lang/vex/parser")) return 1;
    if (std.mem.eql(u8, path, "src/lang/vex/types.zig") or
        std.mem.eql(u8, path, "src/lang/vex/ir.zig") or
        std.mem.eql(u8, path, "src/lang/vex/ir_walk.zig") or
        std.mem.eql(u8, path, "src/lang/vex/ir_verify.zig") or
        std.mem.eql(u8, path, "src/lang/vex/checker.zig") or
        std.mem.eql(u8, path, "src/lang/vex/checker_trace.zig") or
        std.mem.startsWith(u8, path, "src/lang/vex/lower") or
        std.mem.eql(u8, path, "src/lang/vex/optimizer.zig")) return 2;
    if (std.mem.startsWith(u8, path, "src/lang/vex/backend/")) return 3;
    if (std.mem.eql(u8, path, "src/lang/vex/compiler.zig")) return 4;
    return 4;
}

fn isForbiddenVexImport(from_path: []const u8, to_path: []const u8) bool {
    const from_ring = vexRing(from_path) orelse return false;
    const to_ring = vexRing(to_path) orelse return false;
    if (to_ring > from_ring) return true;
    if (from_ring == 3 and to_ring == 1) return true;
    return false;
}

fn isManagedContainer(chain: []const u8) bool {
    return std.mem.eql(u8, chain, "std.ArrayList") or
        std.mem.eql(u8, chain, "std.StringHashMap") or
        std.mem.eql(u8, chain, "std.AutoHashMap") or
        std.mem.eql(u8, chain, "std.StringArrayHashMap") or
        std.mem.eql(u8, chain, "std.AutoArrayHashMap");
}

fn isAmbientAllocator(chain: []const u8) bool {
    return std.mem.eql(u8, chain, "std.heap.page_allocator") or
        std.mem.eql(u8, chain, "std.heap.c_allocator") or
        std.mem.eql(u8, chain, "std.heap.GeneralPurposeAllocator") or
        std.mem.eql(u8, chain, "std.heap.DebugAllocator");
}

fn isArenaTypeExpr(tree: *const Ast, node: Ast.Node.Index) bool {
    return project.nodeContainsIdent(tree, node, "ArenaAllocator");
}

fn isAllocatorTypeExpr(tree: *const Ast, node: Ast.Node.Index) bool {
    const src = std.mem.trim(u8, tree.getNodeSource(node), " \t\r\n");
    return std.mem.eql(u8, src, "std.mem.Allocator") or std.mem.eql(u8, src, "Allocator");
}

test "architecture: formatting matches zig fmt across src/, tests/, and build.zig" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (file.tree.errors.len > 0) {
            try c.report(file.path, 1, "Zig syntax parse error", file.path);
            continue;
        }
        const rendered = try file.tree.renderAlloc(allocator);
        defer allocator.free(rendered);
        if (!std.mem.eql(u8, rendered, file.source)) {
            try c.report(file.path, 0, "file is not formatted with zig fmt", file.path);
        }
    }

    try c.verify(&.{});
}

test "architecture: layer boundaries keep imports acyclic and directional" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            var buf: [2]Ast.Node.Index = undefined;
            const params = tree.builtinCallParams(&buf, node) orelse continue;
            const builtin_tok = tree.nodeMainToken(node);
            if (file.isInTest(builtin_tok)) continue;
            if (!std.mem.eql(u8, tree.tokenSlice(builtin_tok), "@import")) continue;
            if (params.len != 1) continue;

            const arg_tok = tree.nodeMainToken(params[0]);
            const spec = project.stripQuotes(tree.tokenSlice(arg_tok)) orelse continue;
            const resolved = if (std.mem.endsWith(u8, spec, ".zig"))
                try project.resolveRelativePath(allocator, file.path, spec)
            else if (std.mem.eql(u8, spec, "yaml"))
                try allocator.dupe(u8, "src/lang/yaml/root.zig")
            else if (std.mem.eql(u8, spec, "schemalang") or std.mem.eql(u8, spec, "schema"))
                try allocator.dupe(u8, "src/lang/schema/root.zig")
            else if (std.mem.eql(u8, spec, "vex"))
                try allocator.dupe(u8, "src/lang/vex/compiler.zig")
            else if (std.mem.eql(u8, spec, "std") or std.mem.eql(u8, spec, "builtin"))
                continue
            else
                try std.fmt.allocPrint(allocator, "src/{s}/root.zig", .{spec});
            defer allocator.free(resolved);

            const target_layer = project.classifyLayer(resolved);
            if (isForbiddenImport(file.layer, target_layer)) {
                try c.reportFmt(
                    file.path,
                    file.lineOf(builtin_tok),
                    "layer '{s}' must not import '{s}' ({s})",
                    .{ @tagName(file.layer), @tagName(target_layer), resolved },
                    null,
                );
            }
            if (isForbiddenVexImport(file.path, resolved)) {
                try c.reportFmt(
                    file.path,
                    file.lineOf(builtin_tok),
                    "vex onion violation: '{s}' must not import '{s}'",
                    .{ file.path, resolved },
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: structs owning ArenaAllocator never expose an Allocator getter" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            var decl_buf: [2]Ast.Node.Index = undefined;
            const container = tree.fullContainerDecl(&decl_buf, node) orelse continue;
            if (file.isInTest(tree.firstToken(node))) continue;

            var owns_arena = false;
            for (container.ast.members) |member| {
                if (tree.fullContainerField(member)) |field| {
                    if (field.ast.type_expr.unwrap()) |type_node| {
                        if (isArenaTypeExpr(tree, type_node)) {
                            owns_arena = true;
                            break;
                        }
                    }
                }
            }
            if (!owns_arena) continue;

            for (container.ast.members) |member| {
                if (tree.nodeTag(member) != .fn_decl) continue;
                var fn_buf: [1]Ast.Node.Index = undefined;
                const proto = tree.fullFnProto(&fn_buf, member) orelse continue;
                if (proto.visib_token == null) continue;
                const ret_node = proto.ast.return_type.unwrap() orelse continue;
                if (!isAllocatorTypeExpr(tree, ret_node)) continue;

                const fn_name = if (proto.name_token) |t| tree.tokenSlice(t) else "<anon>";
                try c.reportFmt(
                    file.path,
                    file.lineOf(proto.ast.fn_token),
                    "struct owning ArenaAllocator exposes Allocator getter '{s}'",
                    .{fn_name},
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: functions accept std.mem.Allocator, never ArenaAllocator" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .fn_decl) continue;
            if (file.isInTest(tree.firstToken(node))) continue;

            var fn_buf: [1]Ast.Node.Index = undefined;
            const proto = tree.fullFnProto(&fn_buf, node) orelse continue;
            var it = proto.iterate(tree);
            while (it.next()) |param| {
                const type_node = param.type_expr orelse continue;
                if (isArenaTypeExpr(tree, type_node)) {
                    const fn_name = if (proto.name_token) |t| tree.tokenSlice(t) else "<anon>";
                    try c.reportFmt(
                        file.path,
                        file.lineOf(proto.ast.fn_token),
                        "function '{s}' takes ArenaAllocator instead of std.mem.Allocator",
                        .{fn_name},
                        null,
                    );
                }
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: no ambient or global allocators outside entry points and tests" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        if (std.mem.eql(u8, file.path, "src/tin/main.zig")) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .field_access) continue;
            const tok = tree.nodeMainToken(node);
            if (file.isInTest(tok)) continue;

            const chain = try project.fieldAccessChain(allocator, tree, node);
            defer allocator.free(chain);

            if (isAmbientAllocator(chain)) {
                try c.reportFmt(
                    file.path,
                    file.lineOf(tok),
                    "ambient allocator '{s}' forbidden outside main.zig and tests",
                    .{chain},
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: use unmanaged containers instead of managed stdlib containers" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            var call_buf: [1]Ast.Node.Index = undefined;
            const call = tree.fullCall(&call_buf, node) orelse continue;
            const tok = tree.firstToken(node);
            if (file.isInTest(tok)) continue;

            const chain = try project.fieldAccessChain(allocator, tree, call.ast.fn_expr);
            defer allocator.free(chain);

            if (isManagedContainer(chain)) {
                try c.reportFmt(
                    file.path,
                    file.lineOf(tok),
                    "use unmanaged variant instead of managed '{s}'",
                    .{chain},
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: explicit upper bounds on all I/O reads (no .unlimited)" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .enum_literal) continue;
            const tok = tree.nodeMainToken(node);
            if (file.isInTest(tok)) continue;

            if (std.mem.eql(u8, tree.tokenSlice(tok), "unlimited")) {
                try c.report(file.path, file.lineOf(tok), "unbounded .unlimited read; use .limited(max_bytes)", null);
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: no std.debug.print in production src/" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            var call_buf: [1]Ast.Node.Index = undefined;
            const call = tree.fullCall(&call_buf, node) orelse continue;
            const tok = tree.firstToken(node);
            if (file.isInTest(tok)) continue;

            const chain = try project.fieldAccessChain(allocator, tree, call.ast.fn_expr);
            defer allocator.free(chain);

            if (std.mem.eql(u8, chain, "std.debug.print")) {
                try c.report(file.path, file.lineOf(tok), "use lib/output.zig instead of std.debug.print", null);
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: never swallow errors with empty catch {}" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .@"catch") continue;
            const tok = tree.nodeMainToken(node);
            if (file.isInTest(tok)) continue;

            const rhs = tree.nodeData(node).node_and_node[1];
            var buf: [2]Ast.Node.Index = undefined;
            if (tree.blockStatements(&buf, rhs)) |stmts| {
                if (stmts.len == 0) {
                    try c.report(file.path, file.lineOf(tok), "empty catch {} swallows error silently", null);
                }
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: every std.process.spawn pairs with kill or wait in the same function" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .fn_decl) continue;
            if (file.isInTest(tree.firstToken(node))) continue;

            const body = tree.nodeData(node).node_and_node[1];
            if (!project.nodeContainsIdent(tree, body, "spawn")) continue;

            const body_first = tree.firstToken(body);
            const body_last = tree.lastToken(body);

            var has_process_spawn = false;
            for (0..project.nodeCount(tree)) |inner_raw| {
                const inner: Ast.Node.Index = @fromBackingInt(@intCast(inner_raw));
                var call_buf: [1]Ast.Node.Index = undefined;
                const call = tree.fullCall(&call_buf, inner) orelse continue;
                const call_tok = tree.firstToken(inner);
                if (call_tok < body_first or call_tok > body_last) continue;

                const chain = try project.fieldAccessChain(allocator, tree, call.ast.fn_expr);
                defer allocator.free(chain);
                if (std.mem.eql(u8, chain, "std.process.spawn")) {
                    has_process_spawn = true;
                    break;
                }
            }
            if (!has_process_spawn) continue;

            const has_kill = project.nodeContainsIdent(tree, body, "kill");
            const has_wait = project.nodeContainsIdent(tree, body, "wait");
            if (!has_kill or !has_wait) {
                try c.report(
                    file.path,
                    file.lineOf(tree.nodeMainToken(node)),
                    "function calling std.process.spawn must pair both kill (errdefer) and wait",
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: unit tests use std.testing.allocator, never page_allocator" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        const tree = &file.tree;

        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (tree.nodeTag(node) != .field_access) continue;
            const tok = tree.nodeMainToken(node);
            if (!file.isInTest(tok)) continue;

            const chain = try project.fieldAccessChain(allocator, tree, node);
            defer allocator.free(chain);

            if (std.mem.eql(u8, chain, "std.heap.page_allocator")) {
                try c.report(
                    file.path,
                    file.lineOf(tok),
                    "unit test uses page_allocator instead of std.testing.allocator",
                    null,
                );
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: naming follows Zig style (snake_case files, camelCase functions, TitleCase types)" {
    const allocator = std.testing.allocator;
    var proj = try Project.scan(allocator, std.testing.io);
    defer proj.deinit();

    var c = Collector.init(allocator);
    defer c.deinit();

    for (proj.files) |*file| {
        if (!file.isProdSrc()) continue;
        const base = std.fs.path.basename(file.path);
        const stem = base[0 .. base.len - ".zig".len];
        if (!isSnakeCase(stem)) {
            try c.reportFmt(file.path, 0, "filename '{s}' must be snake_case.zig", .{base}, null);
        }

        const tree = &file.tree;
        for (0..project.nodeCount(tree)) |raw_idx| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
            if (file.isInTest(tree.firstToken(node))) continue;

            if (tree.nodeTag(node) == .fn_decl) {
                var fn_buf: [1]Ast.Node.Index = undefined;
                const proto = tree.fullFnProto(&fn_buf, node) orelse continue;
                if (proto.extern_export_inline_token) |tok| {
                    const tag = tree.tokenTag(tok);
                    if (tag == .keyword_extern or tag == .keyword_export) continue;
                }
                const name_tok = proto.name_token orelse continue;
                const fn_name = tree.tokenSlice(name_tok);

                const ret_is_type = if (proto.ast.return_type.unwrap()) |ret_node|
                    std.mem.eql(u8, std.mem.trim(u8, tree.getNodeSource(ret_node), " \t\r\n"), "type")
                else
                    false;

                if (ret_is_type) {
                    if (!isTitleCase(fn_name)) {
                        try c.reportFmt(
                            file.path,
                            file.lineOf(name_tok),
                            "type-returning function '{s}' must be TitleCase",
                            .{fn_name},
                            null,
                        );
                    }
                } else if (!isCamelCase(fn_name)) {
                    try c.reportFmt(
                        file.path,
                        file.lineOf(name_tok),
                        "function '{s}' must be camelCase",
                        .{fn_name},
                        null,
                    );
                }
            } else if (tree.fullVarDecl(node)) |var_decl| {
                const init_node = var_decl.ast.init_node.unwrap() orelse continue;
                var decl_buf: [2]Ast.Node.Index = undefined;
                if (tree.fullContainerDecl(&decl_buf, init_node) == null) continue;
                const name_tok = var_decl.ast.mut_token + 1;
                if (tree.tokenTag(name_tok) != .identifier) continue;
                const type_name = tree.tokenSlice(name_tok);
                if (!isTitleCase(type_name)) {
                    try c.reportFmt(
                        file.path,
                        file.lineOf(name_tok),
                        "container type '{s}' must be TitleCase",
                        .{type_name},
                        null,
                    );
                }
            }
        }
    }

    try c.verify(&.{});
}

test "architecture: bound Vex compiler files and freeze embedded Lua bridges" {
    var proj = try Project.scan(std.testing.allocator, std.testing.io);
    defer proj.deinit();
    var c = Collector.init(std.testing.allocator);
    defer c.deinit();
    for (proj.files) |file| {
        if (file.layer != .vex) continue;
        const runtime = std.mem.endsWith(u8, file.path, "/backend/runtime.zig");
        const limit: usize = if (runtime) 700 else 1400;
        const lines = std.mem.countScalar(u8, file.source, '\n');
        if (lines > limit) try c.reportFmt(file.path, 1, "{d} lines exceeds the {d} line budget", .{ lines, limit }, null);
        if (!runtime) continue;
        var it = std.mem.tokenizeScalar(u8, file.source, '\n');
        var lua: usize = 0;
        while (it.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t");
            if (std.mem.startsWith(u8, line, "\\\\")) lua += 1;
            if (std.mem.indexOf(u8, line, "nvim_bridge") != null) {
                try c.report(file.path, 1, "nvim_bridge has been removed; place Neovim bindings in editor/hosts/nvim", null);
            }
        }
        if (lua > 350) try c.reportFmt(file.path, 1, "embedded Lua grew to {d} lines", .{lua}, null);
    }
    try c.verify(&.{});
}

fn isLocalLuaModule(allocator: std.mem.Allocator, target: []const u8) !bool {
    const path = try allocator.dupe(u8, target);
    defer allocator.free(path);
    std.mem.replaceScalar(u8, path, '.', '/');
    for ([_][]const u8{ ".lua", "/init.lua" }) |suffix| {
        const file = try std.fmt.allocPrint(allocator, "../environment/config/nvim/lua/{s}{s}", .{ path, suffix });
        defer allocator.free(file);
        std.Io.Dir.cwd().access(std.testing.io, file, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        return true;
    }
    return false;
}

test "architecture: Vex features bind host APIs without new local Lua externs" {
    const vex = @import("vex");
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var c = Collector.init(allocator);
    defer c.deinit();
    var dir = try std.Io.Dir.cwd().openDir(io, "../editor", .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".vex")) continue;
        const src = try dir.readFileAlloc(io, entry.path, allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(src);
        var diagnostics = vex.DiagnosticBag{};
        defer diagnostics.deinit(allocator);
        var parsed = try vex.parser.parse(allocator, src, &diagnostics);
        defer parsed.deinit();
        for (parsed.program.decls) |decl| {
            if (decl.kind != .extern_decl) continue;
            const ext = decl.kind.extern_decl;
            if (ext.kind != .lua or !try isLocalLuaModule(allocator, ext.target)) continue;
            for (ext.members) |member| {
                const symbol = switch (member.kind) {
                    .opaque_type => continue,
                    .fn_decl => |f| f.symbol orelse f.name,
                    .event_decl => |event| event.subscribe.func_name,
                };
                const key = try std.fmt.allocPrint(allocator, "{s}:{s}.{s}", .{ entry.path, ext.target, symbol });
                defer allocator.free(key);
                const line = 1 + std.mem.countScalar(u8, src[0..member.span.start], '\n');
                try c.reportFmt(entry.path, line, "bind the host API in Vex instead of adding {s}.{s}", .{ ext.target, symbol }, key);
            }
        }
    }
    try c.verify(&.{
        .{ .key = "hosts/nvim/autocmds.vex:core.system.shutdown.setup" },
        .{ .key = "hosts/nvim/autocmds.vex:ui.vex.register_commands" },
        .{ .key = "hosts/nvim/autocmds.vex:ui.vex.activate_plugins" },
        .{ .key = "hosts/nvim/composer.vex:agent_ui.compose" },
        .{ .key = "hosts/nvim/pane.vex:core.editor.Window.border_sides" },
        .{ .key = "hosts/nvim/pane.vex:core.editor.Window.screen_width" },
        .{ .key = "hosts/nvim/pane.vex:core.editor.Window.screen_height" },
        .{ .key = "hosts/nvim/pane.vex:core.editor.Window.stop_insert" },
        .{ .key = "hosts/nvim/pane.vex:ui.pixel.Backdrop.available" },
        .{ .key = "hosts/nvim/pane.vex:ui.pixel.surface.resolve" },
        .{ .key = "hosts/nvim/pane.vex:ui.pixel.surface.winhl" },
        .{ .key = "hosts/nvim/pane.vex:ui.pixel.surface.window_border" },
        .{ .key = "hosts/nvim/pane.vex:ui.pixel.surface.draw" },
        .{ .key = "hosts/nvim/pane.vex:core.event.async" },
        .{ .key = "hosts/nvim/pane.vex:core.editor.mouse.attach" },
    });
}

test "architecture: editor/std/ stays host-agnostic (no hosts/ imports or vim.* externs)" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var c = Collector.init(allocator);
    defer c.deinit();

    var dir = try std.Io.Dir.cwd().openDir(io, "../editor/std", .{ .iterate = true });
    defer dir.close(io);

    var walker = try dir.walk(allocator);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".vex")) continue;
        const rel = try std.fmt.allocPrint(allocator, "../editor/std/{s}", .{entry.path});
        defer allocator.free(rel);
        const src = try std.Io.Dir.cwd().readFileAlloc(io, rel, allocator, .limited(2 * 1024 * 1024));
        defer allocator.free(src);

        var line_no: usize = 0;
        var it = std.mem.splitScalar(u8, src, '\n');
        while (it.next()) |raw| {
            line_no += 1;
            const trimmed = std.mem.trim(u8, raw, " \t\r");
            if (std.mem.startsWith(u8, trimmed, "//")) continue;
            if (std.mem.startsWith(u8, trimmed, "use ") and std.mem.indexOf(u8, trimmed, "hosts/") != null) {
                try c.report(rel, line_no, "editor/std/ must not import from hosts/", null);
            }
            if (std.mem.indexOf(u8, trimmed, "extern \"vim") != null) {
                try c.report(rel, line_no, "editor/std/ must not declare vim.* externs", null);
            }
        }
    }

    try c.verify(&.{});
}
