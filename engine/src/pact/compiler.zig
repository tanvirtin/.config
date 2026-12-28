const std = @import("std");
const diagnostic_mod = @import("diagnostic.zig");
const parser_mod = @import("parser.zig");
const ir_mod = @import("ir.zig");
const lower_mod = @import("lower.zig");
const lua_backend = @import("backend/lua.zig");
const nvim_backend = @import("backend/nvim.zig");

pub const DiagnosticList = diagnostic_mod.DiagnosticList;
pub const Module = ir_mod.Module;

pub const Target = enum {
    lua,
    nvim,
    ir,
};

pub const max_source_bytes: usize = 1024 * 1024;
const max_import_depth: usize = 16;

pub const CompileResult = struct {
    arena: std.heap.ArenaAllocator,
    source_text: ?[]const u8 = null,
    ir_module: ?ir_mod.Module = null,
    lua_source: ?[]const u8 = null,
    diagnostics: DiagnosticList = .{},

    pub fn deinit(self: *CompileResult) void {
        self.arena.deinit();
    }

    pub fn isOk(self: *const CompileResult) bool {
        return !self.diagnostics.hasErrors() and self.ir_module != null;
    }

    pub fn formatDiagnostics(
        self: *const CompileResult,
        writer: *std.Io.Writer,
        path: []const u8,
        source: []const u8,
    ) !void {
        try self.diagnostics.formatAll(writer, path, source);
    }

    pub fn formatIr(self: *const CompileResult, writer: *std.Io.Writer) !void {
        if (self.ir_module) |mod| {
            try mod.dump(writer);
        }
    }
};

const FileCache = std.StringHashMapUnmanaged(ir_mod.Module);
const ActiveSet = std.StringHashMapUnmanaged(void);

fn resolveImportPath(alloc: std.mem.Allocator, base_file: []const u8, raw_import: []const u8) ![]const u8 {
    if (std.fs.path.dirname(base_file)) |dir| {
        return std.fs.path.resolve(alloc, &.{ dir, raw_import });
    }
    return std.fs.path.resolve(alloc, &.{raw_import});
}

fn compileFileModuleLeaky(
    alloc: std.mem.Allocator,
    io: std.Io,
    file_path: []const u8,
    diagnostics: *DiagnosticList,
    cache: *FileCache,
    active: *ActiveSet,
    depth: usize,
    out_source: ?*?[]const u8,
) !?ir_mod.Module {
    if (cache.get(file_path)) |cached| return cached;
    if (depth > max_import_depth) {
        try diagnostics.addErrorFmt(alloc, .{ .start = 0, .end = 0 }, "import depth exceeded for '{s}'", .{file_path});
        return null;
    }
    if (active.contains(file_path)) {
        try diagnostics.addErrorFmt(alloc, .{ .start = 0, .end = 0 }, "cyclic import involving '{s}'", .{file_path});
        return null;
    }

    const source = std.Io.Dir.cwd().readFileAlloc(io, file_path, alloc, .limited(max_source_bytes)) catch |err| {
        try diagnostics.addErrorFmt(alloc, .{ .start = 0, .end = 0 }, "cannot read '{s}': {s}", .{ file_path, @errorName(err) });
        return null;
    };
    if (out_source) |slot| slot.* = source;

    try active.put(alloc, file_path, {});
    defer _ = active.remove(file_path);

    var parser = parser_mod.Parser.init(alloc, source, diagnostics);
    const parsed = parser.parseModuleLeaky() catch |err| switch (err) {
        error.InvalidSyntax => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };

    var imported: std.ArrayListUnmanaged(lower_mod.ImportedModule) = .empty;
    for (parsed.imports) |imp| {
        if (std.mem.startsWith(u8, imp.path, "./") or std.mem.startsWith(u8, imp.path, "../")) {
            const resolved_path = try resolveImportPath(alloc, file_path, imp.path);
            const dep_mod = try compileFileModuleLeaky(
                alloc,
                io,
                resolved_path,
                diagnostics,
                cache,
                active,
                depth + 1,
                null,
            ) orelse return null;
            try imported.append(alloc, .{
                .path = imp.path,
                .module = dep_mod,
            });
        }
    }

    var lowerer = lower_mod.Lowerer.init(alloc, diagnostics);
    const lowered = lowerer.lowerModuleWithImportsLeaky(parsed, imported.items) catch |err| switch (err) {
        error.SemanticError => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };

    try cache.put(alloc, file_path, lowered);
    return lowered;
}

pub fn compileFile(gpa: std.mem.Allocator, io: std.Io, file_path: []const u8, target: Target) !CompileResult {
    var result = CompileResult{
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    errdefer result.deinit();

    const alloc = result.arena.allocator();
    const canonical = try std.fs.path.resolve(alloc, &.{file_path});
    var cache: FileCache = .empty;
    var active: ActiveSet = .empty;

    const lowered = try compileFileModuleLeaky(
        alloc,
        io,
        canonical,
        &result.diagnostics,
        &cache,
        &active,
        0,
        &result.source_text,
    ) orelse return result;

    result.ir_module = lowered;
    switch (target) {
        .lua => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try lua_backend.LuaEmitter.emitModule(&lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .nvim => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try nvim_backend.NvimEmitter.emitModule(&lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .ir => {},
    }
    return result;
}

pub fn compileSourceWithImports(
    gpa: std.mem.Allocator,
    source: []const u8,
    imported_sources: []const struct { path: []const u8, source: []const u8 },
    target: Target,
) !CompileResult {
    var result = CompileResult{
        .arena = std.heap.ArenaAllocator.init(gpa),
        .source_text = source,
    };
    errdefer result.deinit();

    const alloc = result.arena.allocator();
    var imported: std.ArrayListUnmanaged(lower_mod.ImportedModule) = .empty;
    for (imported_sources) |dep| {
        var dep_parser = parser_mod.Parser.init(alloc, dep.source, &result.diagnostics);
        const dep_ast = dep_parser.parseModuleLeaky() catch |err| switch (err) {
            error.InvalidSyntax => return result,
            error.OutOfMemory => return error.OutOfMemory,
        };
        var dep_lowerer = lower_mod.Lowerer.init(alloc, &result.diagnostics);
        const dep_ir = dep_lowerer.lowerModuleLeaky(dep_ast) catch |err| switch (err) {
            error.SemanticError => return result,
            error.OutOfMemory => return error.OutOfMemory,
        };
        try imported.append(alloc, .{ .path = dep.path, .module = dep_ir });
    }

    var parser = parser_mod.Parser.init(alloc, source, &result.diagnostics);
    const parsed = parser.parseModuleLeaky() catch |err| switch (err) {
        error.InvalidSyntax => return result,
        error.OutOfMemory => return error.OutOfMemory,
    };

    var lowerer = lower_mod.Lowerer.init(alloc, &result.diagnostics);
    const lowered = lowerer.lowerModuleWithImportsLeaky(parsed, imported.items) catch |err| switch (err) {
        error.SemanticError => return result,
        error.OutOfMemory => return error.OutOfMemory,
    };

    result.ir_module = lowered;
    switch (target) {
        .lua => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try lua_backend.LuaEmitter.emitModule(&lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .nvim => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try nvim_backend.NvimEmitter.emitModule(&lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .ir => {},
    }
    return result;
}

pub fn compileSource(gpa: std.mem.Allocator, source: []const u8, target: Target) !CompileResult {
    return compileSourceWithImports(gpa, source, &.{}, target);
}

pub fn compileToLua(gpa: std.mem.Allocator, source: []const u8) !CompileResult {
    return compileSource(gpa, source, .lua);
}

comptime {
    _ = @import("span.zig");
    _ = @import("diagnostic.zig");
    _ = @import("token.zig");
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("lower.zig");
}

test "compileToLua compiles SVG-templated reactive component end to end" {
    const src =
        \\<defs>
        \\  <rect id="card" stroke="#555" rx={4} />
        \\</defs>
        \\
        \\export component StatusDot(ok: Bool) {
        \\  derive color = if ok then theme.success else theme.error
        \\  <svg width={2} height={1} viewBox="0 0 16 16" fallback={ok ? "*" : "x"}>
        \\    <circle cx={8} cy={8} r={5} fill={color} />
        \\  </svg>
        \\}
        \\
        \\export view Panel(items: List<Item>) {
        \\  state selected: Id? = none
        \\  <buffer mode="generated" key="panel">
        \\    <g direction="column" gap={1}>
        \\      for item in items key item.id {
        \\        <rect style="#card" on:activate={selected = item.id}>
        \\          <StatusDot ok={item.ok} />
        \\          <text font-weight="bold">{item.title}</text>
        \\        </rect>
        \\      }
        \\    </g>
        \\  </buffer>
        \\}
    ;

    var res = try compileToLua(std.testing.allocator, src);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "state.define") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "scene.build_element('circle'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "instance:set_state('selected'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "exported.Panel = Panel") != null);
}

test "compileToLua reports source-located error on invalid tag without leaking" {
    const src =
        \\view Bad() {
        \\  <bogus />
        \\}
    ;

    var res = try compileToLua(std.testing.allocator, src);
    defer res.deinit();

    try std.testing.expect(!res.isOk());
    var buf = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer buf.deinit();
    try res.formatDiagnostics(&buf.writer, "Bad.pact", src);
    try std.testing.expect(std.mem.indexOf(u8, buf.written(), "Bad.pact:2:3: error: unknown SVG or Pact element '<bogus>'") != null);
}

test "compileSourceWithImports resolves components, models, and defs across modules" {
    const primitives_src =
        \\<defs>
        \\  <rect id="panel-box" stroke="UiBorder" rx={4} />
        \\</defs>
        \\
        \\model SharedRow {
        \\  id: Id
        \\  label: Text
        \\}
        \\
        \\export component KeyHint(shortcut: Text, label: Text) {
        \\  <g direction="row" gap={0}>
        \\    <text fill="UiAccent">{shortcut}</text>
        \\    <text fill="UiMuted">{label}</text>
        \\  </g>
        \\}
    ;

    const view_src =
        \\use { KeyHint, SharedRow } from "./primitives.pact"
        \\
        \\port DemoPort {
        \\  in row: SharedRow
        \\}
        \\
        \\export view Demo(demo: DemoPort) {
        \\  <buffer mode="generated" key={demo.row.id}>
        \\    <rect style="#panel-box">
        \\      <KeyHint shortcut="q" label={demo.row.label} />
        \\    </rect>
        \\  </buffer>
        \\}
    ;

    var res = try compileSourceWithImports(
        std.testing.allocator,
        view_src,
        &.{.{ .path = "./primitives.pact", .source = primitives_src }},
        .lua,
    );
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "state.load_module('./primitives.pact')") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local KeyHint = mod_0.KeyHint") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local SharedRow =") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "['SharedRow']") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "MODULE_DEFS[def_k] = def_v") != null);
}

test "compileSourceWithImports rejects missing imported symbol" {
    const primitives_src =
        \\export component KeyHint(shortcut: Text) {
        \\  <text>{shortcut}</text>
        \\}
    ;
    const view_src =
        \\use { Missing } from "./primitives.pact"
        \\export view Demo() {
        \\  <text>hi</text>
        \\}
    ;

    var res = try compileSourceWithImports(
        std.testing.allocator,
        view_src,
        &.{.{ .path = "./primitives.pact", .source = primitives_src }},
        .lua,
    );
    defer res.deinit();

    try std.testing.expect(!res.isOk());
}

test "compileSource target nvim emits direct vim.api Lua with zero scene-tree runtime" {
    const src =
        \\<defs>
        \\  <rect id="card" stroke="#444" rx={4} padding={1} />
        \\</defs>
        \\
        \\model Step {
        \\  id: Id
        \\  label: Text
        \\  done: Bool
        \\}
        \\
        \\port StepsPort {
        \\  in steps: List<Step>
        \\}
        \\
        \\export view DirectPanel(p: StepsPort) {
        \\  state selected: Id? = none
        \\  <window mode="popup" border="rounded" title="Steps">
        \\    <buffer mode="generated" key="direct-panel">
        \\      <rect style="#card">
        \\        for step in p.steps key step.id {
        \\          <text fill={step.done ? "UiMuted" : "UiTitle"} on:activate={selected = step.id}>{step.label}</text>
        \\        }
        \\      </rect>
        \\    </buffer>
        \\  </window>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, src, .nvim);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "vim.api.nvim_create_buf") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "vim.api.nvim_open_win") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "vim.api.nvim_buf_set_lines") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "vim.api.nvim_buf_set_extmark") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "vim.keymap.set") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ui.pact.scene") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ui.pact.project") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ui.pact.Mount") == null);
}
