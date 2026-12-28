const std = @import("std");
const diagnostic_mod = @import("diagnostic.zig");
const parser_mod = @import("parser.zig");
const ir_mod = @import("ir.zig");
const lower_mod = @import("lower.zig");
const lua_backend = @import("backend/lua.zig");
const nvim_backend = @import("backend/nvim.zig");
const zig_backend = @import("backend/zig.zig");

pub const DiagnosticList = diagnostic_mod.DiagnosticList;
pub const Module = ir_mod.Module;

pub const Target = enum {
    lua,
    nvim,
    zig,
    ir,
};

pub const max_source_bytes: usize = 1024 * 1024;
const max_import_depth: usize = 16;

pub const BundleSource = struct {
    name: []const u8,
    path: []const u8,
    source: []const u8,
};

pub const CompileResult = struct {
    arena: std.heap.ArenaAllocator,
    error_path: ?[]const u8 = null,
    source_text: ?[]const u8 = null,
    ir_module: ?ir_mod.Module = null,
    lua_source: ?[]const u8 = null,
    zig_source: ?[]const u8 = null,
    diagnostics: DiagnosticList = .{},

    pub fn deinit(self: *CompileResult) void {
        self.arena.deinit();
    }

    pub fn isOk(self: *const CompileResult) bool {
        return !self.diagnostics.hasErrors() and (self.ir_module != null or self.lua_source != null or self.zig_source != null);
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
    var lowered = lowerer.lowerModuleWithImportsLeaky(parsed, imported.items) catch |err| switch (err) {
        error.SemanticError => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };

    lowered.source_path = file_path;
    lowered.source_text = source;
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
            try nvim_backend.NvimEmitter.emitModule(alloc, &lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .zig => {
            var zig_buf = std.Io.Writer.Allocating.init(alloc);
            try zig_backend.ZigEmitter.emitModule(alloc, &zig_buf.writer, lowered);
            result.zig_source = zig_buf.written();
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
    var lowered = lowerer.lowerModuleWithImportsLeaky(parsed, imported.items) catch |err| switch (err) {
        error.SemanticError => return result,
        error.OutOfMemory => return error.OutOfMemory,
    };
    lowered.source_text = source;

    result.ir_module = lowered;
    switch (target) {
        .lua => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try lua_backend.LuaEmitter.emitModule(&lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .nvim => {
            var lua_buf = std.Io.Writer.Allocating.init(alloc);
            try nvim_backend.NvimEmitter.emitModule(alloc, &lua_buf.writer, lowered);
            result.lua_source = lua_buf.written();
        },
        .zig => {
            var zig_buf = std.Io.Writer.Allocating.init(alloc);
            try zig_backend.ZigEmitter.emitModule(alloc, &zig_buf.writer, lowered);
            result.zig_source = zig_buf.written();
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

fn moduleNameFromPath(path: []const u8) []const u8 {
    var base = std.fs.path.basename(path);
    if (std.mem.endsWith(u8, base, ".pact")) {
        base = base[0 .. base.len - ".pact".len];
    }
    return base;
}

fn normalizeBundleKey(raw: []const u8) []const u8 {
    var s = raw;
    if (std.mem.startsWith(u8, s, "./")) s = s[2..];
    if (std.mem.endsWith(u8, s, ".pact")) s = s[0 .. s.len - ".pact".len];
    return s;
}

fn compileBundleSourceLeaky(
    alloc: std.mem.Allocator,
    entry: BundleSource,
    lookup: *const std.StringHashMapUnmanaged(BundleSource),
    diagnostics: *DiagnosticList,
    cache: *FileCache,
    active: *ActiveSet,
    depth: usize,
    out_error_path: *?[]const u8,
    out_error_source: *?[]const u8,
) !?ir_mod.Module {
    if (cache.get(entry.name)) |cached| return cached;
    if (depth > max_import_depth) {
        out_error_path.* = entry.path;
        out_error_source.* = entry.source;
        try diagnostics.addErrorFmt(alloc, .{ .start = 0, .end = 0 }, "import depth exceeded for '{s}'", .{entry.path});
        return null;
    }
    if (active.contains(entry.name)) {
        out_error_path.* = entry.path;
        out_error_source.* = entry.source;
        try diagnostics.addErrorFmt(alloc, .{ .start = 0, .end = 0 }, "cyclic import involving '{s}'", .{entry.path});
        return null;
    }

    try active.put(alloc, entry.name, {});
    defer _ = active.remove(entry.name);

    var parser = parser_mod.Parser.init(alloc, entry.source, diagnostics);
    const parsed = parser.parseModuleLeaky() catch |err| switch (err) {
        error.InvalidSyntax => {
            out_error_path.* = entry.path;
            out_error_source.* = entry.source;
            return null;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };

    var imported: std.ArrayListUnmanaged(lower_mod.ImportedModule) = .empty;
    for (parsed.imports) |imp| {
        const dep_src = lookup.get(imp.path) orelse
            lookup.get(normalizeBundleKey(imp.path)) orelse
            lookup.get(moduleNameFromPath(imp.path));
        if (dep_src) |dep| {
            const dep_mod = try compileBundleSourceLeaky(
                alloc,
                dep,
                lookup,
                diagnostics,
                cache,
                active,
                depth + 1,
                out_error_path,
                out_error_source,
            ) orelse return null;
            try imported.append(alloc, .{
                .path = imp.path,
                .module = dep_mod,
            });
        }
    }

    var lowerer = lower_mod.Lowerer.init(alloc, diagnostics);
    var lowered = lowerer.lowerModuleWithImportsLeaky(parsed, imported.items) catch |err| switch (err) {
        error.SemanticError => {
            out_error_path.* = entry.path;
            out_error_source.* = entry.source;
            return null;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };

    lowered.source_path = entry.path;
    lowered.source_text = entry.source;
    try cache.put(alloc, entry.name, lowered);
    return lowered;
}

pub fn compileBundle(gpa: std.mem.Allocator, sources: []const BundleSource) !CompileResult {
    var result = CompileResult{
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    errdefer result.deinit();

    const alloc = result.arena.allocator();
    if (sources.len == 0) {
        try result.diagnostics.addError(alloc, .{ .start = 0, .end = 0 }, "bundle requires at least one source module");
        return result;
    }

    var lookup: std.StringHashMapUnmanaged(BundleSource) = .empty;
    for (sources) |src| {
        try lookup.put(alloc, src.name, src);
        try lookup.put(alloc, normalizeBundleKey(src.name), src);
        if (src.path.len > 0) {
            try lookup.put(alloc, src.path, src);
            try lookup.put(alloc, normalizeBundleKey(src.path), src);
            const base = moduleNameFromPath(src.path);
            if (!lookup.contains(base)) {
                try lookup.put(alloc, base, src);
            }
        }
    }

    var cache: FileCache = .empty;
    var active: ActiveSet = .empty;
    var entries: std.ArrayListUnmanaged(nvim_backend.BundleEntry) = .empty;

    for (sources) |src| {
        const mod = try compileBundleSourceLeaky(
            alloc,
            src,
            &lookup,
            &result.diagnostics,
            &cache,
            &active,
            0,
            &result.error_path,
            &result.source_text,
        ) orelse return result;
        try entries.append(alloc, .{
            .name = src.name,
            .path = src.path,
            .module = mod,
        });
    }

    var lua_buf = std.Io.Writer.Allocating.init(alloc);
    try nvim_backend.NvimEmitter.emitBundle(alloc, &lua_buf.writer, entries.items);
    result.lua_source = lua_buf.written();
    return result;
}

pub fn compileBundleFiles(gpa: std.mem.Allocator, io: std.Io, file_paths: []const []const u8) !CompileResult {
    var result = CompileResult{
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    errdefer result.deinit();

    const alloc = result.arena.allocator();
    if (file_paths.len == 0) {
        try result.diagnostics.addError(alloc, .{ .start = 0, .end = 0 }, "bundle requires at least one input file");
        return result;
    }

    var cache: FileCache = .empty;
    var active: ActiveSet = .empty;
    var entries: std.ArrayListUnmanaged(nvim_backend.BundleEntry) = .empty;
    var seen_names: std.StringHashMapUnmanaged(void) = .empty;

    for (file_paths) |file_path| {
        const canonical = try std.fs.path.resolve(alloc, &.{file_path});
        const name = moduleNameFromPath(file_path);
        if (seen_names.contains(name)) continue;
        try seen_names.put(alloc, name, {});

        var file_source: ?[]const u8 = null;
        const lowered = try compileFileModuleLeaky(
            alloc,
            io,
            canonical,
            &result.diagnostics,
            &cache,
            &active,
            0,
            &file_source,
        ) orelse {
            result.error_path = file_path;
            result.source_text = file_source;
            return result;
        };

        try entries.append(alloc, .{
            .name = name,
            .path = canonical,
            .module = lowered,
        });
    }

    var lua_buf = std.Io.Writer.Allocating.init(alloc);
    try nvim_backend.NvimEmitter.emitBundle(alloc, &lua_buf.writer, entries.items);
    result.lua_source = lua_buf.written();
    return result;
}

comptime {
    _ = @import("span.zig");
    _ = @import("diagnostic.zig");
    _ = @import("token.zig");
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("lower.zig");
    _ = @import("backend/lua_ast.zig");
}

test "compileSource tracks typed parameters across state, ordered derives and nested loops" {
    const source =
        \\model Row {
        \\  label: Text
        \\  kind: "file" | "folder"
        \\}
        \\port Picker {
        \\  out choose(label: Text)
        \\}
        \\export view Rows(p: Picker, groups: List<List<Row>>) {
        \\  state current = groups
        \\  derive shown = slice(all, 1)
        \\  derive all = current
        \\  <svg>
        \\    for group in shown key len(group) {
        \\      for row in group key row.label {
        \\        <text on:activate={p.choose(row.label)}>{row.kind == "file" ? row.label : "/"}</text>
        \\      }
        \\    }
        \\  </svg>
        \\}
    ;
    var valid = try compileSource(std.testing.allocator, source, .nvim);
    defer valid.deinit();
    try std.testing.expect(valid.isOk());
    const cases = [_]struct { from: []const u8, to: []const u8, message: []const u8 }{
        .{ .from = "List<Row>", .to = "List<Rwo>", .message = "unknown type 'Rwo'" },
        .{ .from = "current = groups", .to = "current: Text = groups", .message = "expects Text, got List<List<Row>>" },
        .{ .from = "p.choose(row.label)", .to = "p.choose(false)", .message = "expects Text, got Bool" },
        .{ .from = "key row.label", .to = "key row.label.typo", .message = "cannot read field 'typo' on Text" },
        .{ .from = "\"file\" ?", .to = "\"fiel\" ?", .message = "unknown variant 'fiel'" },
    };
    for (cases) |case| {
        const invalid = try std.mem.replaceOwned(u8, std.testing.allocator, source, case.from, case.to);
        defer std.testing.allocator.free(invalid);
        var result = try compileSource(std.testing.allocator, invalid, .nvim);
        defer result.deinit();
        try std.testing.expect(!result.isOk());
        const first = result.diagnostics.items.items[0];
        try std.testing.expect(std.mem.indexOf(u8, first.message, case.message) != null);
        try std.testing.expect(first.span.end > first.span.start and first.span.end <= invalid.len);
    }
}

test "Lua targets preserve keyword keys and separate nested negations" {
    const source =
        \\export view end(end: Number, goto: Number) {
        \\  <svg>
        \\    <text>{-(-end)}</text>
        \\    <text>{-(-1)}</text>
        \\    <text>{goto}</text>
        \\  </svg>
        \\}
    ;
    for ([_]Target{ .lua, .nvim }) |target| {
        var result = try compileSource(std.testing.allocator, source, target);
        defer result.deinit();
        try std.testing.expect(result.isOk());
        const lua = result.lua_source.?;
        for ([_][]const u8{ "props['end']", "props['goto']", "exported['end'] = _pc_end" }) |part| {
            try std.testing.expect(std.mem.indexOf(u8, lua, part) != null);
        }
        try std.testing.expect(std.mem.indexOf(u8, lua, "--props") == null);
        try std.testing.expect(std.mem.indexOf(u8, lua, "--1") == null);
    }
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
        \\model Item {
        \\  id: Id
        \\  ok: Bool
        \\  title: Text
        \\}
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

test "nvim backend tree-shakes unused helpers and bounds LuaJIT local slots on large views" {
    const simple_src =
        \\export component Label(text: Text) {
        \\  <text fill="UiAccent">{text}</text>
        \\}
    ;
    var simple_res = try compileSource(std.testing.allocator, simple_src, .nvim);
    defer simple_res.deinit();
    try std.testing.expect(simple_res.isOk());
    const simple_lua = simple_res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, simple_lua, "_open_box") == null);
    try std.testing.expect(std.mem.indexOf(u8, simple_lua, "_display_width") == null);
    try std.testing.expect(std.mem.indexOf(u8, simple_lua, "_open_window") == null);
    try std.testing.expect(std.mem.indexOf(u8, simple_lua, "_load_direct") == null);
    try std.testing.expect(std.mem.indexOf(u8, simple_lua, "local _B =") == null);

    var large_buf = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer large_buf.deinit();
    try large_buf.writer.writeAll("export view Huge() {\n  <g direction=\"column\" gap={0}>\n");
    for (0..80) |idx| {
        try large_buf.writer.print("    <text fill=\"UiTitle\">line {d}</text>\n", .{idx});
    }
    try large_buf.writer.writeAll("  </g>\n}\n");

    var large_res = try compileSource(std.testing.allocator, large_buf.written(), .nvim);
    defer large_res.deinit();
    try std.testing.expect(large_res.isOk());

    var ast_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer ast_arena.deinit();
    const stmts = try nvim_backend.NvimEmitter.buildModuleStmtsLeaky(ast_arena.allocator(), large_res.ir_module.?);
    const lua_ast = @import("backend/lua_ast.zig");
    var max_slots: usize = 0;
    for (stmts) |stmt| {
        if (stmt == .func_decl) {
            max_slots = @max(max_slots, lua_ast.maxLocalSlots(stmt.func_decl.body));
        }
    }
    try std.testing.expect(max_slots < 32);
}

test "nvim backend compiles declarative window, buffer filetype, keymaps, and string builtins" {
    const src =
        \\port PanelPort {
        \\  in title: Text
        \\  out close()
        \\}
        \\
        \\export view DeclPanel(p: PanelPort) {
        \\  <window mode="popup" border="rounded" width="70vw" wrap={false}>
        \\    <buffer mode="generated" key="decl" filetype="pact_decl">
        \\      <key lhs="q" desc="Close" on:press={p.close()} />
        \\      <key lhs="<CR>" desc="Open" event="open" />
        \\      <text>{truncate(upper(p.title), 10)}</text>
        \\    </buffer>
        \\  </window>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, src, .nvim);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "buffer_filetype = 'pact_decl'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "bind_plan_keys") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "truncate = function") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "upper = function") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "lower = function") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_begin") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_rasterize_svg") == null);
}

test "nvim backend lowers SVG path, clipPath, use, and Kitty tile rasterization with tree-shaking" {
    const svg_src =
        \\<defs>
        \\  <clipPath id="plot-clip">
        \\    <rect x={2} y={2} width={28} height={12} />
        \\  </clipPath>
        \\  <circle id="dot" cx={8} cy={8} r={5} />
        \\</defs>
        \\
        \\export component SparkBadge(path_d: Text, color: Text) {
        \\  <g direction="row" gap={1}>
        \\    <svg width={4} height={1} viewBox="0 0 32 16" fallback="*">
        \\      <rect x={0} y={0} width={32} height={16} stroke="#3b4261" rx={3} />
        \\      <g clip-path="url(#plot-clip)">
        \\        <path d={path_d} stroke={color} stroke-width={1.5} opacity={0.95} />
        \\        <use href="#dot" fill={color} opacity={0.9} />
        \\      </g>
        \\    </svg>
        \\  </g>
        \\}
        \\
        \\export view SparkView(path_d: Text) {
        \\  <buffer mode="generated" key="spark">
        \\    <SparkBadge path_d={path_d} color="#7aa2f7" />
        \\  </buffer>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, svg_src, .nvim);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _svg_begin(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _svg_rect(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _svg_circle(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _svg_path(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _svg_clip_start(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _rasterize_svg(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _release_svg_tiles(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "require('ui.pixel.Tile')") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "require('ui.pixel.Bitmap')") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "require('ui.pixel.paint')") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_line(") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_clip_start(_svg, 2, 2, 28, 12)") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_circle(_svg, 8, 8, 5, props.color, 0.9)") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_clip_end(_svg)") != null);

    const circle_only_src =
        \\export component Dot(color: Text) {
        \\  <svg width={2} height={1} viewBox="0 0 16 16" fallback="*">
        \\    <circle cx={8} cy={8} r={5} fill={color} />
        \\  </svg>
        \\}
    ;
    var circle_res = try compileSource(std.testing.allocator, circle_only_src, .nvim);
    defer circle_res.deinit();
    try std.testing.expect(circle_res.isOk());
    const circle_lua = circle_res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, circle_lua, "local function _svg_circle(") != null);
    try std.testing.expect(std.mem.indexOf(u8, circle_lua, "_svg_parse_path") == null);
    try std.testing.expect(std.mem.indexOf(u8, circle_lua, "_svg_clip_start") == null);
    try std.testing.expect(std.mem.indexOf(u8, circle_lua, "_rasterize_svg") == null);
}

test "nvim backend attached buffer isolates marks per mount and supports virt_lines" {
    const src =
        \\export view Overlay(color: Text) {
        \\  <buffer mode="attached">
        \\    <text fill={color}>local</text>
        \\  </buffer>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, src, .nvim);
    defer res.deinit();
    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "mark_ids = {}") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "nvim_buf_del_extmark") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "nvim_buf_clear_namespace") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_render_virt_lines") != null);
}

test "Neovim pruning keeps public and transitive components and removes dead branches" {
    const source =
        \\component Unused() { <text>unreachable</text> }
        \\component Dead() { <text>dead-component</text> }
        \\component Leaf() { <text>reachable</text> }
        \\component Wrapper() { <Leaf /> }
        \\export component Public() { <text>public</text> }
        \\export view Main(flag: Bool) {
        \\  <svg>
        \\    when false { <Dead /> } else { <text>fallback</text> }
        \\    when flag { <Wrapper /> }
        \\    <text>{true ? "kept" : "dead-expression"}</text>
        \\  </svg>
        \\}
    ;
    const implicit =
        \\component Implicit() { <text>implicit</text> }
    ;
    var single = try compileSource(std.testing.allocator, source, .nvim);
    defer single.deinit();
    var bundle = try compileBundle(std.testing.allocator, &.{
        .{ .name = "main", .path = "main.pact", .source = source },
        .{ .name = "implicit", .path = "implicit.pact", .source = implicit },
    });
    defer bundle.deinit();
    try std.testing.expect(single.isOk() and bundle.isOk());
    try std.testing.expectEqual(6, single.ir_module.?.components.len);
    for ([_][]const u8{ single.lua_source.?, bundle.lua_source.? }) |lua| {
        for ([_][]const u8{ "unreachable", "dead-component", "dead-expression", "Dead._emit" }) |dead|
            try std.testing.expect(std.mem.indexOf(u8, lua, dead) == null);
        for ([_][]const u8{ "reachable", "fallback", "kept", "exported.Public", "exported.Main", "Wrapper._emit", "Leaf._emit" }) |live|
            try std.testing.expect(std.mem.indexOf(u8, lua, live) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, bundle.lua_source.?, "exported.Implicit") != null);
}

test "generated source anchors identify bundled modules and embedded expressions" {
    const source =
        \\export view Example(label: Text) {
        \\  <svg>
        \\    <text>{label}</text>
        \\  </svg>
        \\}
    ;
    var result = try compileBundle(std.testing.allocator, &.{
        .{ .name = "first", .path = "first.pact", .source = source },
        .{ .name = "second", .path = "second.pact", .source = source },
    });
    defer result.deinit();
    try std.testing.expect(result.isOk());
    const lua = result.lua_source.?;
    try std.testing.expectEqual(2, std.mem.count(u8, lua, "--@pact 3:11\n"));
    try std.testing.expectEqual(2, std.mem.count(u8, lua, "--@pact-end\n"));
    try std.testing.expect(std.mem.indexOf(u8, lua, "--@pact-file first.pact\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "--@pact-file second.pact\n") != null);
}

test "compileBundle emits one shared preamble and resolves intra-bundle imports without leaks" {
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

    const panel_src =
        \\use { KeyHint, SharedRow } from "./primitives.pact"
        \\
        \\port PanelPort {
        \\  in row: SharedRow
        \\}
        \\
        \\export view Panel(p: PanelPort) {
        \\  <buffer mode="generated" key={p.row.id}>
        \\    <rect style="#panel-box">
        \\      <KeyHint shortcut="q" label={p.row.label} />
        \\    </rect>
        \\  </buffer>
        \\}
    ;

    var res = try compileBundle(std.testing.allocator, &.{
        .{ .name = "panel", .path = "./panel.pact", .source = panel_src },
        .{ .name = "primitives", .path = "./primitives.pact", .source = primitives_src },
    });
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;

    const first_append = std.mem.indexOf(u8, lua, "local _append = (function(");
    try std.testing.expect(first_append != null);
    const second_append = std.mem.indexOfPos(u8, lua, first_append.? + 1, "local _append = (function(");
    try std.testing.expect(second_append == null);

    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _mod_panel()") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _mod_primitives()") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_load_bundle('primitives')") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_load_direct") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "return _make_bundle(_MODULES, _PORT)") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_svg_begin") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_rasterize_svg") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_mount_pane_group") == null);
}

test "nvim backend compiles multi-pane flex window layouts in emit and bundle with tree-shaking" {
    const picker_src =
        \\export view SessionPicker(width: Text = "80vw", height: Text = "60vh") {
        \\  <window mode="popup" anchor="center" width={width} height={height} zindex={50}>
        \\    <g direction="column">
        \\      <pane
        \\        id="title"
        \\        height={1}
        \\        focusable={false}
        \\        editable={false}
        \\        cursorline={false}
        \\        number={false}
        \\        relativenumber={false}
        \\        signcolumn="no"
        \\        wrap={false}
        \\        winhl="Normal:UiNormal"
        \\      />
        \\      <pane
        \\        id="input"
        \\        height={2}
        \\        zindex={51}
        \\        focus={true}
        \\        focusable={true}
        \\        editable={true}
        \\        cursorline={false}
        \\        number={false}
        \\        relativenumber={false}
        \\        wrap={false}
        \\        statuscolumn=" "
        \\        winhl="Normal:UiNormal,LineNr:UiNormal,FloatBorder:UiArtifactBorder"
        \\        border={["", "", "", "", "", "─", "", ""]}
        \\      />
        \\      <g direction="row" flex={1}>
        \\        <pane
        \\          id="list"
        \\          flex={3}
        \\          focusable={true}
        \\          modifiable={false}
        \\          cursorline={true}
        \\          number={false}
        \\          relativenumber={false}
        \\          wrap={false}
        \\          winhl="Normal:UiNormal,CursorLine:UiSelected"
        \\        />
        \\        <pane
        \\          id="preview"
        \\          flex={2}
        \\          focusable={false}
        \\          editable={false}
        \\          filetype="agent_ui"
        \\          cursorline={false}
        \\          number={false}
        \\          relativenumber={false}
        \\          wrap={true}
        \\          linebreak={true}
        \\          breakindent={true}
        \\          breakindentopt="list:-1"
        \\          list={false}
        \\          conceallevel={2}
        \\          concealcursor="nvic"
        \\          fillchars="fold: ,eob: "
        \\          statuscolumn=" "
        \\          winhl="Normal:UiNormal,LineNr:UiNormal,EndOfBuffer:UiNormal,FloatBorder:UiArtifactBorder"
        \\          border={["", "", "", "", "", "", "", "│"]}
        \\        />
        \\      </g>
        \\      <pane
        \\        id="footer"
        \\        height={2}
        \\        focusable={false}
        \\        editable={false}
        \\        cursorline={false}
        \\        number={false}
        \\        relativenumber={false}
        \\        wrap={false}
        \\        winhl="Normal:UiNormal,FloatBorder:UiArtifactBorder"
        \\        border={["", "─", "", "", "", "", "", ""]}
        \\      />
        \\    </g>
        \\  </window>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, picker_src, .nvim);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _mount_pane_group(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ctx.pane_tree =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "kind = 'flex'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "direction = 'vertical'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "direction = 'horizontal'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "id = 'title'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "id = 'input'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "id = 'list'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "id = 'preview'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "id = 'footer'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "filetype = 'agent_ui'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "breakindentopt = 'list:-1'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "conceallevel = 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _create_pane(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ui.pact.Pane") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "elements = panes") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "WinLeave") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "nvim_create_buf") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_open_window") == null);

    const search_src =
        \\export view SearchPicker(show_preview: Bool = false) {
        \\  <window mode="popup" anchor="top_center" width="60vw" height={21}>
        \\    <g direction="column">
        \\      <pane id="input" height={1} zindex={51} focusable={true} editable={true} />
        \\      <g direction="row" flex={1}>
        \\        <pane id="list" flex={1} zindex={50} focusable={false} cursorline={true} />
        \\        when show_preview {
        \\          <pane id="preview" flex={1} zindex={50} focusable={false} wrap={true} />
        \\        }
        \\      </g>
        \\    </g>
        \\  </window>
        \\}
    ;

    var bundle_res = try compileBundle(std.testing.allocator, &.{
        .{ .name = "session_picker", .path = "./session_picker.pact", .source = picker_src },
        .{ .name = "search_picker", .path = "./search_picker.pact", .source = search_src },
    });
    defer bundle_res.deinit();

    try std.testing.expect(bundle_res.isOk());
    const bundle_lua = bundle_res.lua_source.?;
    const first_solver = std.mem.indexOf(u8, bundle_lua, "local function _mount_pane_group(");
    try std.testing.expect(first_solver != null);
    const second_solver = std.mem.indexOfPos(u8, bundle_lua, first_solver.? + 1, "local function _mount_pane_group(");
    try std.testing.expect(second_solver == null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "['anchor'] = 'top_center'") != null);

    const single_buf_src =
        \\export view SimpleView() {
        \\  <window mode="popup" border="rounded">
        \\    <buffer mode="generated" key="simple">
        \\      <text>hello</text>
        \\    </buffer>
        \\  </window>
        \\}
    ;
    var single_res = try compileSource(std.testing.allocator, single_buf_src, .nvim);
    defer single_res.deinit();
    try std.testing.expect(single_res.isOk());
    const single_lua = single_res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "_create_pane") == null);
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "_mount_pane_group") == null);
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "_pane_mount_node") == null);
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "pane_tree") == null);
}

test "nvim backend compiles single-pane split and floating views with self-contained _create_pane and tree-shaking" {
    const composer_src =
        \\export view ComposerWindow(
        \\  inline: Bool = false,
        \\  winbar: Text = "",
        \\  filetype: Text = "agent_ui_composer",
        \\  anchor_win: Number = -1,
        \\  height: Number = 8,
        \\  win_plot: Any = none,
        \\  surface: Any = none
        \\) {
        \\  <window mode={inline ? "floating" : "split"} auto_dismiss={false}>
        \\    <pane
        \\      id="composer"
        \\      buftype="acwrite"
        \\      bufhidden="wipe"
        \\      swapfile={false}
        \\      buflisted={false}
        \\      filetype={filetype}
        \\      editable={true}
        \\      split="below"
        \\      win={anchor_win}
        \\      height={height}
        \\      focus={true}
        \\      winbar={inline ? none : winbar}
        \\      winfixheight={inline ? none : true}
        \\      winpinned={inline ? none : true}
        \\      fillchars="eob: "
        \\      wrap={true}
        \\      smoothscroll={true}
        \\      linebreak={true}
        \\      conceallevel={2}
        \\      concealcursor=""
        \\      number={false}
        \\      relativenumber={false}
        \\      signcolumn="no"
        \\      winhl="Normal:UiComposer,EndOfBuffer:UiComposer"
        \\      win_plot={win_plot}
        \\      surface={surface}
        \\    />
        \\  </window>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, composer_src, .nvim);
    defer res.deinit();

    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _create_pane(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _mount_pane_group(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "local function _pane_mount_direct(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "ui.pact.Pane") == null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "['auto_dismiss'] = false") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "buftype = 'acwrite'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "swapfile = false") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "split = 'below'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "smoothscroll = true") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "winbar =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "winfixheight =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "winpinned =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "win_plot = props.win_plot") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "surface = props.surface") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "function _PANE_METHODS:place_extmark_virt_lines(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "function _PANE_METHODS:attach_to_changes(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "function _PANE_METHODS:set_footer(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "function _PANE_METHODS:forget(") != null);

    const lens_src =
        \\export view LensPane(win: Number, bufpos: Any, width: Number, height: Number) {
        \\  <window mode="floating" auto_dismiss={false}>
        \\    <pane
        \\      id="lens"
        \\      relative="win"
        \\      win={win}
        \\      bufpos={bufpos}
        \\      anchor="NW"
        \\      row={2}
        \\      col={0}
        \\      width={width}
        \\      height={height}
        \\      border="none"
        \\      focus={true}
        \\      focusable={true}
        \\      zindex={60}
        \\      surface={{ elevation: "raised", fill: "UiComposer", focus: "UiAccent" }}
        \\    />
        \\  </window>
        \\}
    ;

    var lens_res = try compileSource(std.testing.allocator, lens_src, .nvim);
    defer lens_res.deinit();

    try std.testing.expect(lens_res.isOk());
    const lens_lua = lens_res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "local function _create_pane(") != null);
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "ui.pact.Pane") == null);
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "relative = 'win'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "bufpos = props.bufpos") != null);
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "anchor = 'NW'") != null);
    try std.testing.expect(std.mem.indexOf(u8, lens_lua, "elevation = 'raised'") != null);

    const plain_src =
        \\export view PlainText() {
        \\  <buffer mode="generated" key="plain">
        \\    <text>plain</text>
        \\  </buffer>
        \\}
    ;
    var plain_res = try compileSource(std.testing.allocator, plain_src, .nvim);
    defer plain_res.deinit();
    try std.testing.expect(plain_res.isOk());
    const plain_lua = plain_res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, plain_lua, "_create_pane") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain_lua, "_mount_pane_group") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain_lua, "_PANE_METHODS") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain_lua, "_PORT") == null);
}

test "pact embeds _PORT and self-contained bundle runtime without requiring ui.pact.port" {
    const port_src =
        \\model Item {
        \\  id: Id
        \\  label: Text
        \\}
        \\port FeedPort {
        \\  in items: List<Item>
        \\  out select(id: Id)
        \\}
        \\export view FeedView(feed: FeedPort) {
        \\  <buffer mode="generated" key="feed">
        \\    for item in feed.items key item.id {
        \\      <text on:activate={feed.select(item.id)}>{item.label}</text>
        \\    }
        \\  </buffer>
        \\}
    ;

    var single = try compileSource(std.testing.allocator, port_src, .nvim);
    defer single.deinit();
    try std.testing.expect(single.isOk());
    const single_lua = single.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "ui.pact.port") == null);
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "local _PORT =") != null);
    try std.testing.expect(std.mem.indexOf(u8, single_lua, "_G.__PACT_SERVICES") != null);

    var bundle = try compileBundle(std.testing.allocator, &.{
        .{ .name = "feed", .path = "feed.pact", .source = port_src },
    });
    defer bundle.deinit();
    try std.testing.expect(bundle.isOk());
    const bundle_lua = bundle.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "ui.pact.port") == null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "local function _make_bundle(") != null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "return _make_bundle(_MODULES, _PORT)") != null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "function bundle.render(") != null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "function bundle.mount(") != null);
    try std.testing.expect(std.mem.indexOf(u8, bundle_lua, "function bundle.build_chunks(") != null);
}

test "pact compiles real typed models, ports, SVG defs, and views to standalone 0-Lua Zig (--emit zig)" {
    const src =
        \\model Diff {
        \\  path: Text
        \\}
        \\model ToolCall {
        \\  id: Id
        \\  title: Text
        \\  status: "pending" | "running" | "completed" | "failed"
        \\  diffs: List<Diff>
        \\}
        \\model Thread {
        \\  id: Id
        \\  tools: List<ToolCall>
        \\}
        \\port AgentSession {
        \\  in thread: Thread
        \\  out inspect_diff(call_id: Id, path: Text)
        \\}
        \\<defs>
        \\  <rect id="card" stroke="#3b4261" rx={4} padding={1} />
        \\  <circle id="dot" cx={8} cy={8} r={5} />
        \\</defs>
        \\export component StatusBadge(status: Text) {
        \\  derive color = if status == "failed" then theme.error else theme.success
        \\  derive glyph = if status == "failed" then "x" else "*"
        \\  <g direction="row" gap={1}>
        \\    <svg width={2} height={1} viewBox="0 0 16 16" fallback={glyph}>
        \\      <use href="#dot" fill={color} opacity={0.9} />
        \\    </svg>
        \\    <text fill={color} font-weight="bold">{status}</text>
        \\  </g>
        \\}
        \\export view LiveTranscript(session: AgentSession) {
        \\  state expanded: Id? = none
        \\  <buffer mode="generated" key={session.thread.id}>
        \\    <g direction="column" gap={0} fill={theme.normal}>
        \\      for call in session.thread.tools key call.id {
        \\        <rect style="#card" on:activate={expanded = if expanded == call.id then none else call.id}>
        \\          <g direction="row" gap={1}>
        \\            <StatusBadge status={call.status} />
        \\            <text font-weight="bold">{call.title}</text>
        \\          </g>
        \\          when expanded == call.id {
        \\            for diff in call.diffs key diff.path {
        \\              <text fill={theme.added} on:inspect={session.inspect_diff(call.id, diff.path)}>{diff.path}</text>
        \\            }
        \\          }
        \\        </rect>
        \\      }
        \\    </g>
        \\  </buffer>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, src, .zig);
    defer res.deinit();
    try std.testing.expect(res.isOk());
    const zig_src = res.zig_source.?;
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "pub const Diff = struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "pub const AgentSession = struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "pub fn emit_inspect_diff(") != null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "pub const LiveTranscript = struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "try frame.svgCircle(") != null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "vim.api") == null);
    try std.testing.expect(std.mem.indexOf(u8, zig_src, "lua") == null);
}

test "pact compiles standalone statusline and popup plugins with typed editor capabilities and inferred subscriptions" {
    const stl_src =
        \\statusline Statusline {
        \\  <svg>
        \\    <text>
        \\      <tspan fill="UiTitle" font-weight="bold">{editor.buffer.name}</tspan>
        \\      when editor.buffer.modified {
        \\        <tspan fill="UiWarn"> [+]</tspan>
        \\      }
        \\      <tspan fill="UiMuted"> {editor.cursor.line}:{editor.cursor.col}</tspan>
        \\    </text>
        \\  </svg>
        \\}
    ;

    var stl = try compileSource(std.testing.allocator, stl_src, .nvim);
    defer stl.deinit();
    try std.testing.expect(stl.isOk());
    const stl_lua = stl.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "_attach_statusline_host") != null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "_read_editor") != null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "_editor_action") == null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "comp._render_context(") != null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "pattern = 'modified'") != null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "'BufEnter'") != null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "'CursorMovedI'") == null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "'TextChangedI'") == null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "DiagnosticChanged") == null);
    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "function exported.activate(") != null);

    const bad_stl_src =
        \\statusline Broken {
        \\  <svg>
        \\    <text>{editor.buffer.modifed}</text>
        \\  </svg>
        \\}
    ;
    var bad_stl = try compileSource(std.testing.allocator, bad_stl_src, .nvim);
    defer bad_stl.deinit();
    try std.testing.expect(!bad_stl.isOk());
    var diag_buf = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer diag_buf.deinit();
    try bad_stl.formatDiagnostics(&diag_buf.writer, "statusline.pact", bad_stl_src);
    try std.testing.expect(std.mem.indexOf(u8, diag_buf.written(), "unknown field 'modifed' on model 'EditorBuffer'") != null);

    const popup_src =
        \\popup DiagnosticsPopup(
        \\  title = "Diagnostics",
        \\  border = "rounded",
        \\  width = 64,
        \\  key = "<leader>xd",
        \\  command = "PactDiagnostics"
        \\) {
        \\  <svg>
        \\    when len(editor.diagnostics) == 0 {
        \\      <text fill="UiMuted">No diagnostics</text>
        \\    } else {
        \\      for diag in editor.diagnostics key diag.id {
        \\        <text on:activate={editor.jump(diag.bufnr, diag.line, diag.col)}>
        \\          <tspan fill="UiMuted">{diag.line}:{diag.col} </tspan>
        \\          <tspan fill="UiNormal">{diag.message}</tspan>
        \\        </text>
        \\      }
        \\    }
        \\  </svg>
        \\}
    ;

    var pop = try compileSource(std.testing.allocator, popup_src, .nvim);
    defer pop.deinit();
    try std.testing.expect(pop.isOk());
    const pop_lua = pop.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "_attach_popup_host") != null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "_editor_action('jump'") != null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "'DiagnosticChanged'") != null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "'<leader>xd'") != null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "'PactDiagnostics'") != null);

    try std.testing.expect(std.mem.indexOf(u8, stl_lua, "vim.diagnostic.get") == null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "local _read_buffer =") == null);
    try std.testing.expect(std.mem.indexOf(u8, pop_lua, "local _read_cursor =") == null);
    var combined = try compileBundle(std.testing.allocator, &.{
        .{ .name = "status", .path = "status.pact", .source = stl_src },
        .{ .name = "other", .path = "other.pact", .source = stl_src },
        .{ .name = "popup", .path = "popup.pact", .source = popup_src },
    });
    defer combined.deinit();
    try std.testing.expect(combined.isOk());
    for ([_][]const u8{ "local _read_buffer =", "local _read_cursor =", "local _read_diagnostics =", "local _editor_action =" }) |helper| {
        try std.testing.expectEqual(1, std.mem.count(u8, combined.lua_source.?, helper));
    }

    const bad_action_src =
        \\popup BadJump {
        \\  <svg>
        \\    <text>{editor.jump(1, 1, 1)}</text>
        \\  </svg>
        \\}
    ;
    var bad_act = try compileSource(std.testing.allocator, bad_action_src, .nvim);
    defer bad_act.deinit();
    try std.testing.expect(!bad_act.isOk());
}

test "compileSource checks narrowed arguments and variants and suggests unique spelling fixes" {
    const source =
        \\model Notice {
        \\  message: Text?
        \\  kind: "permission" | "elicitation"?
        \\  flag: Bool?
        \\  cost: Number
        \\  cast: Number
        \\}
        \\port Alerts {
        \\  out show(label: Text)
        \\}
        \\export view Banner(alerts: Alerts, notice: Notice) {
        \\  state empty: Text? = ""
        \\  state populated: Text? = "ready"
        \\  <svg>
        \\    <g direction="row">
        \\      when let msg = notice.message {
        \\        <text on:activate={alerts.show(msg)}>{msg}</text>
        \\      } else {
        \\        <text>absent</text>
        \\      }
        \\      when let kind = notice.kind {
        \\        <text>{kind == "permission" ? "yes" : "no"}</text>
        \\      }
        \\      when let a = empty { <text>{a}</text> }
        \\      when let b = populated { <text>{b}</text> }
        \\    </g>
        \\  </svg>
        \\}
    ;
    var valid = try compileSource(std.testing.allocator, source, .nvim);
    defer valid.deinit();
    try std.testing.expect(valid.isOk());

    const cases = [_]struct { from: []const u8, to: []const u8, message: []const u8 }{
        .{ .from = "message: Text?", .to = "message: Txet?", .message = "Did you mean 'Text'?" },
        .{ .from = "notice.message", .to = "notice.mesage", .message = "Did you mean 'message'?" },
        .{ .from = "notice.message", .to = "notice.cest", .message = "unknown field 'cest' on model 'Notice'" },
        .{ .from = "notice.message", .to = "notice.flag", .message = "expects Text, got Bool" },
        .{ .from = "{msg}", .to = "{msg.typo}", .message = "cannot read field 'typo' on Text" },
        .{ .from = "absent", .to = "{msg}", .message = "unknown identifier 'msg'" },
        .{ .from = "</g>", .to = "<text>{msg}</text></g>", .message = "unknown identifier 'msg'" },
        .{ .from = "== \"permission\"", .to = "== \"permisson\"", .message = "Did you mean 'permission'?" },
        .{ .from = "\"row\"", .to = "\"rwo\"", .message = "Did you mean 'row'?" },
    };
    for (cases) |case| {
        const invalid = try std.mem.replaceOwned(u8, std.testing.allocator, source, case.from, case.to);
        defer std.testing.allocator.free(invalid);
        var result = try compileSource(std.testing.allocator, invalid, .nvim);
        defer result.deinit();
        try std.testing.expect(result.diagnostics.hasErrors());
        const diagnostic = result.diagnostics.items.items[0];
        try std.testing.expect(std.mem.endsWith(u8, diagnostic.message, case.message));
    }
}

test "pact when let narrows optional types, checks presence against nil, and scopes binding strictly to then branch" {
    const valid_src =
        \\model Notice {
        \\  error: Text?
        \\  severity: "warn" | "error"?
        \\}
        \\export view NoticeView(notice: Notice) {
        \\  <svg>
        \\    when let message = notice.error {
        \\      <text fill="UiError">{message}</text>
        \\    } else {
        \\      <text fill="UiMuted">ok</text>
        \\    }
        \\  </svg>
        \\}
    ;

    var res = try compileSource(std.testing.allocator, valid_src, .nvim);
    defer res.deinit();
    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local loop_0 = props.notice.error") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "if loop_0 ~= nil then") != null);

    var zig_res = try compileSource(std.testing.allocator, valid_src, .zig);
    defer zig_res.deinit();
    try std.testing.expect(zig_res.isOk());
    try std.testing.expect(std.mem.indexOf(u8, zig_res.zig_source.?, "if (props.notice.@\"error\") |message|") != null);

    const bad_field_src =
        \\model Notice {
        \\  error: Text?
        \\}
        \\export view BadField(notice: Notice) {
        \\  <svg>
        \\    when let message = notice.error {
        \\      <text>{message.typo}</text>
        \\    }
        \\  </svg>
        \\}
    ;
    var bad_field = try compileSource(std.testing.allocator, bad_field_src, .nvim);
    defer bad_field.deinit();
    try std.testing.expect(!bad_field.isOk());

    const out_of_scope_else =
        \\model Notice {
        \\  error: Text?
        \\}
        \\export view BadElse(notice: Notice) {
        \\  <svg>
        \\    when let message = notice.error {
        \\      <text>{message}</text>
        \\    } else {
        \\      <text>{message}</text>
        \\    }
        \\  </svg>
        \\}
    ;
    var bad_else = try compileSource(std.testing.allocator, out_of_scope_else, .nvim);
    defer bad_else.deinit();
    try std.testing.expect(!bad_else.isOk());

    const out_of_scope_after =
        \\model Notice {
        \\  error: Text?
        \\}
        \\export view BadAfter(notice: Notice) {
        \\  <svg>
        \\    when let message = notice.error {
        \\      <text>{message}</text>
        \\    }
        \\    <text>{message}</text>
        \\  </svg>
        \\}
    ;
    var bad_after = try compileSource(std.testing.allocator, out_of_scope_after, .nvim);
    defer bad_after.deinit();
    try std.testing.expect(!bad_after.isOk());
}

test "pact compiles declarative every and after timers with type checks and tree-shaking" {
    const valid_src =
        \\export view Countdown(limit: Number) {
        \\  state count: Number = 0
        \\  timer tick every 20 when count < limit { count = count + 1 }
        \\  timer done after 100 when count >= limit { editor.close() }
        \\  <svg>
        \\    <text>{format("%d", count)}</text>
        \\  </svg>
        \\}
    ;
    var res = try compileSource(std.testing.allocator, valid_src, .nvim);
    defer res.deinit();
    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local _sync_timers =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_sync_timers(handle, plan.timers)") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_sync_timers(self, nil)") != null);

    const no_timer_src =
        \\export view Plain() {
        \\  <svg><text>plain</text></svg>
        \\}
    ;
    var plain = try compileSource(std.testing.allocator, no_timer_src, .nvim);
    defer plain.deinit();
    try std.testing.expect(plain.isOk());
    try std.testing.expect(std.mem.indexOf(u8, plain.lua_source.?, "_sync_timers") == null);

    const bad_delay =
        \\export view BadDelay() {
        \\  state count: Number = 0
        \\  timer tick every "fast" { count = count + 1 }
        \\  <svg><text>{format("%d", count)}</text></svg>
        \\}
    ;
    var r_delay = try compileSource(std.testing.allocator, bad_delay, .nvim);
    defer r_delay.deinit();
    try std.testing.expect(!r_delay.isOk());

    const bad_cond =
        \\export view BadCond() {
        \\  state count: Number = 0
        \\  timer tick every 20 when count { count = count + 1 }
        \\  <svg><text>{format("%d", count)}</text></svg>
        \\}
    ;
    var r_cond = try compileSource(std.testing.allocator, bad_cond, .nvim);
    defer r_cond.deinit();
    try std.testing.expect(!r_cond.isOk());

    const dup_timer =
        \\export view DupTimer() {
        \\  state count: Number = 0
        \\  timer tick every 20 { count = count + 1 }
        \\  timer tick after 50 { count = 0 }
        \\  <svg><text>{format("%d", count)}</text></svg>
        \\}
    ;
    var r_dup = try compileSource(std.testing.allocator, dup_timer, .nvim);
    defer r_dup.deinit();
    try std.testing.expect(!r_dup.isOk());
}

test "pact compiles editable input with typed Text value binding and tree-shaken sync_input" {
    const valid_src =
        \\popup QuickFilter(title = "Filter", width = 40) {
        \\  state query: Text = ""
        \\  state submitted: Text = ""
        \\  <svg>
        \\    <input value={query} placeholder="Type..." prompt="> " on:change={query = value} on:submit={submitted = value} />
        \\    <text>{format("q=%s s=%s", query, submitted)}</text>
        \\  </svg>
        \\}
    ;
    var res = try compileSource(std.testing.allocator, valid_src, .nvim);
    defer res.deinit();
    try std.testing.expect(res.isOk());
    const lua = res.lua_source.?;
    try std.testing.expect(std.mem.indexOf(u8, lua, "local _sync_input =") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_sync_input(handle, plan.inputs)") != null);
    try std.testing.expect(std.mem.indexOf(u8, lua, "_sync_input(self, nil)") != null);

    const no_input_src =
        \\export view Plain() {
        \\  <svg><text>plain</text></svg>
        \\}
    ;
    var plain = try compileSource(std.testing.allocator, no_input_src, .nvim);
    defer plain.deinit();
    try std.testing.expect(plain.isOk());
    try std.testing.expect(std.mem.indexOf(u8, plain.lua_source.?, "_sync_input") == null);

    const bad_value_type =
        \\export view BadInput() {
        \\  state count: Number = 0
        \\  <svg>
        \\    <input value={count} />
        \\  </svg>
        \\}
    ;
    var r_bad = try compileSource(std.testing.allocator, bad_value_type, .nvim);
    defer r_bad.deinit();
    try std.testing.expect(!r_bad.isOk());

    const bad_assign_type =
        \\export view BadAssign() {
        \\  state count: Number = 0
        \\  <svg>
        \\    <input value="" on:change={count = value} />
        \\  </svg>
        \\}
    ;
    var r_assign = try compileSource(std.testing.allocator, bad_assign_type, .nvim);
    defer r_assign.deinit();
    try std.testing.expect(!r_assign.isOk());
}
