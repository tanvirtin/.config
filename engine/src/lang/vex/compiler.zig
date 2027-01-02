const std = @import("std");
const builtin = @import("builtin");
const diag_mod = @import("diagnostic.zig");
pub const DiagnosticBag = diag_mod.Bag;
const ast = @import("ast.zig");
pub const parser = @import("parser.zig");
pub const checker = @import("checker.zig");
pub const formatter = @import("fmt.zig");
pub const lexer = @import("lexer.zig");
pub const ljbc_format = @import("backend/ljbc_format.zig");
const ir = @import("ir.zig");
const ir_verify = @import("ir_verify.zig");
const lower_mod = @import("lower.zig");
const runtime = @import("backend/runtime.zig");
const ljbc = @import("backend/ljbc.zig");
const nvim = @import("backend/nvim.zig");

const max_source_bytes: usize = 4 * 1024 * 1024;
const max_import_depth: usize = 32;

const vex_view_rt_combined = blk: {
    const buf = @embedFile("vex_buffer_rt");
    const view = @embedFile("vex_view_rt");
    const prefix = "use ./buffer\n";
    if (!std.mem.startsWith(u8, view, prefix)) {
        @compileError("editor/hosts/nvim/view.vex must begin with 'use ./buffer'");
    }
    break :blk buf ++ "\n" ++ view[prefix.len..];
};

const vex_async_rt_src = @embedFile("vex_async_rt");

const AsyncRuntime = struct {
    parsed: ast.ParsedAst,
    compiled: ir.CompiledIr,

    fn compile(allocator: std.mem.Allocator) !AsyncRuntime {
        var diags = diag_mod.Bag{};
        defer diags.deinit(allocator);
        var parsed = try parser.parse(allocator, vex_async_rt_src, &diags);
        errdefer parsed.deinit();
        var compiled = try lower_mod.lower(allocator, "std/async.vex", vex_async_rt_src, parsed.program, &diags, .{});
        errdefer compiled.deinit();
        if (builtin.is_test or builtin.mode == .debug) {
            ir_verify.verify(&compiled.module) catch |err| {
                std.debug.panic("Vex async runtime IR verification failed: {s}", .{@errorName(err)});
            };
        }
        return .{ .parsed = parsed, .compiled = compiled };
    }

    fn deinit(self: *AsyncRuntime) void {
        self.compiled.deinit();
        self.parsed.deinit();
    }
};

const ViewRuntime = struct {
    parsed: ast.ParsedAst,
    compiled: ir.CompiledIr,

    fn compile(allocator: std.mem.Allocator) !ViewRuntime {
        var diags = diag_mod.Bag{};
        defer diags.deinit(allocator);
        var parsed = try parser.parse(allocator, vex_view_rt_combined, &diags);
        errdefer parsed.deinit();
        var compiled = try lower_mod.lower(allocator, "hosts/nvim/view.vex", vex_view_rt_combined, parsed.program, &diags, .{});
        errdefer compiled.deinit();
        if (builtin.is_test or builtin.mode == .debug) {
            ir_verify.verify(&compiled.module) catch |err| {
                std.debug.panic("Vex view runtime IR verification failed: {s}", .{@errorName(err)});
            };
        }
        return .{ .parsed = parsed, .compiled = compiled };
    }

    fn deinit(self: *ViewRuntime) void {
        self.compiled.deinit();
        self.parsed.deinit();
    }
};

pub const EmitTarget = enum {
    ljbc,
    nvim,
};

pub const CompileResult = struct {
    output: []u8,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *CompileResult) void {
        self.allocator.free(self.output);
    }
};

pub const evidence = @import("parser_evidence.zig");

fn parseSource(allocator: std.mem.Allocator, source: []const u8, diags: *diag_mod.Bag, recover: bool, trace: ?*evidence.Trace) !ast.ParsedAst {
    var parsed = try parser.parseObserved(allocator, source, diags, trace);
    errdefer parsed.deinit();
    if (!recover and diags.hasErrors()) return error.SyntaxError;
    var bad_bridge = false;
    for (parsed.program.decls) |decl| {
        if (decl.kind != .extern_decl) continue;
        const ext = decl.kind.extern_decl;
        if (ext.kind != .lua or !std.mem.eql(u8, ext.target, "nvim")) continue;
        try diags.addError(allocator, decl.span, "extern \"nvim\" bridge has been removed; use direct extern \"vim.*\" bindings");
        bad_bridge = true;
    }
    if (bad_bridge and !recover) return error.ImportError;
    return parsed;
}

pub fn compileSource(
    allocator: std.mem.Allocator,
    filename: []const u8,
    source: []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
) !CompileResult {
    return compileObserved(allocator, filename, source, target, diags, null);
}

pub fn compileObserved(
    allocator: std.mem.Allocator,
    filename: []const u8,
    source: []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
    trace: ?*evidence.Trace,
) !CompileResult {
    var parsed = try parseSource(allocator, source, diags, false, trace);
    defer parsed.deinit();

    var compiled = try lower_mod.lower(allocator, filename, source, parsed.program, diags, .{});
    defer compiled.deinit();

    if (builtin.is_test or builtin.mode == .debug) {
        ir_verify.verify(&compiled.module) catch |err| {
            std.debug.panic("Vex IR verification failed ({s}): {s}", .{ filename, @errorName(err) });
        };
    }

    var view_rt: ?ViewRuntime = if (runtime.needsViews(&compiled.module)) try ViewRuntime.compile(allocator) else null;
    defer if (view_rt) |*vr| vr.deinit();
    const views_ptr: ?*const ir.Module = if (view_rt) |*vr| &vr.compiled.module else null;

    var async_rt: ?AsyncRuntime = if (compiled.module.uses_async) try AsyncRuntime.compile(allocator) else null;
    defer if (async_rt) |*ar| ar.deinit();
    const async_ptr: ?*const ir.Module = if (async_rt) |*ar| &ar.compiled.module else null;

    const bytes = switch (target) {
        .ljbc => try ljbc.emit(allocator, &compiled.module, views_ptr, async_ptr),
        .nvim => try nvim.emit(allocator, &compiled.module, views_ptr, async_ptr),
    };
    return .{
        .output = bytes,
        .allocator = allocator,
    };
}

const LoadedFile = struct {
    path: []u8,
    source: []u8,
    parsed: ast.ParsedAst,

    fn deinit(self: *LoadedFile, allocator: std.mem.Allocator) void {
        self.parsed.deinit();
        allocator.free(self.source);
        allocator.free(self.path);
    }
};

const SeenMethod = struct {
    receiver: []const u8,
    name: []const u8,
};

const ImportLoader = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    diags: *diag_mod.Bag,
    documents: ?*const Documents = null,
    recover: bool = false,
    include_tests: bool = false,
    audit_aliases: bool = false,
    loaded: std.ArrayListUnmanaged(LoadedFile) = .empty,
    visiting: std.ArrayListUnmanaged([]const u8) = .empty,
    visited: std.StringHashMapUnmanaged(void) = .empty,
    merged_decls: std.ArrayListUnmanaged(ast.Decl) = .empty,
    seen_names: std.StringHashMapUnmanaged(void) = .empty,
    seen_methods: std.ArrayListUnmanaged(SeenMethod) = .empty,

    fn deinit(self: *ImportLoader) void {
        for (self.loaded.items) |*lf| lf.deinit(self.allocator);
        self.loaded.deinit(self.allocator);
        self.visiting.deinit(self.allocator);
        self.visited.deinit(self.allocator);
        self.merged_decls.deinit(self.allocator);
        self.seen_names.deinit(self.allocator);
        self.seen_methods.deinit(self.allocator);
    }

    fn hasSeenMethod(self: *const ImportLoader, receiver: []const u8, name: []const u8) bool {
        for (self.seen_methods.items) |m| {
            if (std.mem.eql(u8, m.receiver, receiver) and std.mem.eql(u8, m.name, name)) return true;
        }
        return false;
    }

    fn loadGraph(self: *ImportLoader, raw_path: []const u8, is_entry: bool, depth: usize) anyerror![]const u8 {
        if (depth >= max_import_depth) {
            try self.diags.addError(self.allocator, .empty, "maximum import depth exceeded");
            return error.ImportError;
        }
        const norm = try std.fs.path.resolvePosix(self.allocator, &.{raw_path});
        var owns_norm = true;
        errdefer if (owns_norm) self.allocator.free(norm);

        for (self.visiting.items) |v| {
            if (std.mem.eql(u8, v, norm)) {
                try self.diags.addErrorFmt(self.allocator, .empty, "cyclic import detected involving '{s}'", .{norm});
                return error.ImportError;
            }
        }
        if (self.visited.contains(norm)) {
            self.allocator.free(norm);
            owns_norm = false;
            return "";
        }

        const open = if (self.documents) |documents| documents.get(norm) else null;
        const source = if (open) |text| try self.allocator.dupe(u8, text) else std.Io.Dir.cwd().readFileAlloc(self.io, norm, self.allocator, .limited(max_source_bytes)) catch |err| {
            try self.diags.addErrorFmt(self.allocator, .empty, "cannot read '{s}': {s}", .{ norm, @errorName(err) });
            return error.ImportError;
        };
        var owns_source = true;
        errdefer if (owns_source) self.allocator.free(source);

        var parsed = parseSource(self.allocator, source, self.diags, self.recover and is_entry, null) catch |err| {
            if (!is_entry and self.diags.failed_import == null) {
                self.diags.failed_import = norm;
                owns_norm = false;
            }
            return err;
        };
        var owns_parsed = true;
        errdefer if (owns_parsed) parsed.deinit();

        const idx = self.loaded.items.len;
        try self.loaded.append(self.allocator, .{
            .path = norm,
            .source = source,
            .parsed = parsed,
        });
        owns_norm = false;
        owns_source = false;
        owns_parsed = false;
        const stored_path = self.loaded.items[idx].path;
        const stored_source = self.loaded.items[idx].source;
        const uses = self.loaded.items[idx].parsed.program.uses;
        const decls = self.loaded.items[idx].parsed.program.decls;

        try self.visiting.append(self.allocator, stored_path);
        defer _ = self.visiting.pop();

        const dir = std.fs.path.dirname(stored_path) orelse ".";
        const used_non_test = if (!self.include_tests and hasAnyTestDecl(decls))
            try collectNonTestIdents(self.allocator, stored_source, self.loaded.items[idx].parsed.tokens, uses, decls)
        else
            null;
        defer if (used_non_test) |*m| {
            var mut = m.*;
            mut.deinit(self.allocator);
        };
        for (uses) |u| {
            if (used_non_test) |*unt| {
                if (isTestOnlyUse(u, unt)) continue;
            }
            const rel = if (std.mem.endsWith(u8, u.path, ".vex"))
                try self.allocator.dupe(u8, u.path)
            else
                try std.fmt.allocPrint(self.allocator, "{s}.vex", .{u.path});
            defer self.allocator.free(rel);
            const joined = try std.fs.path.join(self.allocator, &.{ dir, rel });
            defer self.allocator.free(joined);
            _ = try self.loadGraph(joined, false, depth + 1);

            // Validate selective import symbols exist and are exported by target module
            if (u.items.len > 0) {
                const resolved_target = try std.fs.path.resolvePosix(self.allocator, &.{joined});
                defer self.allocator.free(resolved_target);
                const target_lf = self.findLoaded(resolved_target);
                if (target_lf) |tlf| {
                    for (u.items) |it| {
                        if (!moduleExportsSymbol(tlf.parsed.program.decls, it.name)) {
                            try self.diags.addErrorFmt(self.allocator, it.span, "module '{s}' does not export '{s}'", .{ u.path, it.name });
                            return error.ImportError;
                        }
                    }
                }
            }
        }

        try self.visited.put(self.allocator, stored_path, {});

        for (decls) |d| {
            if (d.kind == .test_decl and (!is_entry or !self.include_tests)) continue;
            var copy = d;
            if (!is_entry) copy.is_exported = false;
            if (d.kind == .fn_decl and d.kind.fn_decl.receiver != null) {
                const fd = d.kind.fn_decl;
                if (!is_entry and self.hasSeenMethod(fd.receiver.?, fd.name)) continue;
                try self.seen_methods.append(self.allocator, .{ .receiver = fd.receiver.?, .name = fd.name });
            } else if (declSymbolName(d)) |sname| {
                if (!is_entry and self.seen_names.contains(sname)) continue;
                try self.seen_names.put(self.allocator, sname, {});
            }
            try self.merged_decls.append(self.allocator, copy);
        }

        return stored_source;
    }

    fn findLoaded(self: *const ImportLoader, norm_path: []const u8) ?*const LoadedFile {
        for (self.loaded.items) |*lf| {
            if (std.mem.eql(u8, lf.path, norm_path)) return lf;
        }
        return null;
    }
};

pub fn declSymbolName(d: ast.Decl) ?[]const u8 {
    return switch (d.kind) {
        .const_decl => |c| c.name,
        .struct_decl => |s| s.name,
        .enum_decl => |e| e.name,
        .fn_decl => |f| if (f.receiver != null) null else f.name,
        .store_decl => |s| s.name,
        .view_decl => |v| v.name,
        .extern_decl, .test_decl, .invalid => null,
    };
}

fn hasAnyTestDecl(decls: []const ast.Decl) bool {
    for (decls) |d| if (d.kind == .test_decl) return true;
    return false;
}

fn collectNonTestIdents(
    allocator: std.mem.Allocator,
    source: []const u8,
    tokens: []const @import("token.zig").Token,
    uses: []const ast.UseDecl,
    decls: []const ast.Decl,
) !std.StringHashMapUnmanaged(void) {
    var set: std.StringHashMapUnmanaged(void) = .empty;
    errdefer set.deinit(allocator);
    for (tokens) |tok| {
        if (tok.kind != .ident) continue;
        var skip = false;
        for (uses) |u| {
            if (tok.span.start >= u.span.start and tok.span.end <= u.span.end) {
                skip = true;
                break;
            }
        }
        if (skip) continue;
        for (decls) |d| {
            if (d.kind == .test_decl and tok.span.start >= d.span.start and tok.span.end <= d.span.end) {
                skip = true;
                break;
            }
        }
        if (!skip) try set.put(allocator, tok.span.slice(source), {});
    }
    return set;
}

fn isTestOnlyUse(u: ast.UseDecl, non_test_idents: *const std.StringHashMapUnmanaged(void)) bool {
    if (u.items.len > 0) {
        for (u.items) |it| {
            const bound = it.alias orelse it.name;
            if (non_test_idents.contains(bound)) return false;
        }
        return true;
    }
    const is_std_test = std.mem.eql(u8, u.path, "./test") or
        std.mem.eql(u8, u.path, "test") or
        std.mem.endsWith(u8, u.path, "/test") or
        std.mem.endsWith(u8, u.path, "/test.vex");
    if (!is_std_test) return false;
    const test_syms = [_][]const u8{ "eq", "ne", "ok", "err", "fail", "eq_at", "ne_at", "ok_at", "err_at", "fail_at", "TestVal" };
    for (test_syms) |sym| {
        if (non_test_idents.contains(sym)) return false;
    }
    return true;
}

fn moduleExportsSymbol(decls: []const ast.Decl, name: []const u8) bool {
    for (decls) |d| {
        const dname = declSymbolName(d) orelse continue;
        if (std.mem.eql(u8, dname, name)) {
            return switch (d.kind) {
                .struct_decl, .enum_decl => true,
                else => d.is_exported,
            };
        }
    }
    return false;
}

fn lowerFile(loader: *ImportLoader, path: []const u8) !ir.CompiledIr {
    const source = try loader.loadGraph(path, true, 0);
    const merged = ast.Program{ .uses = &.{}, .decls = loader.merged_decls.items };
    var compiled = try lower_mod.lower(loader.allocator, path, source, merged, loader.diags, .{
        .include_tests = loader.include_tests,
        .audit_aliases = loader.audit_aliases,
    });
    errdefer compiled.deinit();
    if (builtin.is_test or builtin.mode == .debug) {
        if (!loader.diags.hasErrors()) {
            ir_verify.verify(&compiled.module) catch |err| {
                std.debug.panic("Vex IR verification failed ({s}): {s}", .{ path, @errorName(err) });
            };
        }
    }
    return compiled;
}

pub fn checkFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8, diags: *diag_mod.Bag) !void {
    return checkFileWithAliasAudit(allocator, io, path, diags, false);
}

pub fn checkFileWithAliasAudit(allocator: std.mem.Allocator, io: std.Io, path: []const u8, diags: *diag_mod.Bag, audit_aliases: bool) !void {
    var analysis = try analyzeWithAliasAudit(allocator, io, path, diags, null, audit_aliases);
    defer analysis.deinit();
    if (diags.hasErrors()) return error.TypeError;
}

pub const Documents = std.StringHashMapUnmanaged([]const u8);

pub fn checkDocument(allocator: std.mem.Allocator, io: std.Io, path: []const u8, diags: *diag_mod.Bag, documents: ?*const Documents) !void {
    var analysis = try analyzeDocument(allocator, io, path, diags, documents);
    defer analysis.deinit();
    if (diags.hasErrors()) return error.TypeError;
}

pub const Analysis = struct {
    loader: ImportLoader,
    compiled: ir.CompiledIr,

    pub fn deinit(self: *Analysis) void {
        self.compiled.deinit();
        self.loader.deinit();
    }
};

pub fn analyzeDocument(allocator: std.mem.Allocator, io: std.Io, path: []const u8, diags: *diag_mod.Bag, documents: ?*const Documents) !Analysis {
    return analyzeWithAliasAudit(allocator, io, path, diags, documents, false);
}

fn analyzeWithAliasAudit(allocator: std.mem.Allocator, io: std.Io, path: []const u8, diags: *diag_mod.Bag, documents: ?*const Documents, audit_aliases: bool) !Analysis {
    var loader = ImportLoader{ .allocator = allocator, .io = io, .diags = diags, .documents = documents, .recover = true, .include_tests = true, .audit_aliases = audit_aliases };
    errdefer loader.deinit();
    const compiled = try lowerFile(&loader, path);
    return .{ .loader = loader, .compiled = compiled };
}

pub const TestCompileResult = struct {
    output: []u8,
    test_count: usize,
    needs_host: bool,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *TestCompileResult) void {
        self.allocator.free(self.output);
    }
};

pub fn moduleNeedsHost(mod: *const ir.Module) bool {
    if (mod.views.len > 0 or runtime.usesEditor(mod)) return true;
    for (mod.externs) |ext| {
        if (ext.kind == .c_ffi) return true;
        if (std.mem.eql(u8, ext.target, "vim") or std.mem.startsWith(u8, ext.target, "vim.")) return true;
        const is_pure = std.mem.eql(u8, ext.target, "_G") or
            std.mem.eql(u8, ext.target, "string") or
            std.mem.eql(u8, ext.target, "math") or
            std.mem.eql(u8, ext.target, "table") or
            std.mem.eql(u8, ext.target, "coroutine") or
            std.mem.eql(u8, ext.target, "bit") or
            std.mem.eql(u8, ext.target, "jit") or
            std.mem.startsWith(u8, ext.target, "jit.");
        if (!is_pure) return true;
    }
    return false;
}

pub fn compileFileForTest(
    allocator: std.mem.Allocator,
    io: std.Io,
    entry_path: []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
) !TestCompileResult {
    var loader = ImportLoader{
        .allocator = allocator,
        .io = io,
        .diags = diags,
        .include_tests = true,
    };
    defer loader.deinit();

    var compiled = try lowerFile(&loader, entry_path);
    defer compiled.deinit();

    const test_count = compiled.module.tests.len;
    const needs_host = moduleNeedsHost(&compiled.module);
    if (test_count == 0) {
        return .{
            .output = try allocator.alloc(u8, 0),
            .test_count = 0,
            .needs_host = needs_host,
            .allocator = allocator,
        };
    }

    var view_rt: ?ViewRuntime = if (runtime.needsViews(&compiled.module)) try ViewRuntime.compile(allocator) else null;
    defer if (view_rt) |*vr| vr.deinit();
    const views_ptr: ?*const ir.Module = if (view_rt) |*vr| &vr.compiled.module else null;

    var async_rt: ?AsyncRuntime = if (compiled.module.uses_async) try AsyncRuntime.compile(allocator) else null;
    defer if (async_rt) |*ar| ar.deinit();
    const async_ptr: ?*const ir.Module = if (async_rt) |*ar| &ar.compiled.module else null;

    const bytes = switch (target) {
        .ljbc => try ljbc.emit(allocator, &compiled.module, views_ptr, async_ptr),
        .nvim => try nvim.emit(allocator, &compiled.module, views_ptr, async_ptr),
    };
    return .{
        .output = bytes,
        .test_count = test_count,
        .needs_host = needs_host,
        .allocator = allocator,
    };
}

pub fn compileFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    entry_path: []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
) !CompileResult {
    var loader = ImportLoader{
        .allocator = allocator,
        .io = io,
        .diags = diags,
    };
    defer loader.deinit();

    var compiled = try lowerFile(&loader, entry_path);
    defer compiled.deinit();

    var view_rt: ?ViewRuntime = if (runtime.needsViews(&compiled.module)) try ViewRuntime.compile(allocator) else null;
    defer if (view_rt) |*vr| vr.deinit();
    const views_ptr: ?*const ir.Module = if (view_rt) |*vr| &vr.compiled.module else null;

    var async_rt: ?AsyncRuntime = if (compiled.module.uses_async) try AsyncRuntime.compile(allocator) else null;
    defer if (async_rt) |*ar| ar.deinit();
    const async_ptr: ?*const ir.Module = if (async_rt) |*ar| &ar.compiled.module else null;

    const bytes = switch (target) {
        .ljbc => try ljbc.emit(allocator, &compiled.module, views_ptr, async_ptr),
        .nvim => try nvim.emit(allocator, &compiled.module, views_ptr, async_ptr),
    };
    return .{
        .output = bytes,
        .allocator = allocator,
    };
}

fn deriveBundleModuleName(
    allocator: std.mem.Allocator,
    path: []const u8,
    root_dir: ?[]const u8,
) ![]u8 {
    if (root_dir) |rd| {
        const norm_root = try std.fs.path.resolvePosix(allocator, &.{rd});
        defer allocator.free(norm_root);
        const norm_path = try std.fs.path.resolvePosix(allocator, &.{path});
        defer allocator.free(norm_path);

        var rel: []const u8 = norm_path;
        if (!std.mem.eql(u8, norm_root, ".") and std.mem.startsWith(u8, norm_path, norm_root)) {
            if (norm_path.len > norm_root.len and norm_path[norm_root.len] == '/') {
                rel = norm_path[norm_root.len + 1 ..];
            } else if (std.mem.endsWith(u8, norm_root, "/")) {
                rel = norm_path[norm_root.len..];
            }
        }
        if (std.mem.endsWith(u8, rel, ".vex")) rel = rel[0 .. rel.len - 4];
        if (std.mem.endsWith(u8, rel, "/init")) rel = rel[0 .. rel.len - 5];
        const out = try allocator.dupe(u8, rel);
        for (out) |*ch| {
            if (ch.* == '/') ch.* = '.';
        }
        return out;
    }

    const base = std.fs.path.basename(path);
    const stem = if (std.mem.endsWith(u8, base, ".vex")) base[0 .. base.len - 4] else base;
    return allocator.dupe(u8, stem);
}

pub fn compileBundle(
    allocator: std.mem.Allocator,
    io: std.Io,
    paths: []const []const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
) !CompileResult {
    return compileBundleWithRoot(allocator, io, paths, null, target, diags, null);
}

pub fn compileBundleWithRoot(
    allocator: std.mem.Allocator,
    io: std.Io,
    paths: []const []const u8,
    root_dir: ?[]const u8,
    target: EmitTarget,
    diags: *diag_mod.Bag,
    failed_path_out: ?*[]const u8,
) !CompileResult {
    var loaders: std.ArrayListUnmanaged(ImportLoader) = .empty;
    defer {
        for (loaders.items) |*ld| ld.deinit();
        loaders.deinit(allocator);
    }
    var compiled_list: std.ArrayListUnmanaged(ir.CompiledIr) = .empty;
    defer {
        for (compiled_list.items) |*ci| ci.deinit();
        compiled_list.deinit(allocator);
    }
    var names: std.ArrayListUnmanaged([]u8) = .empty;
    defer {
        for (names.items) |n| allocator.free(n);
        names.deinit(allocator);
    }

    for (paths) |p| {
        if (failed_path_out) |out_ptr| out_ptr.* = p;
        try loaders.append(allocator, .{
            .allocator = allocator,
            .io = io,
            .diags = diags,
        });
        const loader = &loaders.items[loaders.items.len - 1];

        try compiled_list.ensureUnusedCapacity(allocator, 1);
        compiled_list.appendAssumeCapacity(try lowerFile(loader, p));

        const stem = try deriveBundleModuleName(allocator, p, root_dir);
        errdefer allocator.free(stem);
        if (std.mem.eql(u8, stem, "__vex_hosts")) {
            try diags.addError(allocator, .empty, "bundle module name '__vex_hosts' is reserved");
            return error.ImportError;
        }
        for (names.items, 0..) |existing, idx| {
            if (std.mem.eql(u8, existing, stem)) {
                try diags.addErrorFmt(allocator, .empty, "duplicate bundle module '{s}' from '{s}' and '{s}'", .{ stem, paths[idx], p });
                return error.ImportError;
            }
        }
        try names.append(allocator, stem);
    }

    var any_views = false;
    var any_async = false;
    for (compiled_list.items) |*ci| {
        if (runtime.needsViews(&ci.module)) any_views = true;
        if (ci.module.uses_async) any_async = true;
    }
    var view_rt: ?ViewRuntime = if (any_views) try ViewRuntime.compile(allocator) else null;
    defer if (view_rt) |*vr| vr.deinit();
    const views_ptr: ?*const ir.Module = if (view_rt) |*vr| &vr.compiled.module else null;

    var async_rt: ?AsyncRuntime = if (any_async) try AsyncRuntime.compile(allocator) else null;
    defer if (async_rt) |*ar| ar.deinit();
    const async_ptr: ?*const ir.Module = if (async_rt) |*ar| &ar.compiled.module else null;

    const bytes = switch (target) {
        .ljbc => blk: {
            var entries = try allocator.alloc(ljbc.BundleEntry, compiled_list.items.len);
            defer allocator.free(entries);
            for (compiled_list.items, names.items, 0..) |*ci, nm, i| {
                entries[i] = .{ .name = nm, .module = &ci.module };
            }
            break :blk try ljbc.emitBundle(allocator, entries, views_ptr, async_ptr);
        },
        .nvim => blk: {
            var entries = try allocator.alloc(nvim.BundleEntry, compiled_list.items.len);
            defer allocator.free(entries);
            for (compiled_list.items, names.items, 0..) |*ci, nm, i| {
                entries[i] = .{ .name = nm, .module = &ci.module };
            }
            break :blk try nvim.emitBundle(allocator, entries, views_ptr, async_ptr);
        },
    };
    return .{
        .output = bytes,
        .allocator = allocator,
    };
}

test "vex: compiles core language to valid LuaJIT 2.1 FR2 header and Lua oracle" {
    const allocator = std.testing.allocator;
    const flat = try deriveBundleModuleName(allocator, "vex/primitives.vex", "vex");
    defer allocator.free(flat);
    try std.testing.expectEqualStrings("primitives", flat);

    const nested = try deriveBundleModuleName(allocator, "vex/config/options.vex", "vex");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("config.options", nested);

    const init_mod = try deriveBundleModuleName(allocator, "vex/ui/notifier/init.vex", "vex");
    defer allocator.free(init_mod);
    try std.testing.expectEqualStrings("ui.notifier", init_mod);

    const src =
        \\enum Decision: Text  allow, ask, deny end
        \\enum TurnState
        \\  idle,
        \\  running(step: Text),
        \\end
        \\struct Item
        \\  id: Number
        \\  name: Text
        \\end
        \\export function run(x: Number) -> Number
        \\  let total = 0
        \\  for i in 0..x do
        \\    if i == 2 then continue end
        \\    total += i
        \\  end
        \\  total
        \\end
    ;

    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);

    var bc = try compileSource(allocator, "sample.vex", src, .ljbc, &diags);
    defer bc.deinit();
    try std.testing.expect(bc.output.len > 16);
    try std.testing.expectEqualSlices(u8, &.{ 0x1b, 'L', 'J', 0x02, 0x08 }, bc.output[0..5]);

    var lua = try compileSource(allocator, "sample.vex", src, .nvim, &diags);
    defer lua.deinit();
    try std.testing.expect(std.mem.indexOf(u8, lua.output, "return _E") != null);
}

test "vex: emit module exports and stores beyond the byte-sized field index" {
    const allocator = std.testing.allocator;
    var src: std.Io.Writer.Allocating = .init(allocator);
    defer src.deinit();
    for (0..300) |i| try src.writer.print("export function f{d}() -> Number  return {d} end\n", .{ i, i });
    try src.writer.writeAll("export store Wide  state count: Number = 0 function bump()  count += 1 end end\n");
    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);
    var result = try compileSource(allocator, "wide.vex", src.written(), .ljbc, &diags);
    defer result.deinit();
    try std.testing.expect(result.output.len > 16);
}

test "vex: rejects deep const mutation, List<T?>, unchecked err, and non-exhaustive match" {
    const allocator = std.testing.allocator;

    const bad_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{ .src = "extern \"c\" \"git\"  async function diff() -> Text end", .needle = "async extern requires a Lua host function" },
        .{ .src = "extern \"git\"  async function diff(repo: Text) -> Text end async function bad()  const task = diff(1) end", .needle = "argument type mismatch" },
        .{ .src = "store Session(id: Text)  state n: Number = 0 end function bad()  let s = Session(\"a\") s.n = 1 end", .needle = "deeply immutable" },
        .{ .src = "store Session(id: Text)  state n: Number = 0 end function bad()  const s = Session(1) end", .needle = "argument type mismatch" },
        .{ .src = "store Session(id: Number)  state n: Number = 0 end", .needle = "store key must be Text" },
        .{ .src = "store Session(id: Text)  state n: Number = 0 end function read() -> Number  return Session.n end", .needle = "select a store key" },
        .{
            .src =
            \\store Search
            \\  state query: Number = 0
            \\  async derive result(term: query) -> Text  return term end
            \\end
            ,
            .needle = "Text or Text?",
        },
        .{
            .src =
            \\store Search
            \\  state query: Text = "a"
            \\  async derive result(term: query) -> Text
            \\    query = "changed"
            \\    return term
            \\  end
            \\end
            ,
            .needle = "derive",
        },
        .{
            .src =
            \\store Search
            \\  state query: Text = "a"
            \\  async derive result(term: query) -> Text  return term end
            \\  function reset()  result.invalidate(42) end
            \\end
            ,
            .needle = "invalidate key must be Text",
        },
        .{
            .src =
            \\function f()
            \\  const xs: List<Number> = [1, 2]
            \\  xs.push(3)
            \\end
            ,
            .needle = "const",
        },
        .{
            .src =
            \\function f()
            \\  let xs: List<Number?> = []
            \\end
            ,
            .needle = "List<T?>",
        },
        .{
            .src =
            \\function may_fail() -> Number, Error?  return 1, none end
            \\function caller() -> Number
            \\  const v, err = may_fail()
            \\  return v + 1
            \\end
            ,
            .needle = "arithmetic",
        },
        .{
            .src =
            \\enum Color  red, green, blue end
            \\function name(c: Color) -> Text
            \\  match c
            \\    case .red => "r"
            \\    case .green => "g"
            \\  end
            \\end
            ,
            .needle = "non-exhaustive",
        },
        .{
            .src =
            \\function bad_defer() -> Number
            \\  defer return 1
            \\  return 0
            \\end
            ,
            .needle = "'return' is not allowed inside 'defer'",
        },
        .{
            .src =
            \\function bad_str(s: Text) -> Number
            \\  return s[0]
            \\end
            ,
            .needle = "indexing Text",
        },
        .{
            .src =
            \\store Cycle
            \\  state x: Number = 1
            \\  derive a: Number = b + 1
            \\  derive b: Number = a + 1
            \\end
            ,
            .needle = "cyclic derive",
        },
        .{
            .src =
            \\store MutInDerive
            \\  state x: Number = 1
            \\  derive bad: Number = do
            \\    x = 2
            \\    x
            \\  end
            \\end
            ,
            .needle = "cannot mutate",
        },
        .{
            .src =
            \\store S
            \\  state items: List<Number> = [1, 2]
            \\end
            \\function hacker()
            \\  S.items.push(3)
            \\end
            ,
            .needle = "const",
        },
        .{
            .src =
            \\function bad_jump()
            \\  editor.jump(1, 1, 0)
            \\end
            ,
            .needle = "BufferId",
        },
        .{
            .src =
            \\popup BadMut
            \\  state n: Number = 0
            \\  derive bad: Number = do
            \\    n = 1
            \\    n
            \\  end
            \\  <svg><text>{bad}</text></svg>
            \\end
            ,
            .needle = "const",
        },
        .{
            .src =
            \\export store ReservedSub
            \\  state subscribe: Number = 1
            \\end
            ,
            .needle = "reserved store method",
        },
        .{
            .src =
            \\export store DupMember
            \\  state count: Number = 0
            \\  function count()  end
            \\end
            ,
            .needle = "duplicate store member",
        },
        .{
            .src =
            \\export view Leaf(label: Text)
            \\  <text>{label}</text>
            \\end
            \\export view BadCaller()
            \\  <svg>
            \\    <Leaf label="x"><text>extra</text></Leaf>
            \\  </svg>
            \\end
            ,
            .needle = "does not accept children",
        },
    };

    for (bad_cases) |tc| {
        var diags = diag_mod.Bag{};
        defer diags.deinit(allocator);
        const res = compileSource(allocator, "bad.vex", tc.src, .ljbc, &diags);
        try std.testing.expectError(error.TypeError, res);
        const formatted = try diags.formatAll(allocator, "bad.vex", tc.src);
        defer allocator.free(formatted);
        try std.testing.expect(std.mem.indexOf(u8, formatted, tc.needle) != null);
    }
}

test "parser error recovery collects multiple diagnostics and preserves surviving declarations" {
    const allocator = std.testing.allocator;
    const src =
        \\export function first() -> Number
        \\  const a =
        \\  const b: Number = 2
        \\  return b
        \\end
        \\export function broken_sig(x: ) -> Number
        \\  return 1
        \\end
        \\export function second() -> Number
        \\  const c: Number = "wrong"
        \\  return c
        \\end
    ;
    var diags = diag_mod.Bag{};
    defer diags.deinit(allocator);
    var parsed = try parser.parseRecovering(allocator, src, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.items.items.len >= 2);
    var found_first = false;
    var found_second = false;
    for (parsed.program.decls) |d| {
        if (d.kind == .fn_decl) {
            if (std.mem.eql(u8, d.kind.fn_decl.name, "first")) found_first = true;
            if (std.mem.eql(u8, d.kind.fn_decl.name, "second")) found_second = true;
        }
    }
    try std.testing.expect(found_first);
    try std.testing.expect(found_second);

    const lower_res = lower_mod.lower(allocator, "recover.vex", src, parsed.program, &diags, .{});
    try std.testing.expectError(error.TypeError, lower_res);
    const formatted = try diags.formatAll(allocator, "recover.vex", src);
    defer allocator.free(formatted);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "type mismatch") != null);
}

test "vex: test blocks add zero bytes to production output and reject export test" {
    const allocator = std.testing.allocator;
    const prod_src =
        \\function helper(x: Number) -> Number
        \\  return x + 1
        \\end
        \\export function run(x: Number) -> Number
        \\  return helper(x)
        \\end
    ;
    const with_test_src =
        \\function helper(x: Number) -> Number
        \\  return x + 1
        \\end
        \\export function run(x: Number) -> Number
        \\  return helper(x)
        \\end
        \\test "helper increments input"
        \\  const v = helper(41)
        \\  if v != 42 then return end
        \\end
    ;

    var d1 = diag_mod.Bag{};
    defer d1.deinit(allocator);
    var b1 = try compileSource(allocator, "m.vex", prod_src, .ljbc, &d1);
    defer b1.deinit();

    var d2 = diag_mod.Bag{};
    defer d2.deinit(allocator);
    var b2 = try compileSource(allocator, "m.vex", with_test_src, .ljbc, &d2);
    defer b2.deinit();

    try std.testing.expectEqualSlices(u8, b1.output, b2.output);

    var d3 = diag_mod.Bag{};
    defer d3.deinit(allocator);
    const bad_export = compileSource(allocator, "bad.vex", "export test \"nope\"  end\n", .ljbc, &d3);
    try std.testing.expectError(error.SyntaxError, bad_export);

    // Also verify test-only `use ./test` imports are stripped to 0 bytes in production bundle builds
    const io = std.testing.io;
    const tmp = "/tmp/vex_zero_byte_test";
    try std.Io.Dir.cwd().createDirPath(io, tmp);
    defer if (std.Io.Dir.cwd().deleteTree(io, tmp)) |_| {} else |_| {};

    const test_lib_path = tmp ++ "/test.vex";
    const plain_path = tmp ++ "/a.vex";
    const tested_path = tmp ++ "/b.vex";
    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = test_lib_path,
        .data = "export function eq_at(a: Number, b: Number, loc: Text)  end\nexport function eq(a: Number, b: Number)  end\n",
    });
    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = plain_path,
        .data = "export function add(x: Number, y: Number) -> Number  return x + y end\n",
    });
    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = tested_path,
        .data = "use ./test { eq }\nexport function add(x: Number, y: Number) -> Number  return x + y end\ntest \"adds\"  eq(3, add(1, 2)) end\n",
    });

    var d4 = diag_mod.Bag{};
    defer d4.deinit(allocator);
    var p_res = try compileFile(allocator, io, plain_path, .ljbc, &d4);
    defer p_res.deinit();

    var d5 = diag_mod.Bag{};
    defer d5.deinit(allocator);
    var t_res = try compileFile(allocator, io, tested_path, .ljbc, &d5);
    defer t_res.deinit();

    // Only chunkname differs (`@.../a.vex` vs `@.../b.vex`, identical byte length!)
    try std.testing.expectEqual(p_res.output.len, t_res.output.len);
}

test "checker resolves nested scopes, chained members, and broken buffers with zero leaks" {
    const alloc = std.testing.allocator;
    const src =
        \\struct Leaf  label: Text end
        \\struct Branch  leaf: Leaf end
        \\struct Root  branch: Branch end
        \\store Counter
        \\  state count: Number = 0
        \\  function bump(step: Number)  count += step end
        \\end
        \\export function demo(r: Root, maybe: Root?) -> Text
        \\  if let inner = maybe then
        \\    const text = inner.branch.leaf.label
        \\    return text
        \\  end
        \\  Counter.bump(Counter.count)
        \\  const broken =
        \\  return r.branch.leaf.label
        \\end
    ;
    var diags = DiagnosticBag{};
    defer diags.deinit(alloc);
    var parsed = try parser.parseRecovering(alloc, src, &diags);
    defer parsed.deinit();
    var info = try checker.analyze(alloc, &.{.{
        .path = "demo.vex",
        .source = src,
        .program = parsed.program,
        .is_entry = true,
    }});
    defer info.deinit();

    // Chained member inside `if let` nested scope: `inner.branch.leaf.label`
    const chain_pos: u32 = @intCast(std.mem.indexOf(u8, src, "inner.branch.leaf.label").?);
    const hit_inner = info.hitAt(chain_pos + 1).?;
    try std.testing.expectEqualStrings("inner: Root", hit_inner.label);
    const hit_branch = info.hitAt(chain_pos + 7).?;
    try std.testing.expectEqualStrings("branch: Branch", hit_branch.label);
    const hit_leaf = info.hitAt(chain_pos + 14).?;
    try std.testing.expectEqualStrings("leaf: Leaf", hit_leaf.label);
    const hit_label = info.hitAt(chain_pos + 19).?;
    try std.testing.expectEqualStrings("label: Text", hit_label.label);

    // Store action + state
    const store_pos: u32 = @intCast(std.mem.indexOf(u8, src, "Counter.bump").?);
    const hit_bump = info.hitAt(store_pos + 9).?;
    try std.testing.expect(std.mem.indexOf(u8, hit_bump.label, "function bump(step: Number)") != null);

    // Chained member after a broken statement (recovery!)
    const after_pos: u32 = @intCast(std.mem.indexOf(u8, src, "r.branch.leaf.label").?);
    const hit_after = info.hitAt(after_pos + 15).?;
    try std.testing.expectEqualStrings("label: Text", hit_after.label);
}

test {
    _ = @import("parser_blocks.zig");
    _ = @import("parser_gate_test.zig");
    _ = @import("checker_observation_test.zig");
    _ = @import("checker_trace_test.zig");
    _ = @import("compiler_twins_test.zig");
    _ = @import("fmt.zig");
}

test "observed compilation replays and preserves both backend outputs" {
    const alloc = std.testing.allocator;
    const source = "export function add(x: Number, y: Number) -> Number  return x + y end";
    for ([_]EmitTarget{ .ljbc, .nvim }) |target| {
        var bag = DiagnosticBag{};
        defer bag.deinit(alloc);
        var plain = try compileSource(alloc, "case.vex", source, target, &bag);
        defer plain.deinit();
        var storage: [2]evidence.Event = undefined;
        var first = evidence.Trace.init(&storage);
        var observed = try compileObserved(alloc, "case.vex", source, target, &bag, &first);
        defer observed.deinit();
        try std.testing.expectEqualSlices(u8, plain.output, observed.output);
        try first.verify();
        try std.testing.expectEqual(1, first.events()[1].count);
        try std.testing.expectEqual(.pass, first.events()[1].status);
        var replay_storage: [2]evidence.Event = undefined;
        var replay = evidence.Trace.init(&replay_storage);
        var repeated = try compileObserved(alloc, "case.vex", source, target, &bag, &replay);
        defer repeated.deinit();
        try first.compare(&replay);
        var buffer: [256]u8 = undefined;
        const lines = try first.jsonl(&buffer);
        try std.testing.expectEqual(2, std.mem.count(u8, lines, "\n"));
        try std.testing.expect(std.mem.indexOf(u8, lines, "add") == null);
        try std.testing.expectError(error.NoSpaceLeft, first.jsonl(buffer[0..1]));
        replay_storage[0].count += 1;
        try std.testing.expectError(error.ReplayMismatch, first.compare(&replay));
    }
}

test "syntax failure survives trace overflow and replays with the same diagnostics" {
    const alloc = std.testing.allocator;
    const source = "async(queue) function run()  end";
    var plain = DiagnosticBag{};
    defer plain.deinit(alloc);
    try std.testing.expectError(error.SyntaxError, compileSource(alloc, "bad.vex", source, .ljbc, &plain));
    try std.testing.expect(plain.hasErrors());
    for (0..3) |capacity| {
        var bag = DiagnosticBag{};
        defer bag.deinit(alloc);
        var storage: [2]evidence.Event = undefined;
        var trace = evidence.Trace.init(storage[0..capacity]);
        try std.testing.expectError(error.SyntaxError, compileObserved(alloc, "bad.vex", source, .ljbc, &bag, &trace));
        try std.testing.expectEqualDeep(plain.items.items, bag.items.items);
        if (capacity < 2) {
            try std.testing.expectError(error.Overflow, trace.verify());
        } else {
            try trace.verify();
            try std.testing.expectEqual(.pass, trace.events()[0].status);
            try std.testing.expectEqual(.fail, trace.events()[1].status);
        }
    }
}

test "compileSource reports binding type mismatch with exact literal span" {
    const alloc = std.testing.allocator;
    const bad_src = "function f()  let x: Text = 1 end";
    var bad_diags = DiagnosticBag{};
    defer bad_diags.deinit(alloc);
    try std.testing.expectError(error.TypeError, compileSource(alloc, "bad_binding.vex", bad_src, .ljbc, &bad_diags));
    try std.testing.expect(bad_diags.hasErrors());
    const literal = std.mem.indexOf(u8, bad_src, "1").?;
    var found = false;
    for (bad_diags.items.items) |diag| {
        if (!std.mem.eql(u8, diag.message, "binding type mismatch")) continue;
        found = true;
        try std.testing.expectEqual(diag_mod.Severity.err, diag.severity);
        try std.testing.expectEqual(@as(u32, @intCast(literal)), diag.span.start);
        try std.testing.expectEqual(@as(u32, @intCast(literal + 1)), diag.span.end);
        try std.testing.expectEqualStrings("1", diag.span.slice(bad_src));
    }
    try std.testing.expect(found);

    const good_src = "function f()  let x: Text = \"ok\" end";
    var good_diags = DiagnosticBag{};
    defer good_diags.deinit(alloc);
    var compiled = try compileSource(alloc, "good_binding.vex", good_src, .ljbc, &good_diags);
    defer compiled.deinit();
    try std.testing.expect(!good_diags.hasErrors());
    try std.testing.expectEqual(@as(usize, 0), good_diags.items.items.len);
    try std.testing.expect(compiled.output.len > 0);
}

test "action concurrency modes are restricted to store functions" {
    const alloc = std.testing.allocator;
    for ([_][]const u8{
        "store S  async(parallel) function run()  end end",
        "async(queue) function run()  end",
        "store S  async(latest) derive x(k: query) -> Text  return k end end",
    }) |source| {
        var diagnostics = DiagnosticBag{};
        defer diagnostics.deinit(alloc);
        try std.testing.expectError(error.SyntaxError, parser.parse(alloc, source, &diagnostics));
    }
}

test "checker distinguishes a pending task from the value after await" {
    const alloc = std.testing.allocator;
    const source =
        \\store Search
        \\  state query: Text? = none
        \\  async derive result(term: query) -> Text  return term end
        \\  async(queue) function save() -> Text  return "saved" end
        \\  derive saving: Bool = save.pending
        \\  derive failed: Bool = save.error != none
        \\  derive label: Text = match result
        \\    case .ready(answer) => answer
        \\    case _ => ""
        \\  end
        \\end
        \\async function fetch() -> Text  return "done" end
        \\async function read() -> Text
        \\  const pending = fetch()
        \\  const value = await pending
        \\  return value
        \\end
    ;
    var diagnostics = DiagnosticBag{};
    defer diagnostics.deinit(alloc);
    var parsed = try parser.parse(alloc, source, &diagnostics);
    defer parsed.deinit();
    var info = try checker.analyze(alloc, &.{.{
        .path = "task.vex",
        .source = source,
        .program = parsed.program,
        .is_entry = true,
    }});
    defer info.deinit();
    const saving = std.mem.indexOf(u8, source, "save.pending").? + 5;
    const failure = std.mem.indexOf(u8, source, "save.error").? + 5;
    try std.testing.expectEqualStrings("pending: Bool", info.hitAt(@intCast(saving)).?.label);
    try std.testing.expectEqualStrings("error: Error?", info.hitAt(@intCast(failure)).?.label);
    const result = std.mem.lastIndexOf(u8, source, "result").?;
    const answer = std.mem.lastIndexOf(u8, source, "answer").?;
    try std.testing.expectEqualStrings("result: Async<Text>", info.hitAt(@intCast(result)).?.label);
    try std.testing.expectEqualStrings("answer: Text", info.hitAt(@intCast(answer)).?.label);
    const pending = std.mem.lastIndexOf(u8, source, "pending").?;
    const value = std.mem.lastIndexOf(u8, source, "value").?;
    try std.testing.expectEqualStrings("pending: Task", info.hitAt(@intCast(pending)).?.label);
    try std.testing.expectEqualStrings("value: Text", info.hitAt(@intCast(value)).?.label);
}

fn checkAliasExample(source: []const u8, audit: bool, expected: ?[]const u8) !void {
    const allocator = std.testing.allocator;
    var diags = DiagnosticBag{};
    defer diags.deinit(allocator);
    var parsed = try parser.parse(allocator, source, &diags);
    defer parsed.deinit();
    const result = lower_mod.lower(allocator, "alias.vex", source, parsed.program, &diags, .{ .audit_aliases = audit });
    if (expected) |message| {
        try std.testing.expectError(error.TypeError, result);
        try std.testing.expectEqualStrings(message, diags.items.items[0].message);
    } else {
        var compiled = try result;
        defer compiled.deinit();
        try std.testing.expect(!diags.hasErrors());
    }
}

test "alias audit follows aggregate paths, chains and captures only when enabled" {
    const cursor = "struct Cursor  row: Number end ";
    const cases = [_][]const u8{
        cursor ++ "function f(src: Cursor)  let a = src a.row = 1 end",
        cursor ++ "function f(src: Cursor)  let a = src let b = a b.row += 1 end",
        cursor ++ "function f(src: List<Cursor>)  let a = src[0] a.row = 1 end",
        cursor ++ "function f(src: Cursor)  let a = src const set = function()  a.row = 1 end set() end",
        "struct Box  items: List<Number> end function f(src: Box)  let a = src.items a[0] = 1 end",
        "const src: List<Number> = [1, 2] function f()  let a = src a.push(3) end",
        "function f(src: List<Number>)  let a = src const item = a.pop() end",
        "function f(src: Map<Text, Number>)  let a = src a[\"key\"] = 1 end",
    };
    for (cases) |source| {
        try checkAliasExample(source, false, null);
        try checkAliasExample(source, true, "cannot mutate immutable alias of 'src'");
    }
}

test "alias audit follows direct returned arguments and projections" {
    const pick = "function pick(a: List<Number>, b: List<Number>) -> List<Number>  return b end ";
    const cases = [_][]const u8{
        pick ++ "function f(src: List<Number>)  let a = pick([1], pick([2], src)) a.push(1) end",
        "struct Box  items: List<Number> end function get(b: Box) -> List<Number>  return b.items end function f(src: Box)  let a = get(src) a[0] = 1 end",
        "function first(xs: List<List<Number>>) -> List<Number>  xs[0] end function f(src: List<List<Number>>)  let a = [1] a = first(src) a.push(2) end",
    };
    for (cases) |source| {
        try checkAliasExample(source, false, null);
        try checkAliasExample(source, true, "cannot mutate immutable alias of 'src'");
    }
    try checkAliasExample(pick ++ "function f(src: List<Number>)  let a = pick(src, [1]) a.push(2) end", true, null);
    try checkAliasExample("function fresh(x: List<Number>) -> List<Number>  return [1] end function f(src: List<Number>)  let a = fresh(src) a.push(2) end", true, null);
    try checkAliasExample(pick ++ "function f(src: List<Number>)  const pick = function(a: List<Number>, b: List<Number>) -> List<Number>  return [1] end let x = pick([1], src) x.push(2) end", true, null);
}

test "alias audit permits reads, scalar copies, fresh containers and shadowing" {
    try checkAliasExample("struct Cursor  row: Number end function f(src: Cursor)  let a = src let n = a.row n += 1 end", true, null);
    try checkAliasExample("function f(src: List<Number>)  let a = src if true then let a: List<Number> = [] a.push(1) end end", true, null);
    try checkAliasExample("function f()  let xs = [1] let ys = xs ys.push(2) end", true, null);
}

test "alias audit handles reassignment into and out of aliases" {
    try checkAliasExample("function f(src: List<Number>)  let a: List<Number> = [] a = src a.push(1) end", true, "cannot mutate immutable alias of 'src'");
    try checkAliasExample("function f(src: List<Number>)  let a = src a = [] a.push(1) end", true, null);
}

test "alias audit handles both branch orderings, no else and fresh on both paths" {
    const then_fresh = "function f(src: List<Number>)  let a = src if true then a = [] end a.push(1) end";
    const else_fresh = "function f(src: List<Number>)  let a = src if true then else a = [] end a.push(1) end";
    try checkAliasExample(then_fresh, true, null);
    try checkAliasExample(else_fresh, true, null);
    try checkAliasExample("function f(src: List<Number>)  let a = src if true then a.push(1) end end", true, "cannot mutate immutable alias of 'src'");
    try checkAliasExample("function f(src: List<Number>)  let a = src if true then else a.push(1) end end", true, "cannot mutate immutable alias of 'src'");
    const fresh_both = "function f(src: List<Number>)  let a = src if true then a = [] else a = [] end a.push(1) end";
    try checkAliasExample(fresh_both, true, null);
}

test {
    _ = ir_verify;
    _ = @import("ir_walk.zig");
    _ = @import("checker.zig");
    _ = @import("backend/ljbc_host.zig");
}
