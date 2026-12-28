const std = @import("std");
const runtime = @import("../lib/runtime.zig");
const fs = @import("../lib/fs.zig");
const yaml = @import("yaml");
const output = @import("../lib/output.zig");
const mcp = @import("mcp.zig");

pub const Agent = @import("artifact/agent.zig");
pub const Rule = @import("artifact/rule.zig");
pub const Skill = @import("artifact/skill.zig");
pub const exporter = @import("artifact/export.zig");

const Engine = @import("../schemalang/engine.zig").Engine;
const Catalog = @import("../schemalang/resolve.zig").Catalog;
const Schema = @import("../schemalang/ir.zig").Schema;
const validate_mod = @import("../schemalang/core.zig");
const PathExpression = @import("../schemalang/resolve.zig").PathExpression;

const Artifact = @This();

pub const Error = error{
    DirectoryNotFound,
    ParseFailed,
};

allocator: std.mem.Allocator,
artifacts_dir: []const u8,
engine: Engine,
skill_schema: Schema,
rule_schema: Schema,
mcp_schema: Schema,
dialect_schema: Schema,
agent_schema: Schema,
catalog: Catalog,
docs: std.ArrayListUnmanaged(yaml.DocNode) = .empty,

pub fn init(allocator: std.mem.Allocator, tin_dir: []const u8, artifacts_dir: []const u8) !Artifact {
    const owned_dir = try allocator.dupe(u8, artifacts_dir);
    errdefer allocator.free(owned_dir);

    var dir = std.Io.Dir.openDirAbsolute(runtime.io(), owned_dir, .{}) catch {
        return Error.DirectoryNotFound;
    };
    dir.close(runtime.io());

    const schemas_dir = try std.fmt.allocPrint(allocator, "{s}/engine/src/schemas", .{tin_dir});
    defer allocator.free(schemas_dir);

    var engine = try Engine.initWithSchemasDir(allocator, schemas_dir);
    errdefer engine.deinit();

    const skill_schema = try loadSchemaFile(allocator, &engine, schemas_dir, "skill.yaml");
    const rule_schema = try loadSchemaFile(allocator, &engine, schemas_dir, "rule.yaml");
    const mcp_schema = try loadSchemaFile(allocator, &engine, schemas_dir, "mcp.yaml");
    const dialect_schema = try loadSchemaFile(allocator, &engine, schemas_dir, "dialect.yaml");
    const agent_schema = try loadSchemaFile(allocator, &engine, schemas_dir, "agent.yaml");

    return .{
        .allocator = allocator,
        .artifacts_dir = owned_dir,
        .engine = engine,
        .skill_schema = skill_schema,
        .rule_schema = rule_schema,
        .mcp_schema = mcp_schema,
        .dialect_schema = dialect_schema,
        .agent_schema = agent_schema,
        .catalog = Catalog.init(allocator),
    };
}

fn loadSchemaFile(allocator: std.mem.Allocator, engine: *Engine, schemas_dir: []const u8, filename: []const u8) !Schema {
    const path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ schemas_dir, filename });
    defer allocator.free(path);
    const content = try fs.readFileAlloc(allocator, path);
    defer allocator.free(content);
    return engine.loadSchema(content);
}

pub fn deinit(self: *Artifact) void {
    self.catalog.deinit();
    for (self.docs.items) |*doc| doc.deinit();
    self.docs.deinit(self.allocator);
    self.engine.deinit();
    self.allocator.free(self.artifacts_dir);
}

pub fn validate(self: *Artifact) !void {
    var all_pending_refs: std.ArrayListUnmanaged(validate_mod.PendingReference) = .empty;
    defer {
        freePendingRefs(self.allocator, all_pending_refs.items);
        all_pending_refs.deinit(self.allocator);
    }
    var all_diagnostics: std.ArrayListUnmanaged(validate_mod.Diagnostic) = .empty;
    defer {
        for (all_diagnostics.items) |d| {
            self.allocator.free(d.code);
            self.allocator.free(d.message);
        }
        all_diagnostics.deinit(self.allocator);
    }

    try self.processArtifacts("rules", &self.rule_schema, "rule_id", &all_pending_refs, &all_diagnostics);
    try self.processArtifacts("skills", &self.skill_schema, "skill_id", &all_pending_refs, &all_diagnostics);
    try self.processArtifacts("dialects", &self.dialect_schema, "dialect_id", &all_pending_refs, &all_diagnostics);
    try self.processArtifacts("mcp", &self.mcp_schema, "mcp_id", &all_pending_refs, &all_diagnostics);
    try self.processArtifacts("agents", &self.agent_schema, "agent_id", &all_pending_refs, &all_diagnostics);

    for (all_pending_refs.items) |pr| {
        if (pr.catalog_kind) |ck| {
            if (self.catalog.resolve(ck, pr.name) == null) {
                try all_diagnostics.append(self.allocator, .{
                    .severity = .err,
                    .span = pr.span,
                    .code = try self.allocator.dupe(u8, "undefined_reference"),
                    .message = try std.fmt.allocPrint(self.allocator, "undefined reference: {s} ({s})", .{ pr.name, ck }),
                    .related = &.{},
                    .suggestions = &.{},
                });
            }
        }
    }

    if (all_diagnostics.items.len > 0) {
        for (all_diagnostics.items) |d| {
            output.err("[{s}] {s}", .{ d.code, d.message });
        }
        return Error.ParseFailed;
    }
}

fn openArtifactDir(path: []const u8, mode: Discovery, required: bool) !?std.Io.Dir {
    return std.Io.Dir.openDirAbsolute(runtime.io(), path, .{ .iterate = true }) catch |err| {
        if (mode == .best_effort) return null;
        if (err == error.FileNotFound and !required and !fs.pathPresent(path)) return null;
        return err;
    };
}

fn processArtifacts(
    self: *Artifact,
    sub_dir: []const u8,
    schema: *const Schema,
    catalog_kind: []const u8,
    all_pending_refs: *std.ArrayListUnmanaged(validate_mod.PendingReference),
    all_diagnostics: *std.ArrayListUnmanaged(validate_mod.Diagnostic),
) !void {
    const base_dir = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.artifacts_dir, sub_dir });
    defer self.allocator.free(base_dir);

    var dir = try openArtifactDir(base_dir, .strict, false) orelse return;
    defer dir.close(runtime.io());

    var ctx = ValidateCtx{
        .artifact = self,
        .base_dir = base_dir,
        .schema = schema,
        .catalog_kind = catalog_kind,
        .pending = all_pending_refs,
        .diagnostics = all_diagnostics,
    };
    try walkYmlFiles(self.allocator, dir, base_dir, 0, .strict, &ctx, processArtifactFile);
}

const ValidateCtx = struct {
    artifact: *Artifact,
    base_dir: []const u8,
    schema: *const Schema,
    catalog_kind: []const u8,
    pending: *std.ArrayListUnmanaged(validate_mod.PendingReference),
    diagnostics: *std.ArrayListUnmanaged(validate_mod.Diagnostic),
};

fn processArtifactFile(ctx: *ValidateCtx, file_path: []const u8) anyerror!void {
    const self = ctx.artifact;
    const content = try fs.readFileAlloc(self.allocator, file_path);
    defer self.allocator.free(content);
    const id = try deriveId(self.allocator, ctx.base_dir, file_path);
    defer self.allocator.free(id);

    var doc = try yaml.parse(self.allocator, content);
    var doc_retained = false;
    defer if (!doc_retained) doc.deinit();
    var v = validate_mod.Validator.init(self.allocator, null, &self.engine.sublangs, &self.catalog);
    defer v.deinit();
    try validate_mod.validateImpl(&v, ctx.schema, doc.value);

    for (v.diagnostics.items) |d| {
        try ctx.diagnostics.append(self.allocator, try cloneDiagnostic(self.allocator, d));
    }

    try ctx.pending.appendSlice(self.allocator, v.pending_refs.items);
    v.pending_refs.clearAndFree(self.allocator);

    if (!v.hasErrors()) {
        try self.docs.append(self.allocator, doc);
        doc_retained = true;
        try self.catalog.register(ctx.catalog_kind, id, .{
            .span = .{ .file_id = 0, .start = 0, .end = @intCast(content.len) },
            .node = doc.value,
        });
    }
}

const max_walk_depth: u8 = 16;

pub const Discovery = enum { strict, best_effort };

fn walkYmlFiles(
    allocator: std.mem.Allocator,
    dir: std.Io.Dir,
    current_dir: []const u8,
    depth: u8,
    comptime mode: Discovery,
    ctx: anytype,
    comptime onFile: anytype,
) anyerror!void {
    if (depth >= max_walk_depth) {
        if (mode == .strict) return error.ArtifactDepthExceeded;
        return;
    }

    var iter = dir.iterate();
    while (try iter.next(runtime.io())) |entry| {
        const kind = switch (entry.kind) {
            .sym_link => (dir.statFile(runtime.io(), entry.name, .{ .follow_symlinks = true }) catch |err| {
                if (mode == .strict) return err;
                continue;
            }).kind,
            else => entry.kind,
        };
        if (kind == .directory) {
            const sub_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ current_dir, entry.name });
            defer allocator.free(sub_path);
            var sub_dir = dir.openDir(runtime.io(), entry.name, .{ .iterate = true }) catch |err| {
                if (mode == .strict) return err;
                continue;
            };
            defer sub_dir.close(runtime.io());
            try walkYmlFiles(allocator, sub_dir, sub_path, depth + 1, mode, ctx, onFile);
        } else if (kind == .file and std.mem.endsWith(u8, entry.name, ".yml")) {
            const file_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ current_dir, entry.name });
            defer allocator.free(file_path);
            onFile(ctx, file_path) catch |err| {
                if (mode == .strict or err == error.OutOfMemory) return err;
            };
        }
    }
}

fn freePendingRefs(allocator: std.mem.Allocator, refs: []const validate_mod.PendingReference) void {
    for (refs) |pr| {
        allocator.free(pr.name);
        pr.path.deinit(allocator);
    }
}

fn cloneDiagnostic(allocator: std.mem.Allocator, d: validate_mod.Diagnostic) !validate_mod.Diagnostic {
    return .{
        .severity = d.severity,
        .span = d.span,
        .code = try allocator.dupe(u8, d.code),
        .message = try allocator.dupe(u8, d.message),
        .related = &.{},
        .suggestions = &.{},
    };
}

pub fn discoverSkills(self: *const Artifact, allocator: std.mem.Allocator, comptime mode: Discovery) ![]Skill {
    const dir = try std.fmt.allocPrint(allocator, "{s}/skills", .{self.artifacts_dir});
    defer allocator.free(dir);
    return discover(Skill, allocator, dir, mode);
}

pub fn discoverRules(self: *const Artifact, allocator: std.mem.Allocator, comptime mode: Discovery) ![]Rule {
    const dir = try std.fmt.allocPrint(allocator, "{s}/rules", .{self.artifacts_dir});
    defer allocator.free(dir);
    return discover(Rule, allocator, dir, mode);
}

pub fn discoverMcp(self: *const Artifact, allocator: std.mem.Allocator, comptime mode: Discovery) ![]mcp.Server {
    const dir = try std.fmt.allocPrint(allocator, "{s}/mcp", .{self.artifacts_dir});
    defer allocator.free(dir);
    return discover(mcp.Server, allocator, dir, mode);
}

pub fn discoverAgents(self: *const Artifact, allocator: std.mem.Allocator, comptime mode: Discovery) ![]Agent {
    const dir = try std.fmt.allocPrint(allocator, "{s}/agents", .{self.artifacts_dir});
    defer allocator.free(dir);
    return discover(Agent, allocator, dir, mode);
}

pub fn discoverDialects(self: *const Artifact, allocator: std.mem.Allocator, comptime mode: Discovery) ![]mcp.Dialect {
    const dir = try std.fmt.allocPrint(allocator, "{s}/dialects", .{self.artifacts_dir});
    defer allocator.free(dir);
    return discover(mcp.Dialect, allocator, dir, mode);
}

fn discover(comptime T: type, allocator: std.mem.Allocator, base_dir: []const u8, comptime mode: Discovery) ![]T {
    var dir = try openArtifactDir(base_dir, mode, T == Skill) orelse return &.{};
    defer dir.close(runtime.io());

    var items: std.ArrayListUnmanaged(T) = .empty;
    errdefer items.deinit(allocator);
    var ctx = ParseCtx(T){ .allocator = allocator, .base_dir = base_dir, .items = &items };
    try walkYmlFiles(allocator, dir, base_dir, 0, mode, &ctx, parseOneFile);
    return items.toOwnedSlice(allocator);
}

fn ParseCtx(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        base_dir: []const u8,
        items: *std.ArrayListUnmanaged(T),

        const Item = T;
    };
}

fn parseOneFile(ctx: anytype, file_path: []const u8) anyerror!void {
    const T = @TypeOf(ctx.*).Item;
    const allocator = ctx.allocator;
    const content = try fs.readFileAlloc(allocator, file_path);
    defer allocator.free(content);
    var item = try parseYaml(T, allocator, content);
    item.id = try deriveId(allocator, ctx.base_dir, file_path);
    if (@hasField(T, "source_path")) {
        item.source_path = try allocator.dupe(u8, file_path);
    }
    try ctx.items.append(allocator, item);
}

fn parseYaml(comptime T: type, allocator: std.mem.Allocator, content: []const u8) !T {
    var doc = yaml.parse(allocator, content) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return Error.ParseFailed,
    };
    defer doc.deinit();
    if (T == Agent) return Agent.parse(allocator, doc.value);
    if (T == mcp.Server) return mcp.parseServer(allocator, doc.value);
    if (T == mcp.Dialect) return mcp.parseDialect(allocator, doc.value);

    const item = yaml.decode(T, allocator, doc) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return Error.ParseFailed,
    };
    if (@hasDecl(T, "validate")) try item.validate();
    return item;
}

fn deriveId(allocator: std.mem.Allocator, base_dir: []const u8, file_path: []const u8) ![]const u8 {
    const yml_ext = ".yml";
    const prefix_len = base_dir.len + 1;
    if (file_path.len <= prefix_len) return Error.ParseFailed;
    const relative = file_path[prefix_len..];
    if (relative.len < yml_ext.len + 1) return Error.ParseFailed;
    const without_ext = relative[0 .. relative.len - yml_ext.len];
    return try allocator.dupe(u8, without_ext);
}

test "deriveId strips base dir and .yml" {
    const id = try deriveId(std.testing.allocator, "/home/.tin/artifacts/skills", "/home/.tin/artifacts/skills/fs/read.yml");
    defer std.testing.allocator.free(id);
    try std.testing.expectEqualStrings("fs/read", id);
}

test "deriveId handles nested paths" {
    const id = try deriveId(std.testing.allocator, "/artifacts/skills", "/artifacts/skills/git/log.yml");
    defer std.testing.allocator.free(id);
    try std.testing.expectEqualStrings("git/log", id);
}

test "deriveId handles single level" {
    const id = try deriveId(std.testing.allocator, "/artifacts/rules", "/artifacts/rules/clarity.yml");
    defer std.testing.allocator.free(id);
    try std.testing.expectEqualStrings("clarity", id);
}

test "deriveId rejects path equal to base dir" {
    try std.testing.expectError(Error.ParseFailed, deriveId(std.testing.allocator, "/artifacts/skills", "/artifacts/skills"));
}

test "deriveId rejects too-short relative path" {
    try std.testing.expectError(Error.ParseFailed, deriveId(std.testing.allocator, "/artifacts/skills", "/artifacts/skills/a.ym"));
}

test "freePendingRefs releases reference names and paths" {
    const allocator = std.testing.allocator;
    var refs: std.ArrayListUnmanaged(validate_mod.PendingReference) = .empty;
    defer refs.deinit(allocator);
    try refs.append(allocator, .{
        .span = .{ .file_id = 0, .start = 0, .end = 0 },
        .kind = "rule_id",
        .name = try allocator.dupe(u8, "some_rule"),
        .path = try PathExpression.parse(allocator, "#/rules/**"),
    });

    freePendingRefs(allocator, refs.items);
}

test {
    _ = Agent;
    _ = Rule;
    _ = Skill;
    _ = @import("artifact/export.zig");
}

test "strict discovery propagates failures and records source_path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try fs.realPathAlloc(std.testing.allocator, tmp.parent_dir, &tmp.sub_path);
    defer std.testing.allocator.free(base);

    const skills_dir = try std.fs.path.join(a, &.{ base, "skills" });
    try fs.ensureDirectoryExists(skills_dir);
    try fs.writeFile(try std.fs.path.join(a, &.{ skills_dir, "alpha.yml" }), "description: a\nsystem: s\n");

    const found = try discover(Skill, a, skills_dir, .strict);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings("alpha", found[0].id);
    try std.testing.expect(found[0].source_path != null);

    const missing = try std.fs.path.join(a, &.{ base, "nope" });
    try std.testing.expectError(error.FileNotFound, discover(Skill, a, missing, .strict));

    try fs.writeFile(try std.fs.path.join(a, &.{ skills_dir, "bad.yml" }), "description: [unterminated\n");
    try std.testing.expectError(Error.ParseFailed, discover(Skill, a, skills_dir, .strict));
}

test "strict discovery follows symlinked skill files and directories" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try fs.realPathAlloc(std.testing.allocator, tmp.parent_dir, &tmp.sub_path);
    defer std.testing.allocator.free(base);

    const tracked = try std.fs.path.join(a, &.{ base, "tracked" });
    const tracked_sub = try std.fs.path.join(a, &.{ tracked, "nested" });
    const skills_dir = try std.fs.path.join(a, &.{ base, "skills" });
    try fs.ensureDirectoryExists(tracked_sub);
    try fs.ensureDirectoryExists(skills_dir);

    const src_file = try std.fs.path.join(a, &.{ tracked, "direct.yml" });
    try fs.writeFile(src_file, "description: d\nsystem: s\n");
    try fs.writeFile(try std.fs.path.join(a, &.{ tracked_sub, "deep.yml" }), "description: n\nsystem: s\n");

    const dst_file = try std.fs.path.join(a, &.{ skills_dir, "direct.yml" });
    const dst_sub = try std.fs.path.join(a, &.{ skills_dir, "nested" });
    try std.Io.Dir.symLinkAbsolute(runtime.io(), src_file, dst_file, .{});
    try std.Io.Dir.symLinkAbsolute(runtime.io(), tracked_sub, dst_sub, .{ .is_directory = true });

    const found = try discover(Skill, a, skills_dir, .strict);
    try std.testing.expectEqual(@as(usize, 2), found.len);
}
