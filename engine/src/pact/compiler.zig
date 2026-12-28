const std = @import("std");
const diagnostic_mod = @import("diagnostic.zig");
const parser_mod = @import("parser.zig");
const ir_mod = @import("ir.zig");
const lower_mod = @import("lower.zig");
const lua_backend = @import("backend/lua.zig");

pub const DiagnosticList = diagnostic_mod.DiagnosticList;
pub const Module = ir_mod.Module;

pub const Target = enum {
    lua,
    ir,
};

pub const CompileResult = struct {
    arena: std.heap.ArenaAllocator,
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

pub fn compileSource(gpa: std.mem.Allocator, source: []const u8, target: Target) !CompileResult {
    var result = CompileResult{
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    errdefer result.deinit();

    const alloc = result.arena.allocator();
    var parser = parser_mod.Parser.init(alloc, source, &result.diagnostics);
    const parsed = parser.parseModuleLeaky() catch |err| switch (err) {
        error.InvalidSyntax => return result,
        error.OutOfMemory => return error.OutOfMemory,
    };

    var lowerer = lower_mod.Lowerer.init(alloc, &result.diagnostics);
    const lowered = lowerer.lowerModuleLeaky(parsed) catch |err| switch (err) {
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
        .ir => {},
    }
    return result;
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
