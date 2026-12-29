const store_pass = @import("lower_store.zig");
const expr_pass = @import("lower_expr.zig");
const svg_pass = @import("lower_svg.zig");
const stmt_pass = @import("lower_stmt.zig");
const test_pass = @import("lower_test.zig");
const std = @import("std");
const span_mod = @import("span.zig");
const diag_mod = @import("diagnostic.zig");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const effects = @import("optimizer.zig");

pub const Span = span_mod.Span;
pub const TypeId = types_mod.TypeId;

pub const LowerError = error{
    SourceTooLarge,
    TypeError,
    OutOfMemory,
};

pub fn lower(gpa: std.mem.Allocator, filename: []const u8, source: []const u8, program: ast.Program, diags: *diag_mod.Bag) LowerError!ir.CompiledIr {
    return lowerOptions(gpa, filename, source, program, diags, false);
}

pub fn lowerOptions(
    gpa: std.mem.Allocator,
    filename: []const u8,
    source: []const u8,
    program: ast.Program,
    diags: *diag_mod.Bag,
    include_tests: bool,
) LowerError!ir.CompiledIr {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var type_table = try types_mod.TypeTable.init(a);
    var ctx = LowerCtx{
        .gpa = gpa,
        .arena = a,
        .filename = filename,
        .lines = try span_mod.LineIndex.init(a, source),
        .diags = diags,
        .types = &type_table,
        .include_tests = include_tests,
    };
    const mod = try ctx.lowerProgram(filename, program);
    if (diags.hasErrors()) return error.TypeError;
    return .{ .arena = arena, .module = mod };
}

const StructMeta = struct {
    idx: u32,
    type_id: TypeId,
    decl: ast.StructDecl,
};

const EnumMeta = struct {
    idx: u32,
    type_id: TypeId,
    decl: ast.EnumDecl,
};

const FnMeta = struct {
    func_id: u32,
    type_id: TypeId,
    params: []const TypeId,
    ret: types_mod.ReturnKind,
    decl: ast.FnDecl,
    is_exported: bool,
};

const ConstMeta = struct {
    name: []const u8,
    ty: TypeId,
    decl: ast.ConstDecl,
    is_exported: bool,
    span: Span,
};

const ExternFnMeta = struct {
    direct: ?ir.Binding = null,
    binding: ?u8 = null,
    extern_id: u32,
    fn_idx: u32,
    checked: bool,
    params: []const TypeId,
    ret: types_mod.ReturnKind,
};

const ExternEventMeta = struct {
    extern_id: u32,
    event_idx: u32,
};

const StoreStateMeta = struct {
    name: []const u8,
    ty: TypeId,
    span: Span,
    init: *ast.Expr,
};

const StoreDeriveMeta = struct {
    name: []const u8,
    ty: TypeId,
    has_ann: bool,
    span: Span,
    value: *ast.Expr,
    func_id: u32,
};

pub const StoreActionMeta = struct {
    name: []const u8,
    func_id: u32,
    params: []const TypeId,
    ret: types_mod.ReturnKind,
    decl: ast.FnDecl,
};

const StoreHandlerMeta = struct {
    func_id: u32,
    triggers: []const ast.OnTrigger,
    body: ast.Block,
    span: Span,
};

const ViewStateMeta = struct {
    name: []const u8,
    ty: TypeId,
    span: Span,
    init: *ast.Expr,
};

const ViewDeriveMeta = struct {
    name: []const u8,
    ty: TypeId,
    has_ann: bool,
    span: Span,
    value: *ast.Expr,
};

pub const ViewMeta = struct {
    id: u32,
    name: []const u8,
    host_kind: ast.HostKind,
    is_exported: bool,
    decl: ast.ViewDecl,
    param_types: []const TypeId,
    states: std.ArrayListUnmanaged(ViewStateMeta) = .empty,
    derives: std.ArrayListUnmanaged(ViewDeriveMeta) = .empty,
    render_func_id: u32,

    pub fn findState(self: *const ViewMeta, name: []const u8) ?*const ViewStateMeta {
        for (self.states.items) |*s| if (std.mem.eql(u8, s.name, name)) return s;
        return null;
    }

    pub fn findParam(self: *const ViewMeta, name: []const u8) ?struct { idx: usize, ty: TypeId } {
        for (self.decl.params, 0..) |p, i| {
            if (std.mem.eql(u8, p.name, name)) return .{ .idx = i, .ty = self.param_types[i] };
        }
        return null;
    }
};

pub const StoreMeta = struct {
    id: u32,
    name: []const u8,
    is_exported: bool,
    states: std.ArrayListUnmanaged(StoreStateMeta) = .empty,
    derives: std.ArrayListUnmanaged(StoreDeriveMeta) = .empty,
    actions: std.ArrayListUnmanaged(StoreActionMeta) = .empty,
    handlers: std.ArrayListUnmanaged(StoreHandlerMeta) = .empty,

    pub fn findState(self: *const StoreMeta, name: []const u8) ?*const StoreStateMeta {
        for (self.states.items) |*s| if (std.mem.eql(u8, s.name, name)) return s;
        return null;
    }

    pub fn findDerive(self: *const StoreMeta, name: []const u8) ?*const StoreDeriveMeta {
        for (self.derives.items) |*d| if (std.mem.eql(u8, d.name, name)) return d;
        return null;
    }

    pub fn findDeriveIdx(self: *const StoreMeta, name: []const u8) ?usize {
        for (self.derives.items, 0..) |d, i| if (std.mem.eql(u8, d.name, name)) return i;
        return null;
    }

    pub fn findAction(self: *const StoreMeta, name: []const u8) ?*const StoreActionMeta {
        for (self.actions.items) |*a| if (std.mem.eql(u8, a.name, name)) return a;
        return null;
    }
};

pub const ErrPair = struct {
    val_local: u32,
    err_local: u32,
    narrowed_ty: TypeId,
};

const VarEntry = struct {
    name: []const u8,
    local_id: u32,
    ty: TypeId,
    is_const: bool,
};

const Scope = struct {
    vars: std.ArrayListUnmanaged(VarEntry) = .empty,
    defers: std.ArrayListUnmanaged(*const ast.Stmt) = .empty,
    err_pairs: std.ArrayListUnmanaged(ErrPair) = .empty,
    is_loop: bool = false,
    first_local_id: u32 = 0,
};

pub const FnBuild = struct {
    id: u32,
    name: []const u8,
    line: u32,
    end_line: u32,
    param_count: u8,
    ret: types_mod.ReturnKind,
    is_top_level: bool,
    uses_module: bool = false,
    in_defer: bool = false,
    in_struct_default: bool = false,
    locals: std.ArrayListUnmanaged(ir.LocalInfo) = .empty,
    upvalues: std.ArrayListUnmanaged(ir.UpvalueInfo) = .empty,
    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    parent: ?*FnBuild = null,

    pub fn allocLocal(self: *FnBuild, a: std.mem.Allocator, name: []const u8, is_const: bool) !u32 {
        const id: u32 = @intCast(self.locals.items.len);
        try self.locals.append(a, .{
            .id = id,
            .name = name,
            .is_const = is_const,
            .is_captured = false,
        });
        return id;
    }

    pub fn currentScope(self: *FnBuild) *Scope {
        return &self.scopes.items[self.scopes.items.len - 1];
    }

    pub fn pushScope(self: *FnBuild, a: std.mem.Allocator, is_loop: bool) !void {
        try self.scopes.append(a, .{
            .is_loop = is_loop,
            .first_local_id = @intCast(self.locals.items.len),
        });
    }

    pub fn popScope(self: *FnBuild) Scope {
        return self.scopes.pop().?;
    }

    pub fn lookupLocal(self: *const FnBuild, name: []const u8) ?VarEntry {
        var si: usize = self.scopes.items.len;
        while (si > 0) {
            si -= 1;
            const sc = &self.scopes.items[si];
            var vi: usize = sc.vars.items.len;
            while (vi > 0) {
                vi -= 1;
                if (std.mem.eql(u8, sc.vars.items[vi].name, name)) {
                    return sc.vars.items[vi];
                }
            }
        }
        return null;
    }

    pub fn hasLocalInCurrentScope(self: *const FnBuild, name: []const u8) bool {
        const sc = &self.scopes.items[self.scopes.items.len - 1];
        for (sc.vars.items) |v| {
            if (std.mem.eql(u8, v.name, name)) return true;
        }
        return false;
    }

    pub fn markCaptured(self: *FnBuild, local_id: u32) void {
        self.locals.items[local_id].is_captured = true;
    }

    pub fn findOrAddUpval(
        self: *FnBuild,
        a: std.mem.Allocator,
        is_local: bool,
        index: u32,
        is_immutable: bool,
        name: []const u8,
    ) !u32 {
        for (self.upvalues.items, 0..) |uv, i| {
            if (uv.is_local == is_local and uv.index == index) return @intCast(i);
        }
        const idx: u32 = @intCast(self.upvalues.items.len);
        try self.upvalues.append(a, .{
            .is_local = is_local,
            .index = index,
            .is_immutable = is_immutable,
            .name = name,
        });
        return idx;
    }
};

pub const ResolvedIdent = union(enum) {
    local: struct { id: u32, ty: TypeId, is_const: bool },
    upval: struct { idx: u32, ty: TypeId, is_const: bool },
    store_state: struct { store_name: []const u8, field: []const u8, ty: TypeId },
    store_derive: struct { store_name: []const u8, field: []const u8, ty: TypeId },
    view_state: struct { field: []const u8, ty: TypeId },
    view_prop: struct { field: []const u8, ty: TypeId },
    module_const: struct { name: []const u8, ty: TypeId },
    module_fn: struct { name: []const u8, meta: *const FnMeta },
};

const DefaultFieldKey = struct {
    struct_idx: u32,
    field_idx: u32,
};

pub const MethodKey = struct {
    receiver_ty: TypeId,
    name: []const u8,
};

const MethodKeyContext = struct {
    pub fn hash(_: MethodKeyContext, k: MethodKey) u64 {
        var h = std.hash.Wyhash.init(0);
        h.update(std.mem.asBytes(&k.receiver_ty));
        h.update(k.name);
        return h.final();
    }

    pub fn eql(_: MethodKeyContext, a: MethodKey, b: MethodKey) bool {
        return a.receiver_ty == b.receiver_ty and std.mem.eql(u8, a.name, b.name);
    }
};

pub const ExternMethodMeta = struct {
    symbol: []const u8,
    params: []const TypeId,
    ret: types_mod.ReturnKind,
};

pub const LowerCtx = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    filename: []const u8 = "",
    lines: span_mod.LineIndex,
    diags: *diag_mod.Bag,
    types: *types_mod.TypeTable,
    dev_checks: bool = true,
    include_tests: bool = false,

    struct_map: std.StringHashMapUnmanaged(StructMeta) = .empty,
    enum_map: std.StringHashMapUnmanaged(EnumMeta) = .empty,
    opaque_map: std.StringHashMapUnmanaged(TypeId) = .empty,
    fn_map: std.StringHashMapUnmanaged(FnMeta) = .empty,
    method_map: std.HashMapUnmanaged(MethodKey, []const u8, MethodKeyContext, 80) = .empty,
    extern_fn_map: std.StringHashMapUnmanaged(ExternFnMeta) = .empty,
    extern_method_map: std.HashMapUnmanaged(MethodKey, ExternMethodMeta, MethodKeyContext, 80) = .empty,
    extern_event_map: std.StringHashMapUnmanaged(ExternEventMeta) = .empty,
    store_map: std.StringHashMapUnmanaged(StoreMeta) = .empty,
    view_map: std.StringHashMapUnmanaged(ViewMeta) = .empty,
    const_map: std.StringHashMapUnmanaged(ConstMeta) = .empty,
    struct_order: std.ArrayListUnmanaged([]const u8) = .empty,
    default_field_stack: std.ArrayListUnmanaged(DefaultFieldKey) = .empty,
    fn_order: std.ArrayListUnmanaged([]const u8) = .empty,
    const_order: std.ArrayListUnmanaged([]const u8) = .empty,
    store_order: std.ArrayListUnmanaged([]const u8) = .empty,
    view_order: std.ArrayListUnmanaged([]const u8) = .empty,

    // Built-in editor types
    ty_buffer_id: TypeId = 0,
    ty_editor_buffer: TypeId = 0,
    ty_editor_cursor: TypeId = 0,
    ty_editor_diag_list: TypeId = 0,
    ty_svg_node: TypeId = 0,

    externs: std.ArrayListUnmanaged(ir.ExternModule) = .empty,
    bindings: std.ArrayListUnmanaged(ir.Binding) = .empty,
    stores_ir: std.ArrayListUnmanaged(ir.StoreInfo) = .empty,
    views_ir: std.ArrayListUnmanaged(ir.ViewInfo) = .empty,
    functions: std.ArrayListUnmanaged(ir.Function) = .empty,
    next_func_id: u32 = 0,
    cur_fn: ?*FnBuild = null,
    cur_store: ?*const StoreMeta = null,
    cur_view: ?*const ViewMeta = null,
    in_derive: bool = false,
    allow_view_mutation: bool = false,
    cur_derive_deps: ?*std.ArrayListUnmanaged(usize) = null,
    cur_view_store_deps: ?*std.ArrayListUnmanaged(ir.StoreDependency) = null,
    cur_view_editor_deps: ?*ir.EditorDeps = null,
    cur_view_has_input: bool = false,

    pub fn lineOf(self: *const LowerCtx, sp: Span) u32 {
        return self.lines.locate(sp.start).line;
    }

    pub fn endLineOf(self: *const LowerCtx, sp: Span) u32 {
        return self.lines.locate(sp.end).line;
    }

    pub fn fail(self: *LowerCtx, sp: Span, msg: []const u8) LowerError {
        try self.diags.addError(self.gpa, sp, msg);
        return error.TypeError;
    }

    pub fn failFmt(self: *LowerCtx, sp: Span, comptime fmt: []const u8, args: anytype) LowerError {
        try self.diags.addErrorFmt(self.gpa, sp, fmt, args);
        return error.TypeError;
    }

    fn registerBuiltinEditorTypes(self: *LowerCtx) LowerError!void {
        // opaque BufferId
        const bidx: u32 = @intCast(self.types.opaques.items.len);
        try self.types.opaques.append(self.arena, .{ .name = "BufferId" });
        self.ty_buffer_id = try self.types.intern(self.arena, .{ .opaque_ty = bidx });
        try self.opaque_map.put(self.arena, "BufferId", self.ty_buffer_id);

        // EditorBuffer
        const eb_idx: u32 = @intCast(self.types.structs.items.len);
        try self.types.structs.append(self.arena, .{
            .name = "EditorBuffer",
            .fields = try self.arena.dupe(types_mod.StructFieldDef, &.{
                .{ .name = "id", .ty = self.ty_buffer_id, .has_default = false },
                .{ .name = "name", .ty = types_mod.ty_text, .has_default = false },
                .{ .name = "path", .ty = types_mod.ty_text, .has_default = false },
                .{ .name = "modified", .ty = types_mod.ty_bool, .has_default = false },
                .{ .name = "filetype", .ty = types_mod.ty_text, .has_default = false },
            }),
        });
        self.ty_editor_buffer = try self.types.intern(self.arena, .{ .struct_ty = eb_idx });
        try self.struct_map.put(self.arena, "EditorBuffer", .{ .idx = eb_idx, .type_id = self.ty_editor_buffer, .decl = .{ .name = "EditorBuffer", .fields = &.{} } });

        // EditorCursor
        const ec_idx: u32 = @intCast(self.types.structs.items.len);
        try self.types.structs.append(self.arena, .{
            .name = "EditorCursor",
            .fields = try self.arena.dupe(types_mod.StructFieldDef, &.{
                .{ .name = "line", .ty = types_mod.ty_number, .has_default = false },
                .{ .name = "col", .ty = types_mod.ty_number, .has_default = false },
            }),
        });
        self.ty_editor_cursor = try self.types.intern(self.arena, .{ .struct_ty = ec_idx });
        try self.struct_map.put(self.arena, "EditorCursor", .{ .idx = ec_idx, .type_id = self.ty_editor_cursor, .decl = .{ .name = "EditorCursor", .fields = &.{} } });

        // EditorDiagnostic
        const ed_idx: u32 = @intCast(self.types.structs.items.len);
        try self.types.structs.append(self.arena, .{
            .name = "EditorDiagnostic",
            .fields = try self.arena.dupe(types_mod.StructFieldDef, &.{
                .{ .name = "buffer", .ty = self.ty_buffer_id, .has_default = false },
                .{ .name = "line", .ty = types_mod.ty_number, .has_default = false },
                .{ .name = "col", .ty = types_mod.ty_number, .has_default = false },
                .{ .name = "severity", .ty = types_mod.ty_number, .has_default = false },
                .{ .name = "message", .ty = types_mod.ty_text, .has_default = false },
            }),
        });
        const ty_ed = try self.types.intern(self.arena, .{ .struct_ty = ed_idx });
        try self.struct_map.put(self.arena, "EditorDiagnostic", .{ .idx = ed_idx, .type_id = ty_ed, .decl = .{ .name = "EditorDiagnostic", .fields = &.{} } });
        self.ty_editor_diag_list = try self.types.makeList(self.arena, ty_ed);

        // Built-in opaque type for SVG nodes & JSX children slots
        const svg_idx: u32 = @intCast(self.types.opaques.items.len);
        try self.types.opaques.append(self.arena, .{ .name = "Children" });
        self.ty_svg_node = try self.types.intern(self.arena, .{ .opaque_ty = svg_idx });
        try self.opaque_map.put(self.arena, "Children", self.ty_svg_node);
    }

    fn lowerProgram(self: *LowerCtx, filename: []const u8, program: ast.Program) LowerError!ir.Module {
        try self.registerBuiltinEditorTypes();

        // Pass 1: register nominal type names (structs, enums, extern opaques)
        for (program.decls) |d| {
            switch (d.kind) {
                .struct_decl => |sd| {
                    if (self.struct_map.contains(sd.name) or self.enum_map.contains(sd.name) or self.opaque_map.contains(sd.name)) {
                        return self.failFmt(d.span, "duplicate type '{s}'", .{sd.name});
                    }
                    const idx: u32 = @intCast(self.types.structs.items.len);
                    try self.types.structs.append(self.arena, .{ .name = sd.name, .fields = &.{} });
                    const tid = try self.types.intern(self.arena, .{ .struct_ty = idx });
                    try self.struct_map.put(self.arena, sd.name, .{ .idx = idx, .type_id = tid, .decl = sd });
                    try self.struct_order.append(self.arena, sd.name);
                },
                .enum_decl => |ed| {
                    if (self.struct_map.contains(ed.name) or self.enum_map.contains(ed.name) or self.opaque_map.contains(ed.name)) {
                        return self.failFmt(d.span, "duplicate type '{s}'", .{ed.name});
                    }
                    const idx: u32 = @intCast(self.types.enums.items.len);
                    try self.types.enums.append(self.arena, .{
                        .name = ed.name,
                        .backing = .none,
                        .is_tagged = false,
                        .variants = &.{},
                    });
                    const tid = try self.types.intern(self.arena, .{ .enum_ty = idx });
                    try self.enum_map.put(self.arena, ed.name, .{ .idx = idx, .type_id = tid, .decl = ed });
                },
                .extern_decl => |ex| {
                    for (ex.members) |m| {
                        switch (m.kind) {
                            .opaque_type => |oname| {
                                if (self.struct_map.contains(oname) or self.enum_map.contains(oname) or self.opaque_map.contains(oname)) {
                                    return self.failFmt(m.span, "duplicate type '{s}'", .{oname});
                                }
                                const oidx: u32 = @intCast(self.types.opaques.items.len);
                                try self.types.opaques.append(self.arena, .{ .name = oname });
                                const tid = try self.types.intern(self.arena, .{ .opaque_ty = oidx });
                                try self.opaque_map.put(self.arena, oname, tid);
                            },
                            else => {},
                        }
                    }
                },
                else => {},
            }
        }

        // Pass 2: resolve user-declared struct fields & enum variants
        var sit = self.struct_map.valueIterator();
        while (sit.next()) |sm| {
            if (sm.decl.fields.len == 0 and self.types.structs.items[sm.idx].fields.len > 0) continue;
            var fields: std.ArrayListUnmanaged(types_mod.StructFieldDef) = .empty;
            for (sm.decl.fields) |f| {
                for (fields.items) |prev| {
                    if (std.mem.eql(u8, prev.name, f.name)) {
                        return self.failFmt(f.span, "duplicate field '{s}' in struct '{s}'", .{ f.name, sm.decl.name });
                    }
                }
                const ft = try self.resolveType(f.type_expr);
                try fields.append(self.arena, .{
                    .name = f.name,
                    .ty = ft,
                    .has_default = f.default != null,
                });
            }
            self.types.structs.items[sm.idx].fields = try fields.toOwnedSlice(self.arena);
        }

        var eit = self.enum_map.valueIterator();
        while (eit.next()) |em| {
            const backing: types_mod.EnumBacking = switch (em.decl.backing) {
                .none => .none,
                .text => .text,
                .number => .number,
            };
            var is_tagged = false;
            for (em.decl.variants) |v| {
                if (v.params.len > 0) is_tagged = true;
            }
            if (is_tagged and backing != .none) {
                return self.failFmt(em.decl.variants[0].span, "tagged enum '{s}' cannot specify a backing type", .{em.decl.name});
            }
            var variants: std.ArrayListUnmanaged(types_mod.VariantDef) = .empty;
            for (em.decl.variants, 0..) |v, vi| {
                var vfields: std.ArrayListUnmanaged(types_mod.VariantField) = .empty;
                for (v.params) |p| {
                    try vfields.append(self.arena, .{
                        .name = p.name,
                        .ty = try self.resolveType(p.type_expr),
                    });
                }
                var text_val: ?[]const u8 = null;
                var num_val: ?f64 = null;
                if (backing == .text) {
                    if (v.explicit_value) |ev| {
                        switch (ev.kind) {
                            .string => |s| text_val = s,
                            else => return self.fail(ev.span, "Text enum variant value must be a string literal"),
                        }
                    } else {
                        text_val = v.name;
                    }
                } else if (backing == .number) {
                    if (v.explicit_value) |ev| {
                        switch (ev.kind) {
                            .number => |n| num_val = n,
                            else => return self.fail(ev.span, "Number enum variant value must be a number literal"),
                        }
                    } else {
                        num_val = @floatFromInt(vi);
                    }
                }
                try variants.append(self.arena, .{
                    .name = v.name,
                    .tag = @intCast(vi),
                    .text_val = text_val,
                    .num_val = num_val,
                    .fields = try vfields.toOwnedSlice(self.arena),
                });
            }
            self.types.enums.items[em.idx] = .{
                .name = em.decl.name,
                .backing = backing,
                .is_tagged = is_tagged,
                .variants = try variants.toOwnedSlice(self.arena),
            };
        }

        // Pass 3: register top-level functions & constants
        for (program.decls) |d| {
            switch (d.kind) {
                .fn_decl => |fd| {
                    var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                    for (fd.params) |p| {
                        try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                    }
                    const params_slice = try ptypes.toOwnedSlice(self.arena);
                    const ret = try self.resolveReturnSig(fd.ret);
                    const fn_tid = try self.types.intern(self.arena, .{ .fn_ty = .{
                        .params = params_slice,
                        .ret = ret,
                    } });
                    const fid = self.next_func_id;
                    self.next_func_id += 1;

                    var symbol_name = fd.name;
                    if (fd.receiver) |recv_name| {
                        const recv_ty = self.resolveReceiverType(recv_name) orelse {
                            return self.failFmt(d.span, "method receiver '{s}' must be a struct or opaque type", .{recv_name});
                        };
                        if (params_slice.len == 0 or params_slice[0] != recv_ty) {
                            return self.failFmt(d.span, "first parameter of method '{s}.{s}' must have type '{s}'", .{ recv_name, fd.name, recv_name });
                        }
                        if (self.types.get(recv_ty) == .struct_ty) {
                            const sdef = &self.types.structs.items[self.types.get(recv_ty).struct_ty];
                            if (sdef.findField(fd.name) != null) {
                                return self.failFmt(d.span, "method '{s}.{s}' conflicts with struct field", .{ recv_name, fd.name });
                            }
                        }
                        const mkey = MethodKey{ .receiver_ty = recv_ty, .name = fd.name };
                        if (self.method_map.contains(mkey) or self.extern_method_map.contains(mkey)) {
                            return self.failFmt(d.span, "duplicate method '{s}.{s}'", .{ recv_name, fd.name });
                        }
                        symbol_name = try std.fmt.allocPrint(self.arena, "{s}${s}", .{ recv_name, fd.name });
                        try self.method_map.put(self.arena, mkey, symbol_name);
                    } else if (self.fn_map.contains(fd.name) or self.const_map.contains(fd.name)) {
                        return self.failFmt(d.span, "duplicate top-level symbol '{s}'", .{fd.name});
                    }
                    try self.fn_map.put(self.arena, symbol_name, .{
                        .func_id = fid,
                        .type_id = fn_tid,
                        .params = params_slice,
                        .ret = ret,
                        .decl = fd,
                        .is_exported = d.is_exported,
                    });
                    try self.fn_order.append(self.arena, symbol_name);
                },
                .const_decl => |cd| {
                    if (self.fn_map.contains(cd.name) or self.const_map.contains(cd.name)) {
                        return self.failFmt(d.span, "duplicate top-level symbol '{s}'", .{cd.name});
                    }
                    const ann_ty: TypeId = if (cd.type_ann) |ta|
                        try self.resolveType(ta)
                    else
                        types_mod.ty_void;
                    try self.const_map.put(self.arena, cd.name, .{
                        .name = cd.name,
                        .ty = ann_ty,
                        .decl = cd,
                        .is_exported = d.is_exported,
                        .span = d.span,
                    });
                    try self.const_order.append(self.arena, cd.name);
                },
                .extern_decl => |ex| {
                    const ext_id: u32 = @intCast(self.externs.items.len);
                    const is_direct_global = ex.kind == .lua and isDirectGlobal(ex.target);
                    if (is_direct_global) {
                        var parts = std.mem.splitScalar(u8, ex.target, '.');
                        while (parts.next()) |part| {
                            if (part.len == 0) return self.fail(d.span, "empty component in direct extern path");
                        }
                    }
                    var efns: std.ArrayListUnmanaged(ir.ExternFn) = .empty;
                    var eevs: std.ArrayListUnmanaged(ir.ExternEvent) = .empty;
                    for (ex.members) |m| {
                        switch (m.kind) {
                            .opaque_type => {},
                            .fn_decl => |fd| {
                                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                                for (fd.params) |p| {
                                    try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                                }
                                const pslice = try ptypes.toOwnedSlice(self.arena);
                                const ret = try self.resolveReturnSig(fd.ret);
                                if (fd.receiver) |recv_name| {
                                    const recv_ty = self.resolveReceiverType(recv_name) orelse {
                                        return self.failFmt(m.span, "extern method receiver '{s}' must be a struct or opaque type", .{recv_name});
                                    };
                                    if (pslice.len == 0 or pslice[0] != recv_ty) {
                                        return self.failFmt(m.span, "first parameter of extern method '{s}.{s}' must have type '{s}'", .{ recv_name, fd.name, recv_name });
                                    }
                                    const mkey = MethodKey{ .receiver_ty = recv_ty, .name = fd.name };
                                    if (self.extern_method_map.contains(mkey) or self.method_map.contains(mkey)) {
                                        return self.failFmt(m.span, "duplicate method '{s}.{s}'", .{ recv_name, fd.name });
                                    }
                                    try self.extern_method_map.put(self.arena, mkey, .{
                                        .symbol = fd.symbol orelse fd.name,
                                        .params = pslice,
                                        .ret = ret,
                                    });
                                    continue;
                                }
                                if (self.fn_map.contains(fd.name) or self.extern_fn_map.contains(fd.name)) {
                                    return self.failFmt(m.span, "duplicate function '{s}'", .{fd.name});
                                }
                                const fn_idx: u32 = @intCast(efns.items.len);
                                const direct = is_direct_global and !ex.checked and ret != .fallible;
                                try efns.append(self.arena, .{
                                    .direct = direct,
                                    .name = fd.name,
                                    .symbol = fd.symbol orelse fd.name,
                                    .param_types = pslice,
                                    .ret_kind = switch (ret) {
                                        .void_ret => .void_ret,
                                        .single => .single,
                                        .fallible => |v| if (v != null) .fallible_val else .fallible_err_only,
                                    },
                                    .ret_val_ty = switch (ret) {
                                        .void_ret => null,
                                        .single => |t| t,
                                        .fallible => |v| v,
                                    },
                                });
                                try self.extern_fn_map.put(self.arena, fd.name, .{
                                    .direct = if (direct) .{ .target = ex.target, .symbol = fd.symbol orelse fd.name } else null,
                                    .extern_id = ext_id,
                                    .fn_idx = fn_idx,
                                    .checked = ex.checked or self.dev_checks,
                                    .params = pslice,
                                    .ret = ret,
                                });
                            },
                            .event_decl => |ev| {
                                if (self.extern_event_map.contains(ev.name)) {
                                    return self.failFmt(m.span, "duplicate extern event '{s}'", .{ev.name});
                                }
                                var sub_args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                                for (ev.subscribe.args) |sa| {
                                    try sub_args.append(self.arena, try self.lowerExpr(sa, null));
                                }
                                const ev_idx: u32 = @intCast(eevs.items.len);
                                try eevs.append(self.arena, .{
                                    .name = ev.name,
                                    .subscribe_fn = ev.subscribe.func_name,
                                    .subscribe_args = try sub_args.toOwnedSlice(self.arena),
                                });
                                try self.extern_event_map.put(self.arena, ev.name, .{
                                    .extern_id = ext_id,
                                    .event_idx = ev_idx,
                                });
                            },
                        }
                    }
                    try self.externs.append(self.arena, .{
                        .id = ext_id,
                        .checked = ex.checked or self.dev_checks,
                        .kind = switch (ex.kind) {
                            .lua => .lua,
                            .c_ffi => .c_ffi,
                        },
                        .target = ex.target,
                        .functions = try efns.toOwnedSlice(self.arena),
                        .events = try eevs.toOwnedSlice(self.arena),
                    });
                },
                .store_decl => |sd| {
                    if (self.store_map.contains(sd.name)) {
                        return self.failFmt(d.span, "duplicate store '{s}'", .{sd.name});
                    }
                    var sm = StoreMeta{
                        .id = @intCast(self.store_order.items.len),
                        .name = sd.name,
                        .is_exported = d.is_exported,
                    };
                    var seen_members: std.StringHashMapUnmanaged(void) = .empty;
                    for (sd.members) |m| {
                        switch (m.kind) {
                            .state_decl => |st| {
                                if (isReservedStoreMember(st.name)) {
                                    return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{st.name});
                                }
                                if (seen_members.contains(st.name)) {
                                    return self.failFmt(m.span, "duplicate store member '{s}'", .{st.name});
                                }
                                try seen_members.put(self.arena, st.name, {});
                                const sty = try self.resolveType(st.type_expr);
                                try sm.states.append(self.arena, .{
                                    .name = st.name,
                                    .ty = sty,
                                    .span = m.span,
                                    .init = st.init,
                                });
                            },
                            .derive_decl => |dv| {
                                if (isReservedStoreMember(dv.name)) {
                                    return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{dv.name});
                                }
                                if (seen_members.contains(dv.name)) {
                                    return self.failFmt(m.span, "duplicate store member '{s}'", .{dv.name});
                                }
                                try seen_members.put(self.arena, dv.name, {});
                                const dty: TypeId = if (dv.type_ann) |ta| try self.resolveType(ta) else types_mod.ty_void;
                                const fid = self.next_func_id;
                                self.next_func_id += 1;
                                try sm.derives.append(self.arena, .{
                                    .name = dv.name,
                                    .ty = dty,
                                    .has_ann = dv.type_ann != null,
                                    .span = m.span,
                                    .value = dv.value,
                                    .func_id = fid,
                                });
                            },
                            .fn_decl => |fd| {
                                if (isReservedStoreMember(fd.name)) {
                                    return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{fd.name});
                                }
                                if (seen_members.contains(fd.name)) {
                                    return self.failFmt(m.span, "duplicate store member '{s}'", .{fd.name});
                                }
                                try seen_members.put(self.arena, fd.name, {});
                                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                                for (fd.params) |p| try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                                const pslice = try ptypes.toOwnedSlice(self.arena);
                                const ret = try self.resolveReturnSig(fd.ret);
                                const fid = self.next_func_id;
                                self.next_func_id += 1;
                                try sm.actions.append(self.arena, .{
                                    .name = fd.name,
                                    .func_id = fid,
                                    .params = pslice,
                                    .ret = ret,
                                    .decl = fd,
                                });
                            },
                            .on_decl => |od| {
                                const fid = self.next_func_id;
                                self.next_func_id += 1;
                                try sm.handlers.append(self.arena, .{
                                    .func_id = fid,
                                    .triggers = od.triggers,
                                    .body = od.body,
                                    .span = m.span,
                                });
                            },
                        }
                    }
                    try self.store_map.put(self.arena, sd.name, sm);
                    try self.store_order.append(self.arena, sd.name);
                },
                .view_decl => |vd| {
                    if (self.view_map.contains(vd.name) or self.store_map.contains(vd.name)) {
                        return self.failFmt(d.span, "duplicate view/store '{s}'", .{vd.name});
                    }
                    var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                    for (vd.params) |p| try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                    const rfid = self.next_func_id;
                    self.next_func_id += 1;
                    var vm = ViewMeta{
                        .id = @intCast(self.view_order.items.len),
                        .name = vd.name,
                        .host_kind = vd.host_kind,
                        .is_exported = d.is_exported,
                        .decl = vd,
                        .param_types = try ptypes.toOwnedSlice(self.arena),
                        .render_func_id = rfid,
                    };
                    for (vd.members) |m| {
                        switch (m.kind) {
                            .state_decl => |st| {
                                try vm.states.append(self.arena, .{
                                    .name = st.name,
                                    .ty = try self.resolveType(st.type_expr),
                                    .span = m.span,
                                    .init = st.init,
                                });
                            },
                            .derive_decl => |dv| {
                                const dty: TypeId = if (dv.type_ann) |ta| try self.resolveType(ta) else types_mod.ty_void;
                                try vm.derives.append(self.arena, .{
                                    .name = dv.name,
                                    .ty = dty,
                                    .has_ann = dv.type_ann != null,
                                    .span = m.span,
                                    .value = dv.value,
                                });
                            },
                            else => {},
                        }
                    }
                    try self.view_map.put(self.arena, vd.name, vm);
                    try self.view_order.append(self.arena, vd.name);
                },
                else => {},
            }
        }

        // Reserve slots for top-level & store functions in `self.functions`
        try self.functions.resize(self.arena, self.next_func_id);

        // Pass 4: lower top-level constants
        var const_inits: std.ArrayListUnmanaged(ir.ConstInit) = .empty;
        var exports: std.ArrayListUnmanaged(ir.ExportEntry) = .empty;

        for (self.const_order.items) |cname| {
            const cm = self.const_map.getPtr(cname).?;
            const expected: ?TypeId = if (cm.decl.type_ann != null) cm.ty else null;
            const val_ir = try self.lowerExpr(cm.decl.value, expected);
            if (expected) |exp| {
                if (!self.types.canAssign(exp, val_ir.ty)) {
                    return self.failFmt(cm.span, "constant '{s}' type mismatch", .{cname});
                }
            } else {
                cm.ty = val_ir.ty;
            }
            try const_inits.append(self.arena, .{
                .name = cname,
                .line = self.lineOf(cm.span),
                .value = val_ir,
            });
            if (cm.is_exported) {
                try exports.append(self.arena, .{ .name = cname, .kind = .constant, .func_id = 0 });
            }
        }

        // Pass 4.5: validate all struct field defaults in isolated module scope
        try self.validateStructDefaults();

        // Pass 5: lower stores (states, derives with DAG cycle check + topo sort, handlers, actions)
        for (self.store_order.items) |sname| {
            const sm = self.store_map.getPtr(sname).?;
            const store_ir = try self.lowerStore(sm);
            try self.stores_ir.append(self.arena, store_ir);
            if (sm.is_exported) {
                try exports.append(self.arena, .{ .name = sname, .kind = .store, .func_id = 0 });
            }
        }

        // Pass 6: lower top-level function bodies
        for (self.fn_order.items) |fname| {
            const fm = self.fn_map.get(fname).?;
            const ir_fn = try self.lowerFn(
                fm.func_id,
                fname,
                fm.decl.params,
                fm.params,
                fm.ret,
                fm.decl.body,
                true,
                null,
            );
            self.functions.items[fm.func_id] = ir_fn;
            if (fm.is_exported) {
                try exports.append(self.arena, .{ .name = fname, .kind = .func, .func_id = fm.func_id });
            }
        }

        // Pass 7: lower views & Neovim host surfaces (statusline, popup, panel)
        for (self.view_order.items) |vname| {
            const vm = self.view_map.getPtr(vname).?;
            const view_ir = try self.lowerView(vm);
            try self.views_ir.append(self.arena, view_ir);
            if (vm.is_exported) {
                try exports.append(self.arena, .{ .name = vname, .kind = .view, .func_id = 0 });
            }
        }

        const tests_ir = try test_pass.lowerTests(self, program.decls);
        return .{
            .filename = try self.arena.dupe(u8, filename),
            .types = self.types.types.items,
            .structs = self.types.structs.items,
            .enums = self.types.enums.items,
            .opaques = self.types.opaques.items,
            .externs = try self.externs.toOwnedSlice(self.arena),
            .bindings = try self.bindings.toOwnedSlice(self.arena),
            .stores = try self.stores_ir.toOwnedSlice(self.arena),
            .views = try self.views_ir.toOwnedSlice(self.arena),
            .consts = try const_inits.toOwnedSlice(self.arena),
            .functions = try self.functions.toOwnedSlice(self.arena),
            .exports = try exports.toOwnedSlice(self.arena),
            .tests = tests_ir,
        };
    }

    pub const recordStoreDep = store_pass.recordStoreDep;
    pub const recordEditorDep = store_pass.recordEditorDep;
    pub const lowerView = store_pass.lowerView;
    pub const lowerViewHelperExpr = store_pass.lowerViewHelperExpr;
    pub const lowerViewHelperBlock = store_pass.lowerViewHelperBlock;
    pub const lowerStore = store_pass.lowerStore;
    pub const topoVisitDerive = store_pass.topoVisitDerive;

    pub fn resolveReceiverType(self: *const LowerCtx, name: []const u8) ?TypeId {
        if (self.struct_map.get(name)) |sm| return sm.type_id;
        if (self.opaque_map.get(name)) |ot| return ot;
        return null;
    }

    pub fn lookupMethodReturnKind(self: *const LowerCtx, recv_ty: TypeId, method_name: []const u8) ?types_mod.ReturnKind {
        const mkey = MethodKey{ .receiver_ty = recv_ty, .name = method_name };
        if (self.extern_method_map.get(mkey)) |em| return em.ret;
        if (self.method_map.get(mkey)) |mangled| {
            if (self.fn_map.get(mangled)) |fm| return fm.ret;
        }
        return null;
    }

    pub fn inferExprTypeQuick(self: *LowerCtx, expr: *const ast.Expr) ?TypeId {
        return switch (expr.kind) {
            .ident => |name| blk: {
                if (self.cur_fn) |fb| {
                    if (fb.lookupLocal(name)) |v| break :blk v.ty;
                    var cur = fb.parent;
                    while (cur) |p| : (cur = p.parent) {
                        if (p.lookupLocal(name)) |v| break :blk v.ty;
                    }
                }
                if (self.cur_store) |sm| {
                    if (sm.findState(name)) |st| break :blk st.ty;
                    if (sm.findDerive(name)) |dv| break :blk dv.ty;
                }
                if (self.cur_view) |vm| {
                    if (vm.findState(name)) |st| break :blk st.ty;
                    if (vm.findParam(name)) |pr| break :blk pr.ty;
                }
                if (self.const_map.get(name)) |cm| break :blk cm.ty;
                break :blk null;
            },
            .field => |f| blk: {
                if (f.object.kind == .ident) {
                    if (self.store_map.getPtr(f.object.kind.ident)) |sm| {
                        if (sm.findState(f.name)) |st| break :blk st.ty;
                        if (sm.findDerive(f.name)) |dv| break :blk dv.ty;
                    }
                }
                const ot = self.inferExprTypeQuick(f.object) orelse break :blk null;
                if (self.types.get(ot) == .struct_ty) {
                    const sdef = &self.types.structs.items[self.types.get(ot).struct_ty];
                    if (sdef.findField(f.name)) |fi| break :blk sdef.fields[fi].ty;
                }
                break :blk null;
            },
            .call => blk: {
                const rk = (self.checkCallReturnKind(expr) catch null) orelse break :blk null;
                break :blk switch (rk) {
                    .single => |t| t,
                    else => null,
                };
            },
            else => null,
        };
    }

    pub fn lowerMethodOnReceiver(
        self: *LowerCtx,
        recv_ir: *const ir.Expr,
        method_name: []const u8,
        args: []const ast.Arg,
        ret_count: u8,
        sp: Span,
        line: u32,
    ) LowerError!?*const ir.Expr {
        return self.lowerMethodDispatch(recv_ir.ty, recv_ir, method_name, args, ret_count, sp, line);
    }

    pub fn lowerTypeMethodCall(
        self: *LowerCtx,
        recv_ty: TypeId,
        type_name: []const u8,
        method_name: []const u8,
        args: []const ast.Arg,
        ret_count: u8,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        return (try self.lowerMethodDispatch(recv_ty, null, method_name, args, ret_count, sp, line)) orelse
            self.failFmt(sp, "unknown method '{s}' on type '{s}'", .{ method_name, type_name });
    }

    fn lowerMethodDispatch(
        self: *LowerCtx,
        recv_ty: TypeId,
        pre_recv: ?*const ir.Expr,
        method_name: []const u8,
        args: []const ast.Arg,
        ret_count: u8,
        sp: Span,
        line: u32,
    ) LowerError!?*const ir.Expr {
        const mkey = MethodKey{ .receiver_ty = recv_ty, .name = method_name };
        const is_extern = self.extern_method_map.contains(mkey);
        const params: []const TypeId = if (self.extern_method_map.get(mkey)) |em|
            em.params
        else if (self.method_map.get(mkey)) |mangled|
            self.fn_map.get(mangled).?.params
        else
            return null;
        const ret: types_mod.ReturnKind = if (self.extern_method_map.get(mkey)) |em|
            em.ret
        else
            self.fn_map.get(self.method_map.get(mkey).?).?.ret;

        const expected_args = if (pre_recv != null) params.len - 1 else params.len;
        if (args.len != expected_args) {
            return self.failFmt(sp, "method '{s}' expects {d} argument(s), got {d}", .{ method_name, expected_args, args.len });
        }
        const recv_ir: *const ir.Expr = if (pre_recv) |r| r else blk: {
            const r = try self.lowerExpr(args[0].value, recv_ty);
            if (!self.types.canAssign(recv_ty, r.ty)) return self.fail(args[0].span, "method receiver type mismatch");
            break :blk r;
        };
        const rest_args = if (pre_recv != null) args else args[1..];
        var args_ir: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        if (!is_extern) try args_ir.append(self.arena, recv_ir);
        for (rest_args, params[1..]) |arg, pty| {
            const ae = try self.lowerExpr(arg.value, pty);
            if (!self.types.canAssign(pty, ae.ty)) return self.fail(arg.span, "argument type mismatch");
            try args_ir.append(self.arena, ae);
        }
        const out_ty = try self.returnOutputType(ret);
        if (self.extern_method_map.get(mkey)) |em| {
            return try self.makeExpr(line, out_ty, .{ .extern_method_call = .{
                .receiver = recv_ir,
                .symbol = em.symbol,
                .args = try args_ir.toOwnedSlice(self.arena),
                .ret_count = ret_count,
            } });
        }
        const mangled = self.method_map.get(mkey).?;
        const fm = self.fn_map.get(mangled).?;
        if (self.cur_fn) |fb| fb.uses_module = true;
        const callee_ir = try self.makeExpr(line, fm.type_id, .{ .module_get = mangled });
        return try self.makeExpr(line, out_ty, .{ .call = .{
            .callee = callee_ir,
            .args = try args_ir.toOwnedSlice(self.arena),
            .ret_count = ret_count,
        } });
    }

    pub fn returnOutputType(self: *LowerCtx, ret: types_mod.ReturnKind) LowerError!TypeId {
        return switch (ret) {
            .void_ret => types_mod.ty_void,
            .single => |t| t,
            .fallible => |maybe_t| maybe_t orelse try self.types.makeOptional(self.arena, types_mod.ty_error),
        };
    }

    pub fn resolveType(self: *LowerCtx, te: ast.TypeExpr) LowerError!TypeId {
        return switch (te.kind) {
            .named => |name| blk: {
                if (std.mem.eql(u8, name, "Number")) break :blk types_mod.ty_number;
                if (std.mem.eql(u8, name, "Bool")) break :blk types_mod.ty_bool;
                if (std.mem.eql(u8, name, "Text")) break :blk types_mod.ty_text;
                if (std.mem.eql(u8, name, "Void")) break :blk types_mod.ty_void;
                if (std.mem.eql(u8, name, "Error")) break :blk types_mod.ty_error;
                if (self.struct_map.get(name)) |sm| break :blk sm.type_id;
                if (self.enum_map.get(name)) |em| break :blk em.type_id;
                if (self.opaque_map.get(name)) |ot| break :blk ot;
                return self.failFmt(te.span, "unknown type '{s}'", .{name});
            },
            .optional => |inner_te| blk: {
                const inner = try self.resolveType(inner_te.*);
                if (self.types.isOptional(inner)) {
                    return self.fail(te.span, "nested optional type 'T??' is not allowed");
                }
                break :blk try self.types.makeOptional(self.arena, inner);
            },
            .list => |elem_te| blk: {
                const elem = try self.resolveType(elem_te.*);
                if (self.types.isOptional(elem)) {
                    return self.fail(te.span, "'List<T?>' is not allowed (nil holes break dense Lua arrays); use a tagged enum instead");
                }
                break :blk try self.types.makeList(self.arena, elem);
            },
            .map => |m| blk: {
                const kt = try self.resolveType(m.key.*);
                if (!self.types.isValidMapKey(kt)) {
                    return self.fail(m.key.span, "Map key type must be Text, Number, or a unit enum");
                }
                const vt = try self.resolveType(m.val.*);
                break :blk try self.types.makeMap(self.arena, kt, vt);
            },
            .fn_type => |ft| blk: {
                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                for (ft.params) |pt| {
                    try ptypes.append(self.arena, try self.resolveType(pt));
                }
                const ret = try self.resolveReturnSig(ft.ret.*);
                break :blk try self.types.intern(self.arena, .{ .fn_ty = .{
                    .params = try ptypes.toOwnedSlice(self.arena),
                    .ret = ret,
                } });
            },
        };
    }

    pub fn resolveReturnSig(self: *LowerCtx, sig: ast.ReturnSig) LowerError!types_mod.ReturnKind {
        return switch (sig) {
            .void_ret => .void_ret,
            .single => |t| .{ .single = try self.resolveType(t) },
            .fallible => |maybe_t| .{ .fallible = if (maybe_t) |t| try self.resolveType(t) else null },
        };
    }

    pub fn lowerFn(
        self: *LowerCtx,
        func_id: u32,
        name: []const u8,
        params: []const ast.Param,
        param_types: []const TypeId,
        ret: types_mod.ReturnKind,
        body: ast.Block,
        is_top_level: bool,
        parent: ?*FnBuild,
    ) LowerError!ir.Function {
        var fb = FnBuild{
            .id = func_id,
            .name = name,
            .line = self.lineOf(body.span),
            .end_line = self.endLineOf(body.span),
            .param_count = @intCast(params.len),
            .ret = ret,
            .is_top_level = is_top_level,
            .parent = parent,
        };
        try fb.pushScope(self.arena, false);

        for (params, param_types) |p, pt| {
            const lid = try fb.allocLocal(self.arena, p.name, true);
            try fb.currentScope().vars.append(self.arena, .{
                .name = p.name,
                .local_id = lid,
                .ty = pt,
                .is_const = true,
            });
        }

        const prev_fn = self.cur_fn;
        self.cur_fn = &fb;
        defer self.cur_fn = prev_fn;

        var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        for (body.stmts) |s| {
            try self.lowerStmt(s, &stmts);
        }

        const ret_is_fallible = switch (ret) {
            .fallible => true,
            else => false,
        };
        const ret_has_value = switch (ret) {
            .void_ret => false,
            .single => true,
            .fallible => |v| v != null,
        };

        if (body.tail) |tail| {
            switch (ret) {
                .void_ret => {
                    const te = try self.lowerExpr(tail, null);
                    try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                    try self.emitScopeDefers(0, &stmts);
                    try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .return_void });
                },
                .single => |ret_ty| {
                    const te = try self.lowerExpr(tail, ret_ty);
                    if (!self.types.canAssign(ret_ty, te.ty)) {
                        return self.failFmt(tail.span, "return value type mismatch in function '{s}'", .{name});
                    }
                    if (self.hasAnyActiveDefer()) {
                        const tmp = try fb.allocLocal(self.arena, "$ret", true);
                        try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .let_local = .{ .local_id = tmp, .value = te } } });
                        try self.emitScopeDefers(0, &stmts);
                        const ref = try self.makeExpr(te.line, te.ty, .{ .local = tmp });
                        try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .return_one = ref } });
                    } else {
                        try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .return_one = te } });
                    }
                },
                .fallible => {
                    return self.fail(tail.span, "fallible functions must return explicitly with 'return val, none' or 'return none, err'");
                },
            }
        } else {
            if (!stmtsAlwaysExit(stmts.items)) {
                try self.emitScopeDefers(0, &stmts);
                if (!ret_is_fallible and !ret_has_value) {
                    try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .return_void });
                } else {
                    return self.failFmt(body.span, "function '{s}' may exit without returning a value", .{name});
                }
            }
        }

        _ = fb.popScope();

        return .{
            .id = fb.id,
            .name = fb.name,
            .line = fb.line,
            .end_line = fb.end_line,
            .param_count = fb.param_count,
            .locals = try fb.locals.toOwnedSlice(self.arena),
            .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
            .uses_module = fb.uses_module,
            .is_top_level = fb.is_top_level,
            .ret_is_fallible = ret_is_fallible,
            .ret_has_value = ret_has_value,
            .body = try stmts.toOwnedSlice(self.arena),
        };
    }

    pub const hasAnyActiveDefer = stmt_pass.hasAnyActiveDefer;
    pub const emitScopeDefers = stmt_pass.emitScopeDefers;
    pub const lowerStmt = stmt_pass.lowerStmt;
    pub const lowerSingleBinding = stmt_pass.lowerSingleBinding;
    pub const lowerPairBinding = stmt_pass.lowerPairBinding;
    pub const lowerAssign = stmt_pass.lowerAssign;
    pub const findMutatedRoot = stmt_pass.findMutatedRoot;
    pub const emitRootDirty = stmt_pass.emitRootDirty;
    pub const isTargetConst = stmt_pass.isTargetConst;
    pub const lowerReturn = stmt_pass.lowerReturn;
    pub const detectErrNoneCheck = stmt_pass.detectErrNoneCheck;
    pub const narrowLocalInCurrentOrParent = stmt_pass.narrowLocalInCurrentOrParent;
    pub const findLocalType = stmt_pass.findLocalType;
    pub const lowerIfStmt = stmt_pass.lowerIfStmt;
    pub const lowerElseBranch = stmt_pass.lowerElseBranch;
    pub const lowerForStmt = stmt_pass.lowerForStmt;
    pub const findEnclosingLoopScope = stmt_pass.findEnclosingLoopScope;
    pub const firstCapturedLocalFrom = stmt_pass.firstCapturedLocalFrom;
    pub const lowerTryCatch = stmt_pass.lowerTryCatch;

    pub const checkCallReturnKind = expr_pass.checkCallReturnKind;
    pub const lowerCallRaw = expr_pass.lowerCallRaw;
    pub const lowerStoreActionCall = expr_pass.lowerStoreActionCall;
    pub const resolveIdent = expr_pass.resolveIdent;
    pub const resolveUpvalue = expr_pass.resolveUpvalue;
    pub const makeExpr = expr_pass.makeExpr;
    pub const lowerExpr = expr_pass.lowerExpr;

    pub const resolveViewSpecial = svg_pass.resolveViewSpecial;
    pub const lowerSvgElement = svg_pass.lowerSvgElement;
    pub const lowerSvgChildrenFragment = svg_pass.lowerSvgChildrenFragment;
    pub const lowerSvgHandlerClosure = svg_pass.lowerSvgHandlerClosure;
    pub const lowerSvgChild = svg_pass.lowerSvgChild;

    pub const lowerEnumShorthand = expr_pass.lowerEnumShorthand;
    pub const buildEnumVariant = expr_pass.buildEnumVariant;
    pub const lowerUnary = expr_pass.lowerUnary;
    pub const lowerBinary = expr_pass.lowerBinary;
    pub const lowerCall = expr_pass.lowerCall;
    pub const lowerField = expr_pass.lowerField;
    pub const lowerIndex = expr_pass.lowerIndex;
    pub const lowerListLit = expr_pass.lowerListLit;
    pub const lowerMapLit = expr_pass.lowerMapLit;
    pub const validateStructDefaults = expr_pass.validateStructDefaults;
    pub const lowerStructDefault = expr_pass.lowerStructDefault;
    pub const lowerStructLit = expr_pass.lowerStructLit;
    pub const lowerBlockExpr = expr_pass.lowerBlockExpr;
    pub const lowerIfExpr = expr_pass.lowerIfExpr;
    pub const lowerMatchExpr = expr_pass.lowerMatchExpr;
    pub const lowerClosure = expr_pass.lowerClosure;
    pub const unifyBranchTypes = expr_pass.unifyBranchTypes;
};

pub fn isDirectGlobal(t: []const u8) bool {
    const names = [_][]const u8{ "vim", "_G", "string", "math", "table", "bit", "jit" };
    for (names) |n| if (std.mem.eql(u8, t, n)) return true;
    return std.mem.startsWith(u8, t, "vim.") or std.mem.startsWith(u8, t, "jit.");
}
pub fn isReservedStoreMember(name: []const u8) bool {
    const names = [_][]const u8{ "subscribe", "mount", "unmount", "_set", "_mounted" };
    for (names) |n| if (std.mem.eql(u8, name, n)) return true;
    return false;
}
pub fn stmtsAlwaysExit(stmts: []const ir.Stmt) bool {
    for (stmts) |s| switch (s.kind) {
        .return_void, .return_one, .return_pair, .break_stmt, .continue_stmt => return true,
        .if_stmt => |ifs| if (ifs.else_stmts.len > 0 and stmtsAlwaysExit(ifs.then_stmts) and stmtsAlwaysExit(ifs.else_stmts)) return true,
        .block => |b| if (stmtsAlwaysExit(b.stmts)) return true,
        else => {},
    };
    return false;
}
