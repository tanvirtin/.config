const std = @import("std");
const span_mod = @import("span.zig");
const diagnostic_mod = @import("diagnostic.zig");
const ast = @import("ast.zig");
const ir = @import("ir.zig");
const Lexer = @import("lexer.zig").Lexer;

pub const Span = span_mod.Span;
pub const DiagnosticList = diagnostic_mod.DiagnosticList;

pub const LowerError = error{
    OutOfMemory,
    SemanticError,
};

const Suggestion = struct {
    input: []const u8,
    match: ?[]const u8 = null,
    ambiguous: bool = false,

    fn isNear(a: []const u8, b: []const u8) bool {
        if (a.len > b.len) return isNear(b, a);
        if (b.len - a.len > 1 or a.len < 2) return false;
        var i: usize = 0;
        while (i < a.len and a[i] == b[i]) i += 1;
        if (a.len != b.len) return std.mem.eql(u8, a[i..], b[i + 1 ..]);
        if (i == a.len) return false;
        if (std.mem.eql(u8, a[i + 1 ..], b[i + 1 ..])) return true;
        return i + 1 < a.len and a[i] == b[i + 1] and a[i + 1] == b[i] and
            std.mem.eql(u8, a[i + 2 ..], b[i + 2 ..]);
    }

    fn consider(self: *Suggestion, candidate: []const u8) void {
        if (self.ambiguous or !isNear(self.input, candidate)) return;
        if (self.match) |previous| self.ambiguous = !std.mem.eql(u8, previous, candidate);
        self.match = candidate;
    }

    fn suffix(self: Suggestion, allocator: std.mem.Allocator) LowerError![]const u8 {
        if (self.ambiguous) return "";
        const candidate = self.match orelse return "";
        return std.fmt.allocPrint(allocator, ". Did you mean '{s}'?", .{candidate});
    }
};

const BindingInfo = struct {
    index: u32,
    type_ref: ir.TypeRef,
};

const LoopBinding = struct {
    name: []const u8,
    depth: u32,
    type_ref: ir.TypeRef,
};

const Scope = struct {
    params: std.StringHashMapUnmanaged(BindingInfo) = .empty,
    states: std.StringHashMapUnmanaged(BindingInfo) = .empty,
    derives: std.StringHashMapUnmanaged(BindingInfo) = .empty,
    loops: std.ArrayListUnmanaged(LoopBinding) = .empty,
    defs: std.StringHashMapUnmanaged(void) = .empty,
    editor_deps: ir.EditorDeps = .{},
    allow_state_mutation: bool = false,
    allow_host_actions: bool = false,
    input_value_text: bool = false,
};

const builtins = std.StaticStringMap(void).initComptime(.{
    .{ "theme", {} },
    .{ "capability", {} },
    .{ "value", {} },
    .{ "event", {} },
    .{ "contains", {} },
    .{ "len", {} },
    .{ "filter", {} },
    .{ "format", {} },
    .{ "min", {} },
    .{ "max", {} },
    .{ "floor", {} },
    .{ "ceil", {} },
    .{ "sqrt", {} },
    .{ "str", {} },
    .{ "join", {} },
    .{ "truncate", {} },
    .{ "slice", {} },
    .{ "repeat", {} },
    .{ "upper", {} },
    .{ "lower", {} },
});

pub const ImportedModule = struct {
    path: []const u8,
    module: ir.Module,
};

pub const Lowerer = struct {
    allocator: std.mem.Allocator,
    diagnostics: *DiagnosticList,
    known_components: std.StringHashMapUnmanaged(void) = .empty,
    models: std.StringHashMapUnmanaged(ir.ModelDef) = .empty,
    ports: std.StringHashMapUnmanaged(ir.PortDef) = .empty,
    module_defs: std.StringHashMapUnmanaged(void) = .empty,

    pub fn init(allocator: std.mem.Allocator, diagnostics: *DiagnosticList) Lowerer {
        return .{
            .allocator = allocator,
            .diagnostics = diagnostics,
        };
    }

    pub fn lowerModuleLeaky(self: *Lowerer, module: ast.Module) LowerError!ir.Module {
        return self.lowerModuleWithImportsLeaky(module, &.{});
    }

    pub fn lowerModuleWithImportsLeaky(
        self: *Lowerer,
        module: ast.Module,
        imported_modules: []const ImportedModule,
    ) LowerError!ir.Module {
        var imports: std.ArrayListUnmanaged(ir.ImportDecl) = .empty;
        var lowered_models: std.ArrayListUnmanaged(ir.ModelDef) = .empty;
        var lowered_ports: std.ArrayListUnmanaged(ir.PortDef) = .empty;
        var imported_defs: std.ArrayListUnmanaged(ir.DefEntry) = .empty;

        try self.registerBuiltinEditorTypes();

        for (module.imports) |imp| {
            const resolved = findImportedModule(imported_modules, imp.path);
            var comp_names: std.ArrayListUnmanaged([]const u8) = .empty;
            var merges_defs = false;
            var imp_has_svg = false;

            if (resolved) |dep| {
                merges_defs = dep.defs.len > 0 or dep.imported_defs.len > 0;
                imp_has_svg = dep.hasSvg();
                for (dep.imported_defs) |def| {
                    if (!self.module_defs.contains(def.id)) {
                        try self.module_defs.put(self.allocator, def.id, {});
                        try imported_defs.append(self.allocator, def);
                    }
                }
                for (dep.defs) |def| {
                    if (!self.module_defs.contains(def.id)) {
                        try self.module_defs.put(self.allocator, def.id, {});
                        try imported_defs.append(self.allocator, def);
                    }
                }

                for (imp.names) |name| {
                    if (hasExportedComponent(dep, name)) {
                        const gop = try self.known_components.getOrPut(self.allocator, name);
                        if (gop.found_existing) {
                            try self.diagnostics.addErrorFmt(
                                self.allocator,
                                imp.span,
                                "duplicate imported component '{s}'",
                                .{name},
                            );
                        }
                        try comp_names.append(self.allocator, name);
                    } else if (findModel(dep, name)) |m| {
                        try self.importModelRecursive(dep, m, &lowered_models, imp.span);
                    } else if (findPort(dep, name)) |p| {
                        try self.importPort(dep, p, &lowered_models, &lowered_ports, imp.span);
                    } else {
                        try self.diagnostics.addErrorFmt(
                            self.allocator,
                            imp.span,
                            "imported symbol '{s}' not found in '{s}'",
                            .{ name, imp.path },
                        );
                    }
                }
            } else {
                merges_defs = true;
                for (imp.names) |name| {
                    const gop = try self.known_components.getOrPut(self.allocator, name);
                    if (gop.found_existing) {
                        try self.diagnostics.addErrorFmt(
                            self.allocator,
                            imp.span,
                            "duplicate imported component '{s}'",
                            .{name},
                        );
                    }
                    try comp_names.append(self.allocator, name);
                }
            }

            try imports.append(self.allocator, .{
                .names = imp.names,
                .component_names = try comp_names.toOwnedSlice(self.allocator),
                .merges_defs = merges_defs,
                .has_svg = imp_has_svg,
                .path = imp.path,
                .span = imp.span,
            });
        }

        for (module.models) |m| {
            const gop = try self.models.getOrPut(self.allocator, m.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(self.allocator, m.span, "duplicate model '{s}'", .{m.name});
            }
            gop.value_ptr.* = .{ .name = m.name, .fields = &.{}, .span = m.span };
        }

        for (module.ports) |p| {
            if (self.models.contains(p.name)) {
                try self.diagnostics.addErrorFmt(self.allocator, p.span, "port '{s}' collides with model name", .{p.name});
            }
            const gop = try self.ports.getOrPut(self.allocator, p.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(self.allocator, p.span, "duplicate port '{s}'", .{p.name});
            }
            gop.value_ptr.* = .{ .name = p.name, .sources = &.{}, .intents = &.{}, .span = p.span };
        }

        for (module.models) |m| {
            const def = try self.lowerModel(m);
            try self.models.put(self.allocator, def.name, def);
            try lowered_models.append(self.allocator, def);
        }

        for (module.ports) |p| {
            const def = try self.lowerPort(p);
            try self.ports.put(self.allocator, def.name, def);
            try lowered_ports.append(self.allocator, def);
        }

        for (module.components) |comp| {
            const gop = try self.known_components.getOrPut(self.allocator, comp.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    comp.span,
                    "duplicate component '{s}'",
                    .{comp.name},
                );
            }
        }

        var empty_scope: Scope = .{};
        var top_defs: std.ArrayListUnmanaged(ir.DefEntry) = .empty;
        for (module.defs) |defs_elem| {
            try self.collectDefBlock(&empty_scope, defs_elem, &top_defs, true);
        }

        var components: std.ArrayListUnmanaged(ir.Component) = .empty;
        for (module.components) |comp| {
            try components.append(self.allocator, try self.lowerComponent(comp));
        }

        if (self.diagnostics.hasErrors()) return error.SemanticError;

        return .{
            .imports = try imports.toOwnedSlice(self.allocator),
            .models = try lowered_models.toOwnedSlice(self.allocator),
            .ports = try lowered_ports.toOwnedSlice(self.allocator),
            .defs = try top_defs.toOwnedSlice(self.allocator),
            .imported_defs = try imported_defs.toOwnedSlice(self.allocator),
            .components = try components.toOwnedSlice(self.allocator),
        };
    }

    fn findImportedModule(imported: []const ImportedModule, path: []const u8) ?ir.Module {
        for (imported) |entry| {
            if (std.mem.eql(u8, entry.path, path)) return entry.module;
        }
        return null;
    }

    fn hasExportedComponent(dep: ir.Module, name: []const u8) bool {
        var has_explicit_export = false;
        for (dep.components) |comp| {
            if (comp.exported or comp.is_view) has_explicit_export = true;
        }
        for (dep.components) |comp| {
            if (std.mem.eql(u8, comp.name, name)) {
                return !has_explicit_export or comp.exported or comp.is_view;
            }
        }
        return false;
    }

    fn findModel(dep: ir.Module, name: []const u8) ?ir.ModelDef {
        for (dep.models) |m| {
            if (std.mem.eql(u8, m.name, name)) return m;
        }
        return null;
    }

    fn findPort(dep: ir.Module, name: []const u8) ?ir.PortDef {
        for (dep.ports) |p| {
            if (std.mem.eql(u8, p.name, name)) return p;
        }
        return null;
    }

    fn importTypeDeps(
        self: *Lowerer,
        dep: ir.Module,
        t: ir.TypeRef,
        lowered_models: *std.ArrayListUnmanaged(ir.ModelDef),
        span: Span,
    ) LowerError!void {
        switch (t) {
            .model => |name| {
                if (!self.models.contains(name)) {
                    if (findModel(dep, name)) |m| {
                        try self.importModelRecursive(dep, m, lowered_models, span);
                    }
                }
            },
            .list => |inner| try self.importTypeDeps(dep, inner.*, lowered_models, span),
            .optional => |inner| try self.importTypeDeps(dep, inner.*, lowered_models, span),
            else => {},
        }
    }

    fn importModelRecursive(
        self: *Lowerer,
        dep: ir.Module,
        m: ir.ModelDef,
        lowered_models: *std.ArrayListUnmanaged(ir.ModelDef),
        span: Span,
    ) LowerError!void {
        if (self.models.contains(m.name)) return;
        try self.models.put(self.allocator, m.name, m);
        try lowered_models.append(self.allocator, m);
        for (m.fields) |field| {
            try self.importTypeDeps(dep, field.type_ref, lowered_models, span);
        }
    }

    fn importPort(
        self: *Lowerer,
        dep: ir.Module,
        p: ir.PortDef,
        lowered_models: *std.ArrayListUnmanaged(ir.ModelDef),
        lowered_ports: *std.ArrayListUnmanaged(ir.PortDef),
        span: Span,
    ) LowerError!void {
        if (self.models.contains(p.name)) {
            try self.diagnostics.addErrorFmt(self.allocator, span, "imported port '{s}' collides with model name", .{p.name});
            return;
        }
        if (self.ports.contains(p.name)) {
            try self.diagnostics.addErrorFmt(self.allocator, span, "duplicate imported port '{s}'", .{p.name});
            return;
        }
        try self.ports.put(self.allocator, p.name, p);
        try lowered_ports.append(self.allocator, p);
        for (p.sources) |src| {
            try self.importTypeDeps(dep, src.type_ref, lowered_models, span);
        }
        for (p.intents) |intent| {
            for (intent.params) |param| {
                try self.importTypeDeps(dep, param.type_ref, lowered_models, span);
            }
        }
    }

    fn lowerTypeExpr(self: *Lowerer, expr: ast.TypeExpr, span: Span) LowerError!ir.TypeRef {
        switch (expr) {
            .named => |name| {
                const resolved = self.resolveTypeName(name);
                if (resolved == .any and !std.mem.eql(u8, name, "Any")) {
                    var hint = Suggestion{ .input = name };
                    for ([_][]const u8{ "Id", "Text", "Number", "Bool", "Any" }) |builtin| hint.consider(builtin);
                    var models = self.models.keyIterator();
                    while (models.next()) |model| hint.consider(model.*);
                    var ports = self.ports.keyIterator();
                    while (ports.next()) |port| hint.consider(port.*);
                    try self.diagnostics.addErrorFmt(self.allocator, span, "unknown type '{s}'{s}", .{ name, try hint.suffix(self.allocator) });
                }
                return resolved;
            },
            .list => |inner| {
                const ptr = try self.allocator.create(ir.TypeRef);
                ptr.* = try self.lowerTypeExpr(inner.*, span);
                return .{ .list = ptr };
            },
            .optional => |inner| {
                const ptr = try self.allocator.create(ir.TypeRef);
                ptr.* = try self.lowerTypeExpr(inner.*, span);
                return .{ .optional = ptr };
            },
            .string_union => |values| return .{ .string_union = values },
        }
    }

    fn resolveTypeName(self: *const Lowerer, raw: []const u8) ir.TypeRef {
        if (std.mem.eql(u8, raw, "Id")) return .id;
        if (std.mem.eql(u8, raw, "Text")) return .text;
        if (std.mem.eql(u8, raw, "Number")) return .number;
        if (std.mem.eql(u8, raw, "Bool")) return .bool;
        if (std.mem.eql(u8, raw, "Any")) return .any;
        if (self.models.contains(raw)) return .{ .model = raw };
        if (self.ports.contains(raw)) return .{ .port = raw };
        return .any;
    }

    fn lowerModel(self: *Lowerer, m: ast.ModelDecl) LowerError!ir.ModelDef {
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        var fields: std.ArrayListUnmanaged(ir.ModelField) = .empty;
        for (m.fields) |field| {
            const gop = try seen.getOrPut(self.allocator, field.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    field.span,
                    "duplicate field '{s}' on model '{s}'",
                    .{ field.name, m.name },
                );
            }
            try fields.append(self.allocator, .{
                .name = field.name,
                .type_ref = try self.lowerTypeExpr(field.type_expr, field.span),
                .span = field.span,
            });
        }
        return .{
            .name = m.name,
            .fields = try fields.toOwnedSlice(self.allocator),
            .span = m.span,
        };
    }

    fn lowerPort(self: *Lowerer, p: ast.PortDecl) LowerError!ir.PortDef {
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        var sources: std.ArrayListUnmanaged(ir.PortSource) = .empty;
        var intents: std.ArrayListUnmanaged(ir.PortIntent) = .empty;

        for (p.sources) |src| {
            const gop = try seen.getOrPut(self.allocator, src.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    src.span,
                    "duplicate member '{s}' on port '{s}'",
                    .{ src.name, p.name },
                );
            }
            try sources.append(self.allocator, .{
                .name = src.name,
                .type_ref = try self.lowerTypeExpr(src.type_expr, src.span),
                .span = src.span,
            });
        }

        for (p.intents) |intent| {
            const gop = try seen.getOrPut(self.allocator, intent.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    intent.span,
                    "duplicate member '{s}' on port '{s}'",
                    .{ intent.name, p.name },
                );
            }
            var params: std.ArrayListUnmanaged(ir.PortIntentParam) = .empty;
            for (intent.params) |param| {
                try params.append(self.allocator, .{
                    .name = param.name,
                    .type_ref = try self.lowerTypeExpr(param.type_expr, param.span),
                    .span = param.span,
                });
            }
            try intents.append(self.allocator, .{
                .name = intent.name,
                .params = try params.toOwnedSlice(self.allocator),
                .span = intent.span,
            });
        }

        return .{
            .name = p.name,
            .sources = try sources.toOwnedSlice(self.allocator),
            .intents = try intents.toOwnedSlice(self.allocator),
            .span = p.span,
        };
    }

    fn registerBuiltinEditorTypes(self: *Lowerer) LowerError!void {
        const empty_span: Span = .{ .start = 0, .end = 0 };
        const diag_type = try self.allocator.create(ir.TypeRef);
        diag_type.* = .{ .model = "EditorDiagnostic" };

        const severity_values = try self.allocator.dupe([]const u8, &.{ "error", "warn", "info", "hint" });

        const buffer_fields = try self.allocator.dupe(ir.ModelField, &.{
            .{ .name = "bufnr", .type_ref = .number, .span = empty_span },
            .{ .name = "name", .type_ref = .text, .span = empty_span },
            .{ .name = "path", .type_ref = .text, .span = empty_span },
            .{ .name = "modified", .type_ref = .bool, .span = empty_span },
            .{ .name = "filetype", .type_ref = .text, .span = empty_span },
        });
        const cursor_fields = try self.allocator.dupe(ir.ModelField, &.{
            .{ .name = "line", .type_ref = .number, .span = empty_span },
            .{ .name = "col", .type_ref = .number, .span = empty_span },
        });
        const diag_fields = try self.allocator.dupe(ir.ModelField, &.{
            .{ .name = "id", .type_ref = .id, .span = empty_span },
            .{ .name = "bufnr", .type_ref = .number, .span = empty_span },
            .{ .name = "line", .type_ref = .number, .span = empty_span },
            .{ .name = "col", .type_ref = .number, .span = empty_span },
            .{ .name = "severity", .type_ref = .{ .string_union = severity_values }, .span = empty_span },
            .{ .name = "message", .type_ref = .text, .span = empty_span },
        });
        const editor_fields = try self.allocator.dupe(ir.ModelField, &.{
            .{ .name = "buffer", .type_ref = .{ .model = "EditorBuffer" }, .span = empty_span },
            .{ .name = "cursor", .type_ref = .{ .model = "EditorCursor" }, .span = empty_span },
            .{ .name = "diagnostics", .type_ref = .{ .list = diag_type }, .span = empty_span },
        });

        try self.models.put(self.allocator, "EditorBuffer", .{ .name = "EditorBuffer", .fields = buffer_fields, .span = empty_span });
        try self.models.put(self.allocator, "EditorCursor", .{ .name = "EditorCursor", .fields = cursor_fields, .span = empty_span });
        try self.models.put(self.allocator, "EditorDiagnostic", .{ .name = "EditorDiagnostic", .fields = diag_fields, .span = empty_span });
        try self.models.put(self.allocator, "Editor", .{ .name = "Editor", .fields = editor_fields, .span = empty_span });
    }

    fn lowerComponent(self: *Lowerer, comp: ast.ComponentDecl) LowerError!ir.Component {
        var scope: Scope = .{};
        var mod_it = self.module_defs.keyIterator();
        while (mod_it.next()) |key| {
            try scope.defs.put(self.allocator, key.*, {});
        }

        var params: std.ArrayListUnmanaged(ir.Param) = .empty;
        for (comp.params, 0..) |param, idx| {
            const param_type = try self.resolveBindingType(param.type_name, param.span);
            const gop = try scope.params.getOrPut(self.allocator, param.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    param.span,
                    "duplicate parameter '{s}' in component '{s}'",
                    .{ param.name, comp.name },
                );
            }
            gop.value_ptr.* = .{ .index = @intCast(idx), .type_ref = param_type };
            const default_ir = if (param.default) |def_expr|
                try self.lowerExpr(&scope, def_expr)
            else
                null;
            if (default_ir) |value| try self.validateValue(param.name, null, param_type, value);
            try params.append(self.allocator, .{
                .index = @intCast(idx),
                .name = param.name,
                .type_name = param.type_name,
                .type_ref = param_type,
                .is_port = param_type == .port,
                .default = default_ir,
                .span = param.span,
            });
        }

        var states: std.ArrayListUnmanaged(ir.StateSlot) = .empty;
        for (comp.states, 0..) |st, idx| {
            if (scope.params.contains(st.name) or scope.states.contains(st.name)) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    st.span,
                    "duplicate binding '{s}' in component '{s}'",
                    .{ st.name, comp.name },
                );
            }
            const init_ir = try self.lowerExpr(&scope, st.init);
            const state_type = if (st.type_name) |name| try self.resolveBindingType(name, st.span) else init_ir.type_ref;
            if (st.type_name != null) try self.validateValue(st.name, null, state_type, init_ir);
            try scope.states.put(self.allocator, st.name, .{ .index = @intCast(idx), .type_ref = state_type });
            try states.append(self.allocator, .{
                .index = @intCast(idx),
                .name = st.name,
                .type_name = st.type_name,
                .init = init_ir,
                .span = st.span,
            });
        }

        const derive_order = try self.orderDerives(comp.name, &scope, comp.derives);
        var derives: std.ArrayListUnmanaged(ir.DeriveSlot) = .empty;
        for (derive_order, 0..) |orig_idx, slot_idx| {
            const dv = comp.derives[orig_idx];
            const val_ir = try self.lowerExpr(&scope, dv.value);
            try scope.derives.put(self.allocator, dv.name, .{ .index = @intCast(slot_idx), .type_ref = val_ir.type_ref });
            try derives.append(self.allocator, .{
                .index = @intCast(slot_idx),
                .name = dv.name,
                .value = val_ir,
                .span = dv.span,
            });
        }

        var timers: std.ArrayListUnmanaged(ir.TimerSpec) = .empty;
        var seen_timers: std.StringHashMapUnmanaged(void) = .empty;
        for (comp.timers) |tm| {
            const gop = try seen_timers.getOrPut(self.allocator, tm.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    tm.span,
                    "duplicate timer '{s}' in component '{s}'",
                    .{ tm.name, comp.name },
                );
            }
            const delay_ir = try self.lowerExpr(&scope, tm.delay_ms);
            try self.validateValue(tm.name, null, .number, delay_ir);
            const cond_ir = if (tm.condition) |c| blk: {
                const lowered = try self.lowerExpr(&scope, c);
                try self.validateValue(tm.name, null, .bool, lowered);
                break :blk lowered;
            } else null;
            const prev_actions = scope.allow_host_actions;
            const prev_mutations = scope.allow_state_mutation;
            scope.allow_host_actions = true;
            scope.allow_state_mutation = true;
            defer {
                scope.allow_host_actions = prev_actions;
                scope.allow_state_mutation = prev_mutations;
            }
            const action_ir = try self.lowerExpr(&scope, tm.action);
            try timers.append(self.allocator, .{
                .name = tm.name,
                .mode = switch (tm.mode) {
                    .every => .every,
                    .after => .after,
                },
                .delay_ms = delay_ir,
                .condition = cond_ir,
                .action = action_ir,
                .span = tm.span,
            });
        }

        var comp_defs: std.ArrayListUnmanaged(ir.DefEntry) = .empty;
        for (comp.body) |node| {
            if (node == .element and std.mem.eql(u8, node.element.tag, "defs")) {
                try self.collectDefBlock(&scope, node.element, &comp_defs, false);
            }
        }

        var body: std.ArrayListUnmanaged(ir.Node) = .empty;
        for (comp.body) |node| {
            if (node == .element and std.mem.eql(u8, node.element.tag, "defs")) continue;
            try body.append(self.allocator, try self.lowerTemplateNode(&scope, node));
        }

        var host_options: std.ArrayListUnmanaged(ir.HostOption) = .empty;
        for (comp.host_options) |opt| {
            const valid_opt = switch (comp.host_kind) {
                .statusline => std.mem.eql(u8, opt.name, "global"),
                .popup => std.mem.eql(u8, opt.name, "title") or
                    std.mem.eql(u8, opt.name, "border") or
                    std.mem.eql(u8, opt.name, "width") or
                    std.mem.eql(u8, opt.name, "max_height") or
                    std.mem.eql(u8, opt.name, "key") or
                    std.mem.eql(u8, opt.name, "command") or
                    std.mem.eql(u8, opt.name, "cursorline") or
                    std.mem.eql(u8, opt.name, "wrap"),
                else => false,
            };
            if (!valid_opt) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    opt.span,
                    "unknown {s} host option '{s}'",
                    .{ @tagName(comp.host_kind), opt.name },
                );
            }
            try host_options.append(self.allocator, .{
                .name = opt.name,
                .value = try self.lowerExpr(&scope, opt.value),
                .span = opt.span,
            });
        }

        return .{
            .exported = comp.exported,
            .is_view = comp.is_view,
            .host_kind = switch (comp.host_kind) {
                .component => .component,
                .view => .view,
                .statusline => .statusline,
                .popup => .popup,
            },
            .host_options = try host_options.toOwnedSlice(self.allocator),
            .editor_deps = scope.editor_deps,
            .name = comp.name,
            .params = try params.toOwnedSlice(self.allocator),
            .states = try states.toOwnedSlice(self.allocator),
            .derives = try derives.toOwnedSlice(self.allocator),
            .timers = try timers.toOwnedSlice(self.allocator),
            .defs = try comp_defs.toOwnedSlice(self.allocator),
            .body = try body.toOwnedSlice(self.allocator),
            .span = comp.span,
        };
    }

    fn resolveBindingType(self: *Lowerer, raw: []const u8, span: Span) LowerError!ir.TypeRef {
        var lexer = Lexer.init(raw);
        return self.readBindingType(&lexer, span);
    }

    fn readBindingType(self: *Lowerer, lexer: *Lexer, span: Span) LowerError!ir.TypeRef {
        const name = lexer.nextCode().lexeme;
        lexer.skipWhitespaceAndComments();
        var result: ir.TypeRef = undefined;
        if (lexer.peekChar() == '<') {
            _ = lexer.nextCode();
            const inner = try self.allocator.create(ir.TypeRef);
            inner.* = try self.readBindingType(lexer, span);
            _ = lexer.nextCode();
            if (!std.mem.eql(u8, name, "List")) {
                try self.diagnostics.addErrorFmt(self.allocator, span, "unknown generic type '{s}'", .{name});
            }
            result = .{ .list = inner };
        } else {
            result = try self.lowerTypeExpr(.{ .named = name }, span);
        }
        lexer.skipWhitespaceAndComments();
        if (lexer.peekChar() != '?') return result;
        _ = lexer.nextCode();
        const inner = try self.allocator.create(ir.TypeRef);
        inner.* = result;
        return .{ .optional = inner };
    }

    fn orderDerives(
        self: *Lowerer,
        comp_name: []const u8,
        scope: *const Scope,
        derives: []const ast.DeriveDecl,
    ) LowerError![]const usize {
        var index_by_name: std.StringHashMapUnmanaged(usize) = .empty;
        for (derives, 0..) |dv, idx| {
            if (scope.params.contains(dv.name) or scope.states.contains(dv.name) or index_by_name.contains(dv.name)) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    dv.span,
                    "duplicate derived binding '{s}' in component '{s}'",
                    .{ dv.name, comp_name },
                );
                continue;
            }
            try index_by_name.put(self.allocator, dv.name, idx);
        }

        const visit_state = try self.allocator.alloc(u8, derives.len);
        @memset(visit_state, 0);
        var order: std.ArrayListUnmanaged(usize) = .empty;

        for (0..derives.len) |idx| {
            if (visit_state[idx] == 0) {
                try self.visitDerive(idx, derives, &index_by_name, visit_state, &order);
            }
        }
        return order.toOwnedSlice(self.allocator);
    }

    fn visitDerive(
        self: *Lowerer,
        idx: usize,
        derives: []const ast.DeriveDecl,
        index_by_name: *const std.StringHashMapUnmanaged(usize),
        visit_state: []u8,
        order: *std.ArrayListUnmanaged(usize),
    ) LowerError!void {
        visit_state[idx] = 1;
        var deps: std.ArrayListUnmanaged([]const u8) = .empty;
        try collectExprIdents(self.allocator, derives[idx].value, &deps);

        for (deps.items) |dep| {
            if (index_by_name.get(dep)) |dep_idx| {
                if (visit_state[dep_idx] == 1) {
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        derives[idx].span,
                        "cyclic derive dependency involving '{s}' and '{s}'",
                        .{ derives[idx].name, dep },
                    );
                } else if (visit_state[dep_idx] == 0) {
                    try self.visitDerive(dep_idx, derives, index_by_name, visit_state, order);
                }
            }
        }

        visit_state[idx] = 2;
        try order.append(self.allocator, idx);
    }

    fn collectDefBlock(
        self: *Lowerer,
        scope: *Scope,
        defs_elem: ast.ElementNode,
        out: *std.ArrayListUnmanaged(ir.DefEntry),
        is_module_level: bool,
    ) LowerError!void {
        for (defs_elem.children) |child| {
            if (child != .element) {
                try self.diagnostics.addError(self.allocator, defs_elem.span, "<defs> may only contain SVG elements with an id attribute");
                continue;
            }
            const elem = child.element;
            var found_id: ?[]const u8 = null;
            for (elem.attrs) |attr| {
                if (std.mem.eql(u8, attr.name, "id")) {
                    switch (attr.value) {
                        .string => |s| found_id = s,
                        else => try self.diagnostics.addError(self.allocator, attr.span, "<defs> child id must be a string literal"),
                    }
                }
            }
            const id = found_id orelse {
                try self.diagnostics.addErrorFmt(self.allocator, elem.span, "<defs> child '<{s}>' requires an id=\"...\" attribute", .{elem.tag});
                continue;
            };
            if (scope.defs.contains(id)) {
                try self.diagnostics.addErrorFmt(self.allocator, elem.span, "duplicate <defs> id '{s}'", .{id});
                continue;
            }
            try scope.defs.put(self.allocator, id, {});
            if (is_module_level) {
                try self.module_defs.put(self.allocator, id, {});
            }
            const lowered = try self.lowerElement(scope, elem);
            try out.append(self.allocator, .{
                .id = id,
                .element = lowered,
                .span = elem.span,
            });
        }
    }

    fn lowerTemplateNode(self: *Lowerer, scope: *Scope, node: ast.TemplateNode) LowerError!ir.Node {
        switch (node) {
            .element => |elem| return .{ .element = try self.lowerElement(scope, elem) },
            .text => |txt| return .{ .text_literal = .{ .value = txt.value, .span = txt.span } },
            .expr => |ex| return .{ .text_expr = .{ .expr = try self.lowerExpr(scope, ex.expr), .span = ex.span } },
            .for_loop => |loop| {
                const iterable = try self.lowerExpr(scope, loop.iterable);
                const item_type: ir.TypeRef = switch (iterable.type_ref) {
                    .list => |inner| inner.*,
                    .any => .any,
                    else => blk: {
                        try self.diagnostics.addErrorFmt(self.allocator, iterable.span, "expected List in for loop, got {s}", .{try self.describeType(iterable.type_ref)});
                        break :blk .any;
                    },
                };
                const depth: u32 = @intCast(scope.loops.items.len);
                try scope.loops.append(self.allocator, .{
                    .name = loop.item,
                    .depth = depth,
                    .type_ref = item_type,
                });
                defer _ = scope.loops.pop();

                const key_expr = try self.lowerExpr(scope, loop.key);
                var body: std.ArrayListUnmanaged(ir.Node) = .empty;
                for (loop.body) |child| {
                    try body.append(self.allocator, try self.lowerTemplateNode(scope, child));
                }
                return .{ .repeat = .{
                    .item = loop.item,
                    .depth = depth,
                    .iterable = iterable,
                    .key = key_expr,
                    .body = try body.toOwnedSlice(self.allocator),
                    .span = loop.span,
                } };
            },
            .when_branch => |branch| {
                const cond = try self.lowerExpr(scope, branch.condition);
                var then_nodes: std.ArrayListUnmanaged(ir.Node) = .empty;
                for (branch.then_body) |child| {
                    try then_nodes.append(self.allocator, try self.lowerTemplateNode(scope, child));
                }
                var else_nodes: std.ArrayListUnmanaged(ir.Node) = .empty;
                for (branch.else_body) |child| {
                    try else_nodes.append(self.allocator, try self.lowerTemplateNode(scope, child));
                }
                return .{ .conditional = .{
                    .condition = cond,
                    .then_body = try then_nodes.toOwnedSlice(self.allocator),
                    .else_body = try else_nodes.toOwnedSlice(self.allocator),
                    .span = branch.span,
                } };
            },
            .when_let => |wl| {
                const value = try self.lowerExpr(scope, wl.value);
                const inner_type: ir.TypeRef = switch (value.type_ref) {
                    .optional => |inner| inner.*,
                    else => value.type_ref,
                };
                const depth: u32 = @intCast(scope.loops.items.len);
                var then_nodes: std.ArrayListUnmanaged(ir.Node) = .empty;
                {
                    try scope.loops.append(self.allocator, .{
                        .name = wl.binding,
                        .depth = depth,
                        .type_ref = inner_type,
                    });
                    defer _ = scope.loops.pop();
                    for (wl.then_body) |child| {
                        try then_nodes.append(self.allocator, try self.lowerTemplateNode(scope, child));
                    }
                }
                var else_nodes: std.ArrayListUnmanaged(ir.Node) = .empty;
                for (wl.else_body) |child| {
                    try else_nodes.append(self.allocator, try self.lowerTemplateNode(scope, child));
                }
                return .{ .when_let = .{
                    .binding = wl.binding,
                    .depth = depth,
                    .value = value,
                    .then_body = try then_nodes.toOwnedSlice(self.allocator),
                    .else_body = try else_nodes.toOwnedSlice(self.allocator),
                    .span = wl.span,
                } };
            },
        }
    }

    fn lowerElement(self: *Lowerer, scope: *Scope, elem: ast.ElementNode) LowerError!ir.ElementNode {
        const kind: ir.ElementKind = if (elem.is_component) blk: {
            if (!self.known_components.contains(elem.tag)) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    elem.span,
                    "unknown component '<{s}>'",
                    .{elem.tag},
                );
            }
            break :blk .component;
        } else ir.ElementKind.fromTag(elem.tag) orelse blk: {
            try self.diagnostics.addErrorFmt(
                self.allocator,
                elem.span,
                "unknown SVG or Pact element '<{s}>'",
                .{elem.tag},
            );
            break :blk .group;
        };

        var seen_attrs: std.StringHashMapUnmanaged(void) = .empty;
        var attrs: std.ArrayListUnmanaged(ir.Attribute) = .empty;
        for (elem.attrs) |attr| {
            const gop = try seen_attrs.getOrPut(self.allocator, attr.name);
            if (gop.found_existing) {
                try self.diagnostics.addErrorFmt(
                    self.allocator,
                    attr.span,
                    "duplicate attribute '{s}' on '<{s}>'",
                    .{ attr.name, elem.tag },
                );
            }

            if (attr.value == .string) {
                try self.validateDefRef(scope, attr.name, attr.value.string, attr.span);
            }

            const lowered_val: ir.AttrValue = switch (attr.value) {
                .string => |s| .{ .string = s },
                .expr => |ex| .{ .expr = try self.lowerExpr(scope, ex) },
                .bare_true => .bare_true,
            };

            if (!elem.is_component and std.mem.eql(u8, attr.name, "direction")) {
                const directions = &[_][]const u8{ "row", "column", "horizontal", "vertical", "ltr", "rtl" };
                switch (lowered_val) {
                    .string => |raw| try self.validateChoice("direction", directions, raw, attr.span),
                    .expr => |value| {
                        if (value.kind == .string) {
                            try self.validateChoice("direction", directions, value.kind.string, value.span);
                        } else if (!acceptsType(.text, value.type_ref)) {
                            try self.diagnostics.addError(self.allocator, value.span, "direction expects a text value");
                        }
                    },
                    .bare_true => try self.diagnostics.addError(self.allocator, attr.span, "direction expects a text value"),
                }
            }
            if (!elem.is_component and kind == .input and
                (std.mem.eql(u8, attr.name, "value") or
                    std.mem.eql(u8, attr.name, "placeholder") or
                    std.mem.eql(u8, attr.name, "prompt")))
            {
                if (lowered_val == .expr) {
                    try self.validateValue(attr.name, null, .text, lowered_val.expr);
                }
            }
            try attrs.append(self.allocator, .{
                .name = attr.name,
                .category = ir.AttrCategory.classify(attr.name, elem.is_component),
                .value = lowered_val,
                .span = attr.span,
            });
        }

        var events: std.ArrayListUnmanaged(ir.EventHandler) = .empty;
        const prev_mutate = scope.allow_state_mutation;
        const prev_actions = scope.allow_host_actions;
        const prev_input_val = scope.input_value_text;
        scope.allow_state_mutation = true;
        scope.allow_host_actions = true;
        defer {
            scope.allow_state_mutation = prev_mutate;
            scope.allow_host_actions = prev_actions;
            scope.input_value_text = prev_input_val;
        }

        for (elem.events) |ev| {
            scope.input_value_text = kind == .input and
                (std.mem.eql(u8, ev.event, "change") or std.mem.eql(u8, ev.event, "submit"));
            try events.append(self.allocator, .{
                .event = ev.event,
                .body = try self.lowerExpr(scope, ev.handler),
                .span = ev.span,
            });
        }

        scope.allow_state_mutation = prev_mutate;
        scope.allow_host_actions = prev_actions;
        scope.input_value_text = prev_input_val;

        var children: std.ArrayListUnmanaged(ir.Node) = .empty;
        for (elem.children) |child| {
            try children.append(self.allocator, try self.lowerTemplateNode(scope, child));
        }

        return .{
            .kind = kind,
            .tag = elem.tag,
            .attrs = try attrs.toOwnedSlice(self.allocator),
            .events = try events.toOwnedSlice(self.allocator),
            .children = try children.toOwnedSlice(self.allocator),
            .span = elem.span,
        };
    }

    fn validateDefRef(self: *Lowerer, scope: *const Scope, attr_name: []const u8, raw: []const u8, span: Span) LowerError!void {
        if (std.mem.eql(u8, attr_name, "href") or std.mem.eql(u8, attr_name, "style")) {
            if (std.mem.startsWith(u8, raw, "#") and raw.len > 1) {
                const ref_id = raw[1..];
                if (!scope.defs.contains(ref_id)) {
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        span,
                        "unknown <defs> reference '#{s}'",
                        .{ref_id},
                    );
                }
            }
        } else if (std.mem.eql(u8, attr_name, "clip-path")) {
            if (std.mem.startsWith(u8, raw, "url(#") and std.mem.endsWith(u8, raw, ")") and raw.len > 6) {
                const ref_id = raw[5 .. raw.len - 1];
                if (!scope.defs.contains(ref_id)) {
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        span,
                        "unknown <defs> clipPath reference '#{s}'",
                        .{ref_id},
                    );
                }
            }
        }
    }

    fn describeType(self: *Lowerer, t: ir.TypeRef) LowerError![]const u8 {
        var text = std.Io.Writer.Allocating.init(self.allocator);
        t.formatType(&text.writer) catch return error.OutOfMemory;
        return text.written();
    }

    fn acceptsType(expected: ir.TypeRef, actual: ir.TypeRef) bool {
        if (actual == .any or expected == .any) return true;
        if (expected == .optional) return acceptsType(expected.optional.*, if (actual == .optional) actual.optional.* else actual);
        if (expected == .text and (actual == .string_union or actual == .id)) return true;
        if (expected == .id and actual == .text) return true;
        if (std.meta.activeTag(expected) != std.meta.activeTag(actual)) return false;
        return switch (expected) {
            .list => |item| acceptsType(item.*, actual.list.*),
            .model => |name| std.mem.eql(u8, name, actual.model),
            .port => |name| std.mem.eql(u8, name, actual.port),
            .string_union => |variants| blk: {
                for (actual.string_union) |value| {
                    for (variants) |variant| {
                        if (std.mem.eql(u8, value, variant)) break;
                    } else break :blk false;
                }
                break :blk true;
            },
            else => true,
        };
    }

    fn inferCallType(callee: *const ir.Expr, args: []const *const ir.Expr) ir.TypeRef {
        if (callee.kind != .host_ref) return .any;
        const name = callee.kind.host_ref;
        if (std.mem.eql(u8, name, "contains")) return .bool;
        if (std.mem.eql(u8, name, "filter") or std.mem.eql(u8, name, "slice"))
            return if (args.len > 0 and args[0].type_ref == .list) args[0].type_ref else .any;
        for ([_][]const u8{ "len", "min", "max", "floor", "ceil", "sqrt" }) |builtin| {
            if (std.mem.eql(u8, name, builtin)) return .number;
        }
        for ([_][]const u8{ "str", "format", "join", "truncate", "repeat", "upper", "lower" }) |builtin| {
            if (std.mem.eql(u8, name, builtin)) return .text;
        }
        return .any;
    }

    fn validateChoice(self: *Lowerer, label: []const u8, choices: []const []const u8, raw: []const u8, span: Span) LowerError!void {
        for (choices) |choice| {
            if (std.mem.eql(u8, choice, raw)) return;
        }
        var hint = Suggestion{ .input = raw };
        for (choices) |choice| hint.consider(choice);
        try self.diagnostics.addErrorFmt(self.allocator, span, "unknown {s} '{s}', expected one of {s}{s}", .{
            label, raw, try std.mem.join(self.allocator, ", ", choices), try hint.suffix(self.allocator),
        });
    }

    fn validateVariant(self: *Lowerer, t: ir.TypeRef, value: *const ir.Expr) LowerError!void {
        if (t != .string_union or value.kind != .string) return;
        try self.validateChoice("variant", t.string_union, value.kind.string, value.span);
    }

    fn validateValue(self: *Lowerer, action: []const u8, index: ?usize, expected: ir.TypeRef, arg: *const ir.Expr) LowerError!void {
        const actual = arg.type_ref;
        if (expected == .any) return;
        if (arg.kind == .none) {
            if (expected != .optional) try self.diagnostics.addErrorFmt(self.allocator, arg.span, "'{s}' expects {s}, got none", .{ action, try self.describeType(expected) });
            return;
        }
        if (expected == .list and arg.kind == .array) {
            for (arg.kind.array) |item| try self.validateValue(action, index, expected.list.*, item);
            return;
        }
        if (actual == .any) return;
        if (expected == .optional and actual != .optional) return self.validateValue(action, index, expected.optional.*, arg);
        if (expected == .string_union and arg.kind == .string) return self.validateVariant(expected, arg);
        if (acceptsType(expected, actual)) return;
        if (index) |position| {
            try self.diagnostics.addErrorFmt(self.allocator, arg.span, "'{s}' argument {d} expects {s}, got {s}", .{
                action, position + 1, try self.describeType(expected), try self.describeType(actual),
            });
        } else {
            try self.diagnostics.addErrorFmt(self.allocator, arg.span, "'{s}' expects {s}, got {s}", .{
                action, try self.describeType(expected), try self.describeType(actual),
            });
        }
    }

    fn lowerExpr(self: *Lowerer, scope: *Scope, expr: *const ast.Expr) LowerError!*const ir.Expr {
        const node = try self.allocator.create(ir.Expr);
        node.span = expr.span;
        node.type_ref = .any;

        switch (expr.kind) {
            .string => |s| {
                node.type_ref = .text;
                node.kind = .{ .string = s };
            },
            .number => |n| {
                node.type_ref = .number;
                node.kind = .{ .number = n };
            },
            .boolean => |b| {
                node.type_ref = .bool;
                node.kind = .{ .boolean = b };
            },
            .none => node.kind = .none,
            .ident => |name| {
                const resolved = try self.resolveIdent(scope, name, expr.span);
                node.kind = resolved.kind;
                node.type_ref = resolved.type_ref;
            },
            .member => |mem| {
                const obj = try self.lowerExpr(scope, mem.object);
                if (obj.type_ref == .port and obj.kind == .param_ref) {
                    const port_name = obj.type_ref.port;
                    const port_def = self.ports.get(port_name).?;
                    for (port_def.sources) |src| {
                        if (std.mem.eql(u8, src.name, mem.field)) {
                            node.type_ref = src.type_ref;
                            node.kind = .{ .port_source = .{
                                .param = obj.kind.param_ref.name,
                                .source = mem.field,
                            } };
                            return node;
                        }
                    }
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        expr.span,
                        "unknown source '{s}' on port '{s}'",
                        .{ mem.field, port_name },
                    );
                } else if (obj.type_ref == .model) {
                    const model_name = obj.type_ref.model;
                    if (obj.kind == .host_ref and std.mem.eql(u8, obj.kind.host_ref, "editor")) {
                        if (std.mem.eql(u8, mem.field, "buffer")) scope.editor_deps.buffer = true;
                        if (std.mem.eql(u8, mem.field, "cursor")) scope.editor_deps.cursor = true;
                        if (std.mem.eql(u8, mem.field, "diagnostics")) scope.editor_deps.diagnostics = true;
                    }
                    const model_def = self.models.get(model_name).?;
                    var found_type: ?ir.TypeRef = null;
                    for (model_def.fields) |field| {
                        if (std.mem.eql(u8, field.name, mem.field)) {
                            found_type = field.type_ref;
                            break;
                        }
                    }
                    if (found_type) |ft| {
                        node.type_ref = ft;
                    } else {
                        var hint = Suggestion{ .input = mem.field };
                        for (model_def.fields) |field| hint.consider(field.name);
                        try self.diagnostics.addErrorFmt(
                            self.allocator,
                            expr.span,
                            "unknown field '{s}' on model '{s}'{s}",
                            .{ mem.field, model_name, try hint.suffix(self.allocator) },
                        );
                    }
                } else switch (obj.type_ref) {
                    .text, .bool, .number, .id, .string_union => try self.diagnostics.addErrorFmt(
                        self.allocator,
                        expr.span,
                        "cannot read field '{s}' on {s}",
                        .{ mem.field, try self.describeType(obj.type_ref) },
                    ),
                    else => {},
                }
                node.kind = .{ .member = .{
                    .object = obj,
                    .field = mem.field,
                } };
            },
            .index => |idx| {
                const obj = try self.lowerExpr(scope, idx.object);
                if (obj.type_ref == .list) node.type_ref = obj.type_ref.list.*;
                node.kind = .{ .index = .{
                    .object = obj,
                    .key = try self.lowerExpr(scope, idx.key),
                } };
            },
            .unary => |un| {
                node.type_ref = if (un.op == .not) .bool else .number;
                node.kind = .{ .unary = .{
                    .op = switch (un.op) {
                        .not => .not,
                        .negate => .negate,
                    },
                    .operand = try self.lowerExpr(scope, un.operand),
                } };
            },
            .binary => |bin| {
                const op = mapBinaryOp(bin.op);
                node.type_ref = switch (op) {
                    .eq, .neq, .lt, .lte, .gt, .gte, .@"and", .@"or" => .bool,
                    .add, .sub, .mul, .div => .number,
                };
                node.kind = .{ .binary = .{
                    .op = op,
                    .left = try self.lowerExpr(scope, bin.left),
                    .right = try self.lowerExpr(scope, bin.right),
                } };
                if (op == .eq or op == .neq) {
                    const pair = node.kind.binary;
                    try self.validateVariant(pair.left.type_ref, pair.right);
                    try self.validateVariant(pair.right.type_ref, pair.left);
                }
            },
            .conditional => |cond| {
                const then_ir = try self.lowerExpr(scope, cond.then_expr);
                const else_ir = try self.lowerExpr(scope, cond.else_expr);
                if (then_ir.kind == .none or else_ir.kind == .none) {
                    const present = if (then_ir.kind == .none) else_ir else then_ir;
                    if (present.type_ref == .optional or present.type_ref == .any) {
                        node.type_ref = present.type_ref;
                    } else {
                        const inner = try self.allocator.create(ir.TypeRef);
                        inner.* = present.type_ref;
                        node.type_ref = .{ .optional = inner };
                    }
                } else if (then_ir.type_ref != .any and else_ir.type_ref != .any) {
                    if (acceptsType(then_ir.type_ref, else_ir.type_ref)) {
                        node.type_ref = then_ir.type_ref;
                    } else if (acceptsType(else_ir.type_ref, then_ir.type_ref)) {
                        node.type_ref = else_ir.type_ref;
                    } else {
                        try self.validateValue("conditional branch", null, then_ir.type_ref, else_ir);
                    }
                }
                node.kind = .{ .conditional = .{
                    .condition = try self.lowerExpr(scope, cond.condition),
                    .then_expr = then_ir,
                    .else_expr = else_ir,
                } };
            },
            .call => |call| {
                if (call.callee.kind == .member) {
                    const mem = call.callee.kind.member;
                    const obj = try self.lowerExpr(scope, mem.object);
                    if (obj.kind == .host_ref and std.mem.eql(u8, obj.kind.host_ref, "editor")) {
                        if (!scope.allow_host_actions) {
                            try self.diagnostics.addErrorFmt(
                                self.allocator,
                                expr.span,
                                "cannot invoke editor action 'editor.{s}' outside an event handler",
                                .{mem.field},
                            );
                        }
                        const expected_args: ?[]const ir.TypeRef = if (std.mem.eql(u8, mem.field, "jump"))
                            &.{ .number, .number, .number }
                        else if (std.mem.eql(u8, mem.field, "close"))
                            &.{}
                        else if (std.mem.eql(u8, mem.field, "open"))
                            &.{.text}
                        else
                            null;
                        if (expected_args) |types| {
                            const want = types.len;
                            if (call.args.len != want) {
                                try self.diagnostics.addErrorFmt(
                                    self.allocator,
                                    expr.span,
                                    "editor action 'editor.{s}' expects {d} argument(s), found {d}",
                                    .{ mem.field, want, call.args.len },
                                );
                            }
                        } else {
                            try self.diagnostics.addErrorFmt(
                                self.allocator,
                                expr.span,
                                "unknown editor action 'editor.{s}'",
                                .{mem.field},
                            );
                        }
                        var args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                        for (call.args, 0..) |arg, index| {
                            const value = try self.lowerExpr(scope, arg);
                            if (expected_args) |types| {
                                if (index < types.len) try self.validateValue(mem.field, index, types[index], value);
                            }
                            try args.append(self.allocator, value);
                        }
                        node.kind = .{ .editor_action = .{
                            .action = mem.field,
                            .args = try args.toOwnedSlice(self.allocator),
                        } };
                        return node;
                    }
                    if (obj.type_ref == .port and obj.kind == .param_ref) {
                        const port_name = obj.type_ref.port;
                        const port_def = self.ports.get(port_name).?;
                        if (!scope.allow_host_actions) {
                            try self.diagnostics.addErrorFmt(
                                self.allocator,
                                expr.span,
                                "cannot invoke port intent '{s}.{s}' outside an event handler",
                                .{ port_name, mem.field },
                            );
                        }
                        var found_intent: ?ir.PortIntent = null;
                        for (port_def.intents) |intent| {
                            if (std.mem.eql(u8, intent.name, mem.field)) {
                                found_intent = intent;
                                break;
                            }
                        }
                        if (found_intent) |intent| {
                            if (call.args.len != intent.params.len) {
                                try self.diagnostics.addErrorFmt(
                                    self.allocator,
                                    expr.span,
                                    "port intent '{s}.{s}' expects {d} argument(s), found {d}",
                                    .{ port_name, mem.field, intent.params.len, call.args.len },
                                );
                            }
                        } else {
                            try self.diagnostics.addErrorFmt(
                                self.allocator,
                                expr.span,
                                "unknown intent '{s}' on port '{s}'",
                                .{ mem.field, port_name },
                            );
                        }
                        var args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                        for (call.args, 0..) |arg, index| {
                            const value = try self.lowerExpr(scope, arg);
                            if (found_intent) |intent| {
                                if (index < intent.params.len) try self.validateValue(mem.field, index, intent.params[index].type_ref, value);
                            }
                            try args.append(self.allocator, value);
                        }
                        node.kind = .{ .port_intent_call = .{
                            .param = obj.kind.param_ref.name,
                            .port_name = port_name,
                            .intent = mem.field,
                            .args = try args.toOwnedSlice(self.allocator),
                        } };
                        return node;
                    }
                }

                var args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                for (call.args) |arg| {
                    try args.append(self.allocator, try self.lowerExpr(scope, arg));
                }
                const callee = try self.lowerExpr(scope, call.callee);
                node.type_ref = inferCallType(callee, args.items);
                node.kind = .{ .call = .{
                    .callee = callee,
                    .args = try args.toOwnedSlice(self.allocator),
                } };
            },
            .assign => |assign| {
                if (!scope.allow_state_mutation) {
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        expr.span,
                        "cannot mutate state '{s}' outside an event handler",
                        .{assign.target},
                    );
                }
                const value = try self.lowerExpr(scope, assign.value);
                const binding = scope.states.get(assign.target) orelse blk: {
                    try self.diagnostics.addErrorFmt(
                        self.allocator,
                        expr.span,
                        "assignment target '{s}' is not a local state variable",
                        .{assign.target},
                    );
                    break :blk BindingInfo{ .index = 0, .type_ref = .any };
                };
                try self.validateValue(assign.target, null, binding.type_ref, value);
                node.kind = .{ .assign_state = .{
                    .index = binding.index,
                    .name = assign.target,
                    .value = value,
                } };
            },
            .array => |items| {
                var out: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                for (items) |item| {
                    try out.append(self.allocator, try self.lowerExpr(scope, item));
                }
                const item_type = try self.allocator.create(ir.TypeRef);
                item_type.* = if (out.items.len == 0) .any else out.items[0].type_ref;
                for (out.items) |item| {
                    if (item.type_ref == .any or !acceptsType(item_type.*, item.type_ref)) item_type.* = .any;
                }
                node.type_ref = .{ .list = item_type };
                node.kind = .{ .array = try out.toOwnedSlice(self.allocator) };
            },
            .record => |fields| {
                var out: std.ArrayListUnmanaged(ir.RecordField) = .empty;
                for (fields) |field| {
                    try out.append(self.allocator, .{
                        .name = field.name,
                        .value = try self.lowerExpr(scope, field.value),
                        .span = field.span,
                    });
                }
                node.kind = .{ .record = try out.toOwnedSlice(self.allocator) };
            },
        }
        return node;
    }

    fn resolveIdent(
        self: *Lowerer,
        scope: *const Scope,
        name: []const u8,
        span: Span,
    ) LowerError!struct { kind: ir.Expr.Kind, type_ref: ir.TypeRef } {
        var i = scope.loops.items.len;
        while (i > 0) {
            i -= 1;
            const binding = scope.loops.items[i];
            if (std.mem.eql(u8, binding.name, name)) {
                return .{
                    .kind = .{ .loop_ref = .{ .depth = binding.depth, .name = name } },
                    .type_ref = binding.type_ref,
                };
            }
        }
        if (scope.derives.get(name)) |info| {
            return .{ .kind = .{ .derive_ref = .{ .index = info.index, .name = name } }, .type_ref = info.type_ref };
        }
        if (scope.states.get(name)) |info| {
            return .{ .kind = .{ .state_ref = .{ .index = info.index, .name = name } }, .type_ref = info.type_ref };
        }
        if (scope.params.get(name)) |info| {
            return .{
                .kind = .{ .param_ref = .{ .index = info.index, .name = name } },
                .type_ref = info.type_ref,
            };
        }
        if (scope.input_value_text and std.mem.eql(u8, name, "value")) {
            return .{ .kind = .{ .host_ref = "value" }, .type_ref = .text };
        }
        if (std.mem.eql(u8, name, "editor")) {
            return .{ .kind = .{ .host_ref = "editor" }, .type_ref = .{ .model = "Editor" } };
        }
        if (builtins.has(name) or scope.allow_host_actions) {
            return .{ .kind = .{ .host_ref = name }, .type_ref = .any };
        }
        try self.diagnostics.addErrorFmt(self.allocator, span, "unknown identifier '{s}'", .{name});
        return .{ .kind = .{ .host_ref = name }, .type_ref = .any };
    }
};

fn mapBinaryOp(op: ast.BinaryOp) ir.BinaryOp {
    return switch (op) {
        .add => .add,
        .sub => .sub,
        .mul => .mul,
        .div => .div,
        .eq => .eq,
        .neq => .neq,
        .lt => .lt,
        .lte => .lte,
        .gt => .gt,
        .gte => .gte,
        .@"and" => .@"and",
        .@"or" => .@"or",
    };
}

fn collectExprIdents(allocator: std.mem.Allocator, expr: *const ast.Expr, out: *std.ArrayListUnmanaged([]const u8)) !void {
    switch (expr.kind) {
        .ident => |name| try out.append(allocator, name),
        .member => |m| try collectExprIdents(allocator, m.object, out),
        .index => |i| {
            try collectExprIdents(allocator, i.object, out);
            try collectExprIdents(allocator, i.key, out);
        },
        .unary => |u| try collectExprIdents(allocator, u.operand, out),
        .binary => |b| {
            try collectExprIdents(allocator, b.left, out);
            try collectExprIdents(allocator, b.right, out);
        },
        .conditional => |c| {
            try collectExprIdents(allocator, c.condition, out);
            try collectExprIdents(allocator, c.then_expr, out);
            try collectExprIdents(allocator, c.else_expr, out);
        },
        .call => |c| {
            try collectExprIdents(allocator, c.callee, out);
            for (c.args) |arg| try collectExprIdents(allocator, arg, out);
        },
        .assign => |a| try collectExprIdents(allocator, a.value, out),
        .array => |items| {
            for (items) |item| try collectExprIdents(allocator, item, out);
        },
        .record => |fields| {
            for (fields) |field| try collectExprIdents(allocator, field.value, out);
        },
        .string, .number, .boolean, .none => {},
    }
}

test "Lowerer rejects cyclic derives and unknown defs references" {
    const parser_mod = @import("parser.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var diags: DiagnosticList = .{};
    const src =
        \\component Broken(x: Number) {
        \\  derive a = b + 1
        \\  derive b = a + 1
        \\  <rect style="#missing" />
        \\}
    ;

    var parser = parser_mod.Parser.init(arena.allocator(), src, &diags);
    const parsed = try parser.parseModuleLeaky();
    var lowerer = Lowerer.init(arena.allocator(), &diags);
    try std.testing.expectError(error.SemanticError, lowerer.lowerModuleLeaky(parsed));
    try std.testing.expect(diags.items.items.len >= 2);
}

test "Lowerer diagnoses invalid field types, scalar members, arguments and closed variants" {
    const parser_mod = @import("parser.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags: DiagnosticList = .{};
    const src =
        \\model Card {
        \\  labels: List<Txet>
        \\  title: Text
        \\  kind: "permission" | "elicitation"
        \\}
        \\port Ask {
        \\  in card: Card
        \\  out choose(label: Text)
        \\}
        \\view Probe(ask: Ask) {
        \\  <svg>
        \\    <text on:activate={ask.choose(false)}>{ask.card.title.typo}</text>
        \\    <text on:activate={editor.open(42)}>{ask.card.kind == "permisson" ? "yes" : "no"}</text>
        \\  </svg>
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), src, &diags);
    const parsed = try parser.parseModuleLeaky();
    var lowerer = Lowerer.init(arena.allocator(), &diags);
    try std.testing.expectError(error.SemanticError, lowerer.lowerModuleLeaky(parsed));
    const expected = [_][]const u8{
        "unknown type 'Txet'",
        "'choose' argument 1 expects Text, got Bool",
        "cannot read field 'typo' on Text",
        "'open' argument 1 expects Text, got Number",
        "unknown variant 'permisson'",
    };
    try std.testing.expectEqual(expected.len, diags.items.items.len);
    for (expected) |message| {
        for (diags.items.items) |diag| {
            if (std.mem.startsWith(u8, diag.message, message)) break;
        } else return error.TestUnexpectedResult;
    }
}

test "Lowerer catches unknown model fields and bad port intents at compile time" {
    const parser_mod = @import("parser.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var diags: DiagnosticList = .{};
    const src =
        \\model Call {
        \\  id: Id
        \\  status: "pending" | "failed"
        \\}
        \\model Thread {
        \\  id: Id
        \\  tools: List<Call>
        \\}
        \\port AgentSession {
        \\  in thread: Thread
        \\  out cancel(id: Id)
        \\}
        \\view Bad(session: AgentSession) {
        \\  <g>
        \\    for call in session.thread.tools key call.id {
        \\      <text on:activate={session.cancel()}>{call.stats}</text>
        \\    }
        \\  </g>
        \\}
    ;

    var parser = parser_mod.Parser.init(arena.allocator(), src, &diags);
    const parsed = try parser.parseModuleLeaky();
    var lowerer = Lowerer.init(arena.allocator(), &diags);
    try std.testing.expectError(error.SemanticError, lowerer.lowerModuleLeaky(parsed));
    try std.testing.expectEqual(@as(usize, 2), diags.items.items.len);
}
