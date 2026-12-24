const std = @import("std");
const yaml = @import("yaml");
const fs = @import("../lib/fs.zig");
const output = @import("../lib/output.zig");
const runtime = @import("../lib/runtime.zig");
const Paths = @import("environment/paths.zig");
const Engine = @import("../schemalang/engine.zig").Engine;
const validation = @import("../schemalang/core.zig");
const diag = @import("../schemalang/diagnostic.zig");
const Recipe = @import("recipe.zig");

const Lock = @This();
const Input = struct {
    path: []const u8,
    origin: []const u8,
    sha256: []const u8,

    fn lessThan(_: void, a: Input, b: Input) bool {
        return std.mem.lessThan(u8, a.path, b.path);
    }
};

const builtin = @import("builtin");
const target = @tagName(builtin.os.tag) ++ "-" ++ @tagName(builtin.cpu.arch);
const Pin = struct { recipe: []const u8, step: usize, version: []const u8 };
const Manifest = struct { version: u32, inputs: []const Input };
const declaration = "lock-inputs.yml";
const Digest = std.crypto.hash.sha2.Sha256;

path: []const u8,
inputs: std.ArrayListUnmanaged(Input) = .empty,
catalog: Recipe.Catalog = .empty,

fn add(self: *Lock, allocator: std.mem.Allocator, path: []const u8, origin: []const u8, digest: [32]u8) !void {
    try self.inputs.append(allocator, .{
        .path = path,
        .origin = origin,
        .sha256 = try allocator.dupe(u8, &std.fmt.bytesToHex(digest, .lower)),
    });
}

fn visit(self: *const Lock, allocator: std.mem.Allocator, states: *std.StringHashMapUnmanaged(bool), name: []const u8, depth: usize) !void {
    if (depth > 128) return error.RecipeDepthExceeded;
    const state = try states.getOrPut(allocator, name);
    if (state.found_existing) {
        if (!state.value_ptr.*) return error.CircularRecipe;
        return;
    }
    state.value_ptr.* = false;
    const recipe = self.catalog.get(name) orelse {
        output.err("missing or dynamic recipe reference: {s}", .{name});
        return error.UnlockedRecipe;
    };
    for (recipe.steps) |step| {
        if (step.action == .recipe) try self.visit(allocator, states, step.action.recipe, depth + 1);
    }
    states.getPtr(name).?.* = true;
}

fn hashFile(root: std.Io.Dir, path: []const u8) ![32]u8 {
    const io = runtime.io();
    var dir = root;
    defer if (dir.handle != root.handle) dir.close(io);
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (!Paths.RecipeSearch.isSafeName(part)) return error.InvalidLockPath;
        for (part) |c| {
            if (c < 32 or c == '"' or c == 127) return error.InvalidLockPath;
        }
        if (parts.peek() != null) {
            const child = try dir.openDir(io, part, .{ .follow_symlinks = false });
            if (dir.handle != root.handle) dir.close(io);
            dir = child;
            continue;
        }
        const stat = try dir.statFile(io, part, .{ .follow_symlinks = false });
        if (stat.kind != .file) return error.InvalidLockFile;
        const file = try dir.openFile(io, part, .{ .follow_symlinks = false });
        defer file.close(io);
        var hash = Digest.init(.{});
        var buf: [64 * 1024]u8 = undefined;
        var offset: u64 = 0;
        while (true) {
            const n = try file.readPositionalAll(io, &buf, offset);
            if (n == 0) break;
            hash.update(buf[0..n]);
            offset += n;
        }
        return hash.finalResult();
    }
    return error.InvalidLockPath;
}

fn collectFiles(self: *Lock, allocator: std.mem.Allocator, root: []const u8) !void {
    const path = try std.fs.path.join(allocator, &.{ root, declaration });
    if (!fs.pathPresent(path)) return;
    const io = runtime.io();
    const dir = try std.Io.Dir.openDirAbsolute(io, root, .{});
    defer dir.close(io);
    const stat = try dir.statFile(io, declaration, .{ .follow_symlinks = false });
    if (stat.kind != .file) return error.InvalidLockFile;
    const bytes = try fs.readFileAlloc(allocator, path);
    defer allocator.free(bytes);
    var doc = try yaml.parse(allocator, bytes);
    defer doc.deinit();
    const spec = try yaml.decode(struct { files: []const []const u8 }, allocator, doc);
    for (spec.files) |relative| {
        if (std.mem.eql(u8, relative, "tin.lock.yml") or std.mem.eql(u8, relative, declaration)) return error.InvalidLockPath;
        const digest = hashFile(dir, relative) catch |err| {
            output.err("cannot lock {s}: {s}", .{ relative, @errorName(err) });
            return err;
        };
        try self.add(allocator, relative, "repo", digest);
    }
}

pub fn filePath(allocator: std.mem.Allocator, paths: Paths) ![]const u8 {
    return std.fs.path.join(allocator, &.{ paths.tin_dir, "environment", "tin.lock.yml" });
}

pub fn collect(allocator: std.mem.Allocator, paths: Paths) !*Lock {
    const self = try allocator.create(Lock);
    const root = try std.fs.path.join(allocator, &.{ paths.tin_dir, "environment" });
    self.* = .{ .path = try filePath(allocator, paths) };
    const search = try paths.recipeSearch(allocator);
    defer search.deinit(allocator);
    const io = runtime.io();
    const schemas = try paths.schemasDir(allocator);
    var engine = try Engine.initWithSchemasDir(allocator, schemas);
    defer engine.deinit();
    const schema_bytes = @embedFile("../schemas/recipe.yaml");
    const schema = try engine.loadSchema(schema_bytes);
    var schema_doc = try yaml.parse(allocator, schema_bytes);
    defer schema_doc.deinit();
    var resolver = try validation.Resolver.build(allocator, &schema_doc);
    defer resolver.deinit();
    for (search.layers[0..search.count]) |layer| {
        var dir = std.Io.Dir.openDirAbsolute(io, layer.dir, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        defer dir.close(io);
        var iter = dir.iterate();
        while (try iter.next(io)) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".yml")) continue;
            const name = entry.name[0 .. entry.name.len - 4];
            if (self.catalog.contains(name)) continue;
            if (entry.kind != .file or !Paths.RecipeSearch.isSafeName(name)) return error.InvalidRecipeFile;
            for (name) |c| {
                if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c != '_') return error.InvalidRecipeName;
            }
            const path = try std.fs.path.join(allocator, &.{ layer.dir, entry.name });
            const data = try fs.readFileAlloc(allocator, path);
            defer allocator.free(data);
            var doc = try yaml.parse(allocator, data);
            defer doc.deinit();
            const diagnostics = try validation.validate(allocator, &schema, doc.value, &resolver, &engine.sublangs, null);
            if (diagnostics.len != 0) {
                output.err("recipe failed validation: {s}", .{path});
                diag.printDiagnostics(diagnostics);
                return error.InvalidRecipe;
            }
            var recipe = Recipe.parse(allocator, data) catch |err| {
                output.err("cannot lock {s}: {s}", .{ path, @errorName(err) });
                return err;
            };
            recipe.catalog = &self.catalog;
            try self.catalog.put(allocator, try allocator.dupe(u8, name), recipe);
            var digest: [32]u8 = undefined;
            Digest.hash(data, &digest, .{});
            try self.add(allocator, try std.fmt.allocPrint(allocator, "recipes/{s}", .{entry.name}), layer.origin, digest);
        }
    }
    try self.collectFiles(allocator, root);
    if (self.inputs.items.len == 0) return error.NoLockInputs;
    var states: std.StringHashMapUnmanaged(bool) = .empty;
    defer states.deinit(allocator);
    var names = self.catalog.keyIterator();
    while (names.next()) |name| try self.visit(allocator, &states, name.*, 0);
    std.mem.sort(Input, self.inputs.items, {}, Input.lessThan);
    for (self.inputs.items[1..], self.inputs.items[0 .. self.inputs.items.len - 1]) |current, previous| {
        if (std.mem.eql(u8, current.path, previous.path)) return error.DuplicateLockInput;
    }
    return self;
}

fn captureVersions(self: *const Lock, allocator: std.mem.Allocator, writer: *std.Io.Writer) !void {
    try writer.print("target: {s}\n", .{target});
    var count: usize = 0;
    for (self.inputs.items) |input| {
        if (!std.mem.startsWith(u8, input.path, "recipes/") or !std.mem.endsWith(u8, input.path, ".yml")) continue;
        const name = input.path[8 .. input.path.len - 4];
        const recipe = self.catalog.get(name) orelse continue;
        for (recipe.steps, 1..) |step, index| {
            if (!step.hasVersion() or !try Recipe.enabled(allocator, step)) continue;
            const value = step.version(allocator) catch |err| {
                output.err("cannot capture {s} step {d}: {s}", .{ name, index, @errorName(err) });
                return err;
            };
            if (count == 0) try writer.writeAll("packages:\n");
            try writer.print("  - recipe: \"{s}\"\n    step: {d}\n    version: \"{s}\"\n", .{ name, index, value });
            count += 1;
        }
    }
    if (count == 0) return error.NoVersionProbes;
}

fn loadVersions(self: *const Lock, allocator: std.mem.Allocator, doc: yaml.DocNode) !void {
    const platform = doc.getMapping("target") orelse {
        if (doc.getMapping("packages") != null) return error.MissingLockTarget;
        return;
    };
    if (!std.mem.eql(u8, platform.getString() orelse return error.InvalidTarget, target)) return error.WrongLockTarget;
    const pins = try yaml.decodeValue([]const Pin, allocator, doc.getMapping("packages") orelse return error.MissingPackageVersions);
    for (pins) |pin| {
        const recipe = self.catalog.get(pin.recipe) orelse return error.UnlockedRecipe;
        if (pin.step == 0 or pin.step > recipe.steps.len or pin.version.len == 0) return error.InvalidPackagePin;
        const step = &recipe.steps[pin.step - 1];
        if (!step.hasVersion() or step.expected != null) return error.InvalidPackagePin;
        step.expected = pin.version;
    }
    var recipes = self.catalog.valueIterator();
    while (recipes.next()) |recipe| {
        for (recipe.steps) |step| {
            if (step.hasVersion() and step.expected == null and try Recipe.enabled(allocator, step)) return error.MissingPackageVersions;
        }
    }
}

pub fn save(self: *const Lock, allocator: std.mem.Allocator, capture: bool) !void {
    if (!capture and fs.pathPresent(self.path)) {
        const previous = try fs.readFileAlloc(allocator, self.path);
        defer allocator.free(previous);
        var doc = try yaml.parse(allocator, previous);
        defer doc.deinit();
        if (doc.getMapping("target") != null or doc.getMapping("packages") != null) return error.UseCaptureToRefreshVersions;
    }
    var buf: std.Io.Writer.Allocating = .init(allocator);
    defer buf.deinit();
    try buf.writer.writeAll("version: 1\ninputs:\n");
    for (self.inputs.items) |input| {
        try buf.writer.print("  - path: \"{s}\"\n    origin: {s}\n    sha256: \"{s}\"\n", .{ input.path, input.origin, input.sha256 });
    }
    if (capture) try self.captureVersions(allocator, &buf.writer);
    if (buf.written().len > 256 * 1024) return error.LockTooLarge;
    try fs.writeAtomic(allocator, self.path, buf.written());
}

pub fn check(self: *const Lock, allocator: std.mem.Allocator) !void {
    const bytes = try fs.readFileAlloc(allocator, self.path);
    defer allocator.free(bytes);
    var doc = try yaml.parse(allocator, bytes);
    defer doc.deinit();
    const manifest = try yaml.decode(Manifest, allocator, doc);
    if (manifest.version != 1) return error.UnsupportedLockVersion;
    var expected: std.StringHashMapUnmanaged(Input) = .empty;
    defer expected.deinit(allocator);
    for (manifest.inputs) |input| {
        if (expected.contains(input.path)) return error.DuplicateLockInput;
        try expected.put(allocator, input.path, input);
    }
    var stale = false;
    for (self.inputs.items) |input| {
        if (expected.fetchRemove(input.path)) |pair| {
            if (std.mem.eql(u8, pair.value.origin, input.origin) and std.mem.eql(u8, pair.value.sha256, input.sha256)) continue;
            output.err("changed lock input: {s} ({s} -> {s})", .{ input.path, pair.value.origin, input.origin });
        } else output.err("unlocked input: {s}", .{input.path});
        stale = true;
    }
    var missing = expected.keyIterator();
    while (missing.next()) |key| {
        output.err("missing lock input: {s}", .{key.*});
        stale = true;
    }
    if (stale) return error.LockMismatch;
    try self.loadVersions(allocator, doc);
}
