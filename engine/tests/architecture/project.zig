const std = @import("std");
const Ast = std.zig.Ast;

pub const max_file_bytes: usize = 2 * 1024 * 1024;
const max_walk_depth: usize = 16;

pub const Layer = enum {
    root,
    foundation,
    gfx,
    yaml,
    schema,
    vex,
    tin,
    core,
    commands,
    tests,
};

pub const TokenRange = struct {
    start: Ast.TokenIndex,
    end: Ast.TokenIndex,
};

pub const SourceFile = struct {
    path: []const u8,
    layer: Layer,
    source: [:0]const u8,
    tree: Ast,
    test_ranges: []const TokenRange,

    pub fn deinit(self: *SourceFile, allocator: std.mem.Allocator) void {
        self.tree.deinit(allocator);
        allocator.free(self.source);
        allocator.free(self.path);
        allocator.free(self.test_ranges);
    }

    pub fn isInTest(self: *const SourceFile, token: Ast.TokenIndex) bool {
        for (self.test_ranges) |range| {
            if (token >= range.start and token <= range.end) return true;
        }
        return false;
    }

    pub fn lineOf(self: *const SourceFile, token: Ast.TokenIndex) usize {
        return self.tree.tokenLocation(0, token).line + 1;
    }

    pub fn isProdSrc(self: *const SourceFile) bool {
        return self.layer != .tests and !std.mem.endsWith(u8, self.path, "_test.zig") and
            !std.mem.eql(u8, self.path, "src/lang/schema/expression_suite_main.zig");
    }
};

pub const Project = struct {
    allocator: std.mem.Allocator,
    files: []SourceFile,

    pub fn scan(allocator: std.mem.Allocator, io: std.Io) !Project {
        var paths: std.ArrayListUnmanaged([]const u8) = .empty;
        errdefer {
            for (paths.items) |p| allocator.free(p);
            paths.deinit(allocator);
        }

        try walkDir(allocator, io, "src", 0, &paths);
        try walkDir(allocator, io, "tests", 0, &paths);
        try paths.append(allocator, try allocator.dupe(u8, "build.zig"));

        std.mem.sort([]const u8, paths.items, {}, lessThanPath);

        var files: std.ArrayListUnmanaged(SourceFile) = .empty;
        errdefer {
            for (files.items) |*f| f.deinit(allocator);
            files.deinit(allocator);
        }

        for (paths.items) |rel_path| {
            const raw = try std.Io.Dir.cwd().readFileAlloc(io, rel_path, allocator, .limited(max_file_bytes));
            defer allocator.free(raw);

            const source = try allocator.allocSentinel(u8, raw.len, 0);
            errdefer allocator.free(source);
            @memcpy(source, raw);

            var tree = try Ast.parse(allocator, source, .{});
            errdefer tree.deinit(allocator);

            const ranges = try collectTestRanges(allocator, &tree);
            errdefer allocator.free(ranges);

            try files.append(allocator, .{
                .path = rel_path,
                .layer = classifyLayer(rel_path),
                .source = source,
                .tree = tree,
                .test_ranges = ranges,
            });
        }
        paths.deinit(allocator);

        return .{
            .allocator = allocator,
            .files = try files.toOwnedSlice(allocator),
        };
    }

    pub fn deinit(self: *Project) void {
        for (self.files) |*f| f.deinit(self.allocator);
        self.allocator.free(self.files);
    }
};

fn lessThanPath(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn walkDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    depth: usize,
    out: *std.ArrayListUnmanaged([]const u8),
) !void {
    if (depth >= max_walk_depth) return;

    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".")) continue;

        const child = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ dir_path, entry.name });
        errdefer allocator.free(child);

        switch (entry.kind) {
            .directory => {
                try walkDir(allocator, io, child, depth + 1, out);
                allocator.free(child);
            },
            .file => {
                if (std.mem.endsWith(u8, entry.name, ".zig")) {
                    try out.append(allocator, child);
                } else {
                    allocator.free(child);
                }
            },
            else => allocator.free(child),
        }
    }
}

pub fn classifyLayer(path: []const u8) Layer {
    if (std.mem.startsWith(u8, path, "src/foundation/")) return .foundation;
    if (std.mem.startsWith(u8, path, "src/gfx/")) return .gfx;
    if (std.mem.startsWith(u8, path, "src/lang/yaml/")) return .yaml;
    if (std.mem.startsWith(u8, path, "src/lang/schema/")) return .schema;
    if (std.mem.startsWith(u8, path, "src/lang/vex/")) return .vex;
    if (std.mem.startsWith(u8, path, "src/tin/core/")) return .core;
    if (std.mem.startsWith(u8, path, "src/tin/commands/")) return .commands;
    if (std.mem.startsWith(u8, path, "src/tin/")) return .tin;
    if (std.mem.startsWith(u8, path, "tests/")) return .tests;
    return .root;
}

fn collectTestRanges(allocator: std.mem.Allocator, tree: *const Ast) ![]const TokenRange {
    var ranges: std.ArrayListUnmanaged(TokenRange) = .empty;
    errdefer ranges.deinit(allocator);

    for (0..tree.nodes.len) |raw_idx| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(raw_idx));
        if (tree.nodeTag(node) == .test_decl) {
            try ranges.append(allocator, .{
                .start = tree.firstToken(node),
                .end = tree.lastToken(node),
            });
        }
    }
    return ranges.toOwnedSlice(allocator);
}

pub fn nodeCount(tree: *const Ast) usize {
    return tree.nodes.len;
}

pub fn resolveRelativePath(allocator: std.mem.Allocator, from_file: []const u8, import_spec: []const u8) ![]const u8 {
    const dir = std.fs.path.dirname(from_file) orelse ".";
    const joined = try std.fs.path.join(allocator, &.{ dir, import_spec });
    defer allocator.free(joined);
    return std.fs.path.resolvePosix(allocator, &.{joined});
}

pub fn stripQuotes(token_slice: []const u8) ?[]const u8 {
    if (token_slice.len < 2) return null;
    if (token_slice[0] != '"' or token_slice[token_slice.len - 1] != '"') return null;
    return token_slice[1 .. token_slice.len - 1];
}

pub fn fieldAccessChain(allocator: std.mem.Allocator, tree: *const Ast, node: Ast.Node.Index) ![]const u8 {
    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    defer parts.deinit(allocator);

    var cur = node;
    var steps: usize = 0;
    while (steps < 32) : (steps += 1) {
        switch (tree.nodeTag(cur)) {
            .field_access => {
                const data = tree.nodeData(cur).node_and_token;
                try parts.append(allocator, tree.tokenSlice(data[1]));
                cur = data[0];
            },
            .identifier => {
                try parts.append(allocator, tree.tokenSlice(tree.nodeMainToken(cur)));
                break;
            },
            else => break,
        }
    }

    std.mem.reverse([]const u8, parts.items);
    return std.mem.join(allocator, ".", parts.items);
}

pub fn nodeContainsIdent(tree: *const Ast, node: Ast.Node.Index, needle: []const u8) bool {
    const first = tree.firstToken(node);
    const last = tree.lastToken(node);
    var tok = first;
    while (tok <= last) : (tok += 1) {
        if (tree.tokenTag(tok) == .identifier and std.mem.eql(u8, tree.tokenSlice(tok), needle)) {
            return true;
        }
    }
    return false;
}
