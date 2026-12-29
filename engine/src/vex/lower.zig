const std = @import("std");
const span_mod = @import("span.zig");
const diag_mod = @import("diagnostic.zig");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const effects = @import("optimizer.zig");

const Span = span_mod.Span;
const TypeId = types_mod.TypeId;

pub const LowerError = error{
    TypeError,
    OutOfMemory,
};

pub fn lower(
    gpa: std.mem.Allocator,
    filename: []const u8,
    source: []const u8,
    program: ast.Program,
    diags: *diag_mod.Bag,
) LowerError!ir.CompiledIr {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();

    const a = arena.allocator();
    var type_table = try types_mod.TypeTable.init(a);

    var ctx = LowerCtx{
        .gpa = gpa,
        .arena = a,
        .source = source,
        .diags = diags,
        .types = &type_table,
    };

    const mod = ctx.lowerProgram(filename, program) catch |err| switch (err) {
        error.TypeError => return error.TypeError,
        error.OutOfMemory => return error.OutOfMemory,
    };
    if (diags.hasErrors()) return error.TypeError;

    return .{
        .arena = arena,
        .module = mod,
    };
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

const StoreActionMeta = struct {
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

const ViewMeta = struct {
    id: u32,
    name: []const u8,
    host_kind: ast.HostKind,
    is_exported: bool,
    decl: ast.ViewDecl,
    param_types: []const TypeId,
    states: std.ArrayListUnmanaged(ViewStateMeta) = .empty,
    derives: std.ArrayListUnmanaged(ViewDeriveMeta) = .empty,
    render_func_id: u32,

    fn findState(self: *const ViewMeta, name: []const u8) ?*const ViewStateMeta {
        for (self.states.items) |*s| if (std.mem.eql(u8, s.name, name)) return s;
        return null;
    }

    fn findParam(self: *const ViewMeta, name: []const u8) ?struct { idx: usize, ty: TypeId } {
        for (self.decl.params, 0..) |p, i| {
            if (std.mem.eql(u8, p.name, name)) return .{ .idx = i, .ty = self.param_types[i] };
        }
        return null;
    }
};

const StoreMeta = struct {
    id: u32,
    name: []const u8,
    is_exported: bool,
    states: std.ArrayListUnmanaged(StoreStateMeta) = .empty,
    derives: std.ArrayListUnmanaged(StoreDeriveMeta) = .empty,
    actions: std.ArrayListUnmanaged(StoreActionMeta) = .empty,
    handlers: std.ArrayListUnmanaged(StoreHandlerMeta) = .empty,

    fn findState(self: *const StoreMeta, name: []const u8) ?*const StoreStateMeta {
        for (self.states.items) |*s| if (std.mem.eql(u8, s.name, name)) return s;
        return null;
    }

    fn findDerive(self: *const StoreMeta, name: []const u8) ?*const StoreDeriveMeta {
        for (self.derives.items) |*d| if (std.mem.eql(u8, d.name, name)) return d;
        return null;
    }

    fn findDeriveIdx(self: *const StoreMeta, name: []const u8) ?usize {
        for (self.derives.items, 0..) |d, i| if (std.mem.eql(u8, d.name, name)) return i;
        return null;
    }

    fn findAction(self: *const StoreMeta, name: []const u8) ?*const StoreActionMeta {
        for (self.actions.items) |*a| if (std.mem.eql(u8, a.name, name)) return a;
        return null;
    }
};

const ErrPair = struct {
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
    loop_var_locals: [2]?u32 = .{ null, null },
    first_local_id: u32 = 0,
};

const FnBuild = struct {
    id: u32,
    name: []const u8,
    line: u32,
    end_line: u32,
    param_count: u8,
    ret: types_mod.ReturnKind,
    is_top_level: bool,
    uses_module: bool = false,
    in_defer: bool = false,
    locals: std.ArrayListUnmanaged(ir.LocalInfo) = .empty,
    upvalues: std.ArrayListUnmanaged(ir.UpvalueInfo) = .empty,
    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    parent: ?*FnBuild = null,
    captured_loop_var: bool = false,

    fn allocLocal(self: *FnBuild, a: std.mem.Allocator, name: []const u8, is_const: bool) !u32 {
        const id: u32 = @intCast(self.locals.items.len);
        try self.locals.append(a, .{
            .id = id,
            .name = name,
            .is_const = is_const,
            .is_captured = false,
        });
        return id;
    }

    fn currentScope(self: *FnBuild) *Scope {
        return &self.scopes.items[self.scopes.items.len - 1];
    }

    fn pushScope(self: *FnBuild, a: std.mem.Allocator, is_loop: bool) !void {
        try self.scopes.append(a, .{
            .is_loop = is_loop,
            .first_local_id = @intCast(self.locals.items.len),
        });
    }

    fn popScope(self: *FnBuild) Scope {
        return self.scopes.pop().?;
    }

    fn lookupLocal(self: *const FnBuild, name: []const u8) ?VarEntry {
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

    fn hasLocalInCurrentScope(self: *const FnBuild, name: []const u8) bool {
        const sc = &self.scopes.items[self.scopes.items.len - 1];
        for (sc.vars.items) |v| {
            if (std.mem.eql(u8, v.name, name)) return true;
        }
        return false;
    }

    fn isLoopVar(self: *const FnBuild, local_id: u32) bool {
        for (self.scopes.items) |sc| {
            if (!sc.is_loop) continue;
            if (sc.loop_var_locals[0] == local_id or sc.loop_var_locals[1] == local_id) return true;
        }
        return false;
    }

    fn markCaptured(self: *FnBuild, local_id: u32) void {
        self.locals.items[local_id].is_captured = true;
        if (self.isLoopVar(local_id)) {
            self.captured_loop_var = true;
        }
    }

    fn findOrAddUpval(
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

const ResolvedIdent = union(enum) {
    local: struct { id: u32, ty: TypeId, is_const: bool },
    upval: struct { idx: u32, ty: TypeId, is_const: bool },
    store_state: struct { store_name: []const u8, field: []const u8, ty: TypeId },
    store_derive: struct { store_name: []const u8, field: []const u8, ty: TypeId },
    view_state: struct { field: []const u8, ty: TypeId },
    view_prop: struct { field: []const u8, ty: TypeId },
    module_const: struct { name: []const u8, ty: TypeId },
    module_fn: struct { name: []const u8, meta: *const FnMeta },
};

const LowerCtx = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    source: []const u8,
    diags: *diag_mod.Bag,
    types: *types_mod.TypeTable,
    dev_checks: bool = true,

    struct_map: std.StringHashMapUnmanaged(StructMeta) = .empty,
    enum_map: std.StringHashMapUnmanaged(EnumMeta) = .empty,
    opaque_map: std.StringHashMapUnmanaged(TypeId) = .empty,
    fn_map: std.StringHashMapUnmanaged(FnMeta) = .empty,
    extern_fn_map: std.StringHashMapUnmanaged(ExternFnMeta) = .empty,
    extern_event_map: std.StringHashMapUnmanaged(ExternEventMeta) = .empty,
    store_map: std.StringHashMapUnmanaged(StoreMeta) = .empty,
    view_map: std.StringHashMapUnmanaged(ViewMeta) = .empty,
    const_map: std.StringHashMapUnmanaged(ConstMeta) = .empty,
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

    fn lineOf(self: *const LowerCtx, sp: Span) u32 {
        return span_mod.locate(self.source, sp.start).line;
    }

    fn endLineOf(self: *const LowerCtx, sp: Span) u32 {
        return span_mod.locate(self.source, sp.end).line;
    }

    fn fail(self: *LowerCtx, sp: Span, msg: []const u8) LowerError {
        try self.diags.addError(self.gpa, sp, msg);
        return error.TypeError;
    }

    fn failFmt(self: *LowerCtx, sp: Span, comptime fmt: []const u8, args: anytype) LowerError {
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
                    if (self.fn_map.contains(fd.name) or self.const_map.contains(fd.name)) {
                        return self.failFmt(d.span, "duplicate top-level symbol '{s}'", .{fd.name});
                    }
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
                    try self.fn_map.put(self.arena, fd.name, .{
                        .func_id = fid,
                        .type_id = fn_tid,
                        .params = params_slice,
                        .ret = ret,
                        .decl = fd,
                        .is_exported = d.is_exported,
                    });
                    try self.fn_order.append(self.arena, fd.name);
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
                    var efns: std.ArrayListUnmanaged(ir.ExternFn) = .empty;
                    var eevs: std.ArrayListUnmanaged(ir.ExternEvent) = .empty;
                    for (ex.members) |m| {
                        switch (m.kind) {
                            .opaque_type => {},
                            .fn_decl => |fd| {
                                if (self.fn_map.contains(fd.name) or self.extern_fn_map.contains(fd.name)) {
                                    return self.failFmt(m.span, "duplicate function '{s}'", .{fd.name});
                                }
                                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                                for (fd.params) |p| {
                                    try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                                }
                                const pslice = try ptypes.toOwnedSlice(self.arena);
                                const ret = try self.resolveReturnSig(fd.ret);
                                const fn_idx: u32 = @intCast(efns.items.len);
                                try efns.append(self.arena, .{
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
                fm.decl.name,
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

        return .{
            .filename = try self.arena.dupe(u8, filename),
            .types = self.types.types.items,
            .structs = self.types.structs.items,
            .enums = self.types.enums.items,
            .opaques = self.types.opaques.items,
            .externs = try self.externs.toOwnedSlice(self.arena),
            .stores = try self.stores_ir.toOwnedSlice(self.arena),
            .views = try self.views_ir.toOwnedSlice(self.arena),
            .consts = try const_inits.toOwnedSlice(self.arena),
            .functions = try self.functions.toOwnedSlice(self.arena),
            .exports = try exports.toOwnedSlice(self.arena),
        };
    }

    fn recordStoreDep(self: *LowerCtx, store_name: []const u8, field: []const u8) LowerError!void {
        const deps = self.cur_view_store_deps orelse return;
        var mask: u32 = effects.all;
        for (self.stores_ir.items) |store| {
            if (std.mem.eql(u8, store.name, store_name)) {
                mask = effects.maskOf(store.states, store.derives, field);
                break;
            }
        }
        for (deps.items) |*existing| {
            if (std.mem.eql(u8, existing.name, store_name)) {
                existing.mask |= mask;
                return;
            }
        }
        try deps.append(self.arena, .{ .name = store_name, .mask = mask });
    }

    fn recordEditorDep(self: *LowerCtx, kind: ir.EditorReadKind) void {
        const ed = self.cur_view_editor_deps orelse return;
        switch (kind) {
            .buffer => ed.buffer = true,
            .cursor => ed.cursor = true,
            .diagnostics => ed.diagnostics = true,
            .mode => ed.mode = true,
        }
    }

    fn lowerView(self: *LowerCtx, vm: *ViewMeta) LowerError!ir.ViewInfo {
        var configs_ir: std.ArrayListUnmanaged(ir.HostConfigVal) = .empty;
        for (vm.decl.host_configs) |hc| {
            const val = try self.lowerExpr(hc.value, null);
            try configs_ir.append(self.arena, .{ .name = hc.name, .value = val });
        }

        var states_ir: std.ArrayListUnmanaged(ir.StoreState) = .empty;
        for (vm.states.items) |st| {
            const init_ir = try self.lowerExpr(st.init, st.ty);
            if (!self.types.canAssign(st.ty, init_ir.ty)) {
                return self.failFmt(st.span, "view state '{s}' initial value type mismatch", .{st.name});
            }
            try states_ir.append(self.arena, .{
                .name = st.name,
                .line = self.lineOf(st.span),
                .init = init_ir,
            });
        }

        var store_deps: std.ArrayListUnmanaged(ir.StoreDependency) = .empty;
        var editor_deps: ir.EditorDeps = .{};

        const prev_view = self.cur_view;
        const prev_sd = self.cur_view_store_deps;
        const prev_ed = self.cur_view_editor_deps;
        const prev_hi = self.cur_view_has_input;
        self.cur_view = vm;
        self.cur_view_store_deps = &store_deps;
        self.cur_view_editor_deps = &editor_deps;
        self.cur_view_has_input = false;
        defer {
            self.cur_view = prev_view;
            self.cur_view_store_deps = prev_sd;
            self.cur_view_editor_deps = prev_ed;
            self.cur_view_has_input = prev_hi;
        }

        // Build `render($st, $props) -> $SvgNode`
        var fb = FnBuild{
            .id = vm.render_func_id,
            .name = vm.name,
            .line = self.lineOf(vm.decl.root.span),
            .end_line = self.endLineOf(vm.decl.root.span),
            .param_count = 2,
            .ret = .{ .single = self.ty_svg_node },
            .is_top_level = true,
            .uses_module = true,
        };
        try fb.pushScope(self.arena, false);
        const st_lid = try fb.allocLocal(self.arena, "$st", true);
        const props_lid = try fb.allocLocal(self.arena, "$props", true);
        try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });
        try fb.currentScope().vars.append(self.arena, .{ .name = "$props", .local_id = props_lid, .ty = self.ty_svg_node, .is_const = true });

        const prev_fn = self.cur_fn;
        self.cur_fn = &fb;
        defer self.cur_fn = prev_fn;

        var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        // Lower view-local consts & derives into render locals (evaluated fresh on each render)
        for (vm.decl.members) |m| {
            switch (m.kind) {
                .const_decl => |cd| {
                    const exp: ?TypeId = if (cd.type_ann) |ta| try self.resolveType(ta) else null;
                    const v_ir = try self.lowerExpr(cd.value, exp);
                    const lid = try fb.allocLocal(self.arena, cd.name, true);
                    try fb.currentScope().vars.append(self.arena, .{ .name = cd.name, .local_id = lid, .ty = exp orelse v_ir.ty, .is_const = true });
                    try body_stmts.append(self.arena, .{ .line = self.lineOf(m.span), .kind = .{ .let_local = .{ .local_id = lid, .value = v_ir } } });
                },
                .derive_decl => |dv| {
                    self.in_derive = true;
                    defer self.in_derive = false;
                    const exp: ?TypeId = if (dv.type_ann) |ta| try self.resolveType(ta) else null;
                    const v_ir = try self.lowerExpr(dv.value, exp);
                    if (exp) |et| {
                        if (!self.types.canAssign(et, v_ir.ty)) return self.failFmt(m.span, "derive '{s}' type mismatch", .{dv.name});
                    }
                    const lid = try fb.allocLocal(self.arena, dv.name, true);
                    try fb.currentScope().vars.append(self.arena, .{ .name = dv.name, .local_id = lid, .ty = exp orelse v_ir.ty, .is_const = true });
                    try body_stmts.append(self.arena, .{ .line = self.lineOf(m.span), .kind = .{ .let_local = .{ .local_id = lid, .value = v_ir } } });
                },
                else => {},
            }
        }

        // Lower root `<svg>` tree (state mutations forbidden during render!)
        self.allow_view_mutation = false;
        const root_ir = try self.lowerExpr(vm.decl.root, self.ty_svg_node);
        try body_stmts.append(self.arena, .{ .line = root_ir.line, .kind = .{ .return_one = root_ir } });
        _ = fb.popScope();

        self.functions.items[vm.render_func_id] = .{
            .id = fb.id,
            .name = fb.name,
            .line = fb.line,
            .end_line = fb.end_line,
            .param_count = 2,
            .locals = try fb.locals.toOwnedSlice(self.arena),
            .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
            .uses_module = true,
            .is_top_level = true,
            .ret_is_fallible = false,
            .ret_has_value = true,
            .body = try body_stmts.toOwnedSlice(self.arena),
        };

        // Lower timers (each timer gets delay($st), optional when($st), and action($st) functions)
        var timers_ir: std.ArrayListUnmanaged(ir.ViewTimer) = .empty;
        for (vm.decl.members) |m| {
            switch (m.kind) {
                .timer_decl => |td| {
                    const dfid = try self.lowerViewHelperExpr(vm, td.delay, types_mod.ty_number, false);
                    const wfid: ?u32 = if (td.when_cond) |wc|
                        try self.lowerViewHelperExpr(vm, wc, types_mod.ty_bool, false)
                    else
                        null;
                    const afid = try self.lowerViewHelperBlock(vm, td.body, true);
                    try timers_ir.append(self.arena, .{
                        .name = td.name,
                        .is_every = td.kind == .every,
                        .delay_func_id = dfid,
                        .when_func_id = wfid,
                        .action_func_id = afid,
                    });
                },
                else => {},
            }
        }

        return .{
            .id = vm.id,
            .name = vm.name,
            .host_kind = switch (vm.host_kind) {
                .view => .view,
                .statusline => .statusline,
                .popup => .popup,
                .panel => .panel,
            },
            .is_exported = vm.is_exported,
            .host_configs = try configs_ir.toOwnedSlice(self.arena),
            .states = try states_ir.toOwnedSlice(self.arena),
            .timers = try timers_ir.toOwnedSlice(self.arena),
            .render_func_id = vm.render_func_id,
            .direct = try effects.project(self.arena, self.functions.items, self.functions.items[vm.render_func_id], switch (vm.host_kind) {
                .view => .view,
                .statusline => .statusline,
                .popup => .popup,
                .panel => .panel,
            }),
            .store_deps = try store_deps.toOwnedSlice(self.arena),
            .editor_deps = editor_deps,
            .has_input = self.cur_view_has_input,
        };
    }

    fn lowerViewHelperExpr(self: *LowerCtx, vm: *const ViewMeta, expr: *ast.Expr, expected: TypeId, allow_mut: bool) LowerError!u32 {
        _ = vm;
        const fid = self.next_func_id;
        self.next_func_id += 1;
        try self.functions.resize(self.arena, self.next_func_id);

        var fb = FnBuild{
            .id = fid,
            .name = "$vhelper",
            .line = self.lineOf(expr.span),
            .end_line = self.endLineOf(expr.span),
            .param_count = 1,
            .ret = .{ .single = expected },
            .is_top_level = true,
            .uses_module = true,
        };
        try fb.pushScope(self.arena, false);
        const st_lid = try fb.allocLocal(self.arena, "$st", true);
        try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });

        const prev_fn = self.cur_fn;
        const prev_mut = self.allow_view_mutation;
        self.cur_fn = &fb;
        self.allow_view_mutation = allow_mut;
        defer {
            self.cur_fn = prev_fn;
            self.allow_view_mutation = prev_mut;
        }

        const e = try self.lowerExpr(expr, expected);
        if (!self.types.canAssign(expected, e.ty)) {
            return self.fail(expr.span, "timer expression type mismatch");
        }
        const ret_stmt = ir.Stmt{ .line = e.line, .kind = .{ .return_one = e } };
        _ = fb.popScope();

        self.functions.items[fid] = .{
            .id = fid,
            .name = "$vhelper",
            .line = fb.line,
            .end_line = fb.end_line,
            .param_count = 1,
            .locals = try fb.locals.toOwnedSlice(self.arena),
            .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
            .uses_module = true,
            .is_top_level = true,
            .ret_is_fallible = false,
            .ret_has_value = true,
            .body = try self.arena.dupe(ir.Stmt, &.{ret_stmt}),
        };
        return fid;
    }

    fn lowerViewHelperBlock(self: *LowerCtx, vm: *const ViewMeta, blk: ast.Block, allow_mut: bool) LowerError!u32 {
        _ = vm;
        const fid = self.next_func_id;
        self.next_func_id += 1;
        try self.functions.resize(self.arena, self.next_func_id);

        var fb = FnBuild{
            .id = fid,
            .name = "$vaction",
            .line = self.lineOf(blk.span),
            .end_line = self.endLineOf(blk.span),
            .param_count = 1,
            .ret = .void_ret,
            .is_top_level = true,
            .uses_module = true,
        };
        try fb.pushScope(self.arena, false);
        const st_lid = try fb.allocLocal(self.arena, "$st", true);
        try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });

        const prev_fn = self.cur_fn;
        const prev_mut = self.allow_view_mutation;
        self.cur_fn = &fb;
        self.allow_view_mutation = allow_mut;
        defer {
            self.cur_fn = prev_fn;
            self.allow_view_mutation = prev_mut;
        }

        var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        for (blk.stmts) |s| try self.lowerStmt(s, &stmts);
        if (blk.tail) |t| {
            const te = try self.lowerExpr(t, null);
            try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
        }
        try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .return_void });
        _ = fb.popScope();

        self.functions.items[fid] = .{
            .id = fid,
            .name = "$vaction",
            .line = fb.line,
            .end_line = fb.end_line,
            .param_count = 1,
            .locals = try fb.locals.toOwnedSlice(self.arena),
            .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
            .uses_module = true,
            .is_top_level = true,
            .ret_is_fallible = false,
            .ret_has_value = false,
            .body = try stmts.toOwnedSlice(self.arena),
        };
        return fid;
    }

    fn lowerStore(self: *LowerCtx, sm: *StoreMeta) LowerError!ir.StoreInfo {
        var states_ir: std.ArrayListUnmanaged(ir.StoreState) = .empty;
        for (sm.states.items, 0..) |st, index| {
            const init_ir = try self.lowerExpr(st.init, st.ty);
            if (!self.types.canAssign(st.ty, init_ir.ty)) {
                return self.failFmt(st.span, "state '{s}' initial value type mismatch", .{st.name});
            }
            try states_ir.append(self.arena, .{
                .mask = if (index < 32) @as(u32, 1) << @intCast(index) else effects.all,
                .name = st.name,
                .line = self.lineOf(st.span),
                .init = init_ir,
            });
        }

        const prev_store = self.cur_store;
        self.cur_store = sm;
        defer self.cur_store = prev_store;

        // Lower derives and collect derive->derive dependency edges for DAG cycle detection + topo sort
        const num_derives = sm.derives.items.len;
        const dep_lists = try self.arena.alloc(std.ArrayListUnmanaged(usize), num_derives);
        for (dep_lists) |*dl| dl.* = .empty;

        for (sm.derives.items, 0..) |*dv, di| {
            self.in_derive = true;
            self.cur_derive_deps = &dep_lists[di];
            defer {
                self.in_derive = false;
                self.cur_derive_deps = null;
            }
            const d_block = ast.Block{
                .span = dv.value.span,
                .stmts = &.{},
                .tail = dv.value,
            };
            const d_ret: types_mod.ReturnKind = if (dv.has_ann) .{ .single = dv.ty } else blk: {
                // Infer derive type via temporary probe
                var probe_fb = FnBuild{
                    .id = dv.func_id,
                    .name = dv.name,
                    .line = self.lineOf(dv.span),
                    .end_line = self.endLineOf(dv.span),
                    .param_count = 0,
                    .ret = .void_ret,
                    .is_top_level = true,
                };
                try probe_fb.pushScope(self.arena, false);
                const prev_fn = self.cur_fn;
                self.cur_fn = &probe_fb;
                const probe_e = try self.lowerExpr(dv.value, null);
                self.cur_fn = prev_fn;
                dv.ty = probe_e.ty;
                break :blk .{ .single = dv.ty };
            };
            const dfn = try self.lowerFn(dv.func_id, dv.name, &.{}, &.{}, d_ret, d_block, true, null);
            self.functions.items[dv.func_id] = dfn;
        }

        // Topological sort + cycle check on derives (0 = unvisited, 1 = visiting, 2 = visited)
        const colors = try self.arena.alloc(u8, num_derives);
        @memset(colors, 0);
        var topo_order: std.ArrayListUnmanaged(usize) = .empty;
        for (0..num_derives) |i| {
            if (colors[i] == 0) {
                try self.topoVisitDerive(sm, i, dep_lists, colors, &topo_order);
            }
        }
        var derives_ir: std.ArrayListUnmanaged(ir.StoreDerive) = .empty;
        for (topo_order.items) |di| {
            const dv = sm.derives.items[di];
            const info = effects.Analysis.analyze(states_ir.items, derives_ir.items, self.functions.items[dv.func_id]);
            try derives_ir.append(self.arena, .{
                .read_mask = info.reads,
                .name = dv.name,
                .line = self.lineOf(dv.span),
                .func_id = dv.func_id,
            });
        }

        // Lower lifecycle & event handlers
        var handlers_ir: std.ArrayListUnmanaged(ir.StoreHandler) = .empty;
        for (sm.handlers.items) |h| {
            var triggers: std.ArrayListUnmanaged(ir.StoreTrigger) = .empty;
            for (h.triggers) |tr| {
                switch (tr) {
                    .mount => try triggers.append(self.arena, .mount),
                    .unmount => try triggers.append(self.arena, .unmount),
                    .event_path => |ep| {
                        if (ep.qualifier) |q| {
                            if (std.mem.eql(u8, q, "editor")) {
                                const ek: ir.EditorEventKind = if (std.mem.eql(u8, ep.name, "buffer_changed"))
                                    .buffer_changed
                                else if (std.mem.eql(u8, ep.name, "cursor_moved"))
                                    .cursor_moved
                                else if (std.mem.eql(u8, ep.name, "diagnostics_changed"))
                                    .diagnostics_changed
                                else
                                    return self.failFmt(h.span, "unknown editor event 'editor.{s}'", .{ep.name});
                                try triggers.append(self.arena, .{ .editor_event = ek });
                            } else {
                                return self.failFmt(h.span, "unknown event qualifier '{s}'", .{q});
                            }
                        } else {
                            const em = self.extern_event_map.get(ep.name) orelse {
                                return self.failFmt(h.span, "unknown extern event '{s}'", .{ep.name});
                            };
                            try triggers.append(self.arena, .{ .extern_event = .{
                                .extern_id = em.extern_id,
                                .event_idx = em.event_idx,
                            } });
                        }
                    },
                }
            }
            const hfn = try self.lowerFn(h.func_id, "$on", &.{}, &.{}, .void_ret, h.body, true, null);
            self.functions.items[h.func_id] = hfn;
            try handlers_ir.append(self.arena, .{
                .func_id = h.func_id,
                .triggers = try triggers.toOwnedSlice(self.arena),
            });
        }

        // Lower store actions
        var actions_ir: std.ArrayListUnmanaged(ir.StoreAction) = .empty;
        for (sm.actions.items) |ac| {
            const afn = try self.lowerFn(ac.func_id, ac.name, ac.decl.params, ac.params, ac.ret, ac.decl.body, true, null);
            self.functions.items[ac.func_id] = afn;
            const info = effects.Analysis.analyze(states_ir.items, derives_ir.items, afn);
            try actions_ir.append(self.arena, .{
                .can_throw = info.can_throw,
                .write_mask = info.writes,
                .name = ac.name,
                .func_id = ac.func_id,
            });
        }

        return .{
            .id = sm.id,
            .name = sm.name,
            .is_exported = sm.is_exported,
            .states = try states_ir.toOwnedSlice(self.arena),
            .derives = try derives_ir.toOwnedSlice(self.arena),
            .handlers = try handlers_ir.toOwnedSlice(self.arena),
            .actions = try actions_ir.toOwnedSlice(self.arena),
        };
    }

    fn topoVisitDerive(
        self: *LowerCtx,
        sm: *const StoreMeta,
        idx: usize,
        dep_lists: []const std.ArrayListUnmanaged(usize),
        colors: []u8,
        out: *std.ArrayListUnmanaged(usize),
    ) LowerError!void {
        colors[idx] = 1;
        for (dep_lists[idx].items) |dep| {
            if (colors[dep] == 1) {
                return self.failFmt(sm.derives.items[idx].span, "cyclic derive dependency involving '{s}'", .{sm.derives.items[dep].name});
            }
            if (colors[dep] == 0) {
                try self.topoVisitDerive(sm, dep, dep_lists, colors, out);
            }
        }
        colors[idx] = 2;
        try out.append(self.arena, idx);
    }

    fn resolveType(self: *LowerCtx, te: ast.TypeExpr) LowerError!TypeId {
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

    fn resolveReturnSig(self: *LowerCtx, sig: ast.ReturnSig) LowerError!types_mod.ReturnKind {
        return switch (sig) {
            .void_ret => .void_ret,
            .single => |t| .{ .single = try self.resolveType(t) },
            .fallible => |maybe_t| .{ .fallible = if (maybe_t) |t| try self.resolveType(t) else null },
        };
    }

    fn lowerFn(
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

    fn hasAnyActiveDefer(self: *const LowerCtx) bool {
        const fb = self.cur_fn orelse return false;
        for (fb.scopes.items) |sc| {
            if (sc.defers.items.len > 0) return true;
        }
        return false;
    }

    fn emitScopeDefers(self: *LowerCtx, target_scope_idx: usize, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
        const fb = self.cur_fn orelse return;
        const prev_in_defer = fb.in_defer;
        fb.in_defer = true;
        defer fb.in_defer = prev_in_defer;

        var si: usize = fb.scopes.items.len;
        while (si > target_scope_idx) {
            si -= 1;
            const defers = fb.scopes.items[si].defers.items;
            var di: usize = defers.len;
            while (di > 0) {
                di -= 1;
                try self.lowerStmt(defers[di].*, out);
            }
        }
    }

    fn lowerStmt(self: *LowerCtx, s: ast.Stmt, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
        const fb = self.cur_fn orelse return self.fail(s.span, "statement outside function");
        const line = self.lineOf(s.span);

        switch (s.kind) {
            .binding => |b| {
                if (b.second) |sec| {
                    try self.lowerPairBinding(b.is_const, b.first, sec, b.value, line, out);
                } else {
                    try self.lowerSingleBinding(b.is_const, b.first, b.value, line, out);
                }
            },
            .assign => |as| try self.lowerAssign(as.target, as.op, as.value, s.span, line, out),
            .defer_stmt => |inner| {
                if (fb.in_defer) {
                    return self.fail(s.span, "nested 'defer' inside a defer block is not allowed");
                }
                try fb.currentScope().defers.append(self.arena, inner);
            },
            .return_stmt => |r| {
                if (fb.in_defer) {
                    return self.fail(s.span, "'return' is not allowed inside 'defer'");
                }
                try self.lowerReturn(r.first, r.second, s.span, line, out);
            },
            .break_stmt => {
                if (fb.in_defer) return self.fail(s.span, "'break' is not allowed inside 'defer'");
                const loop_idx = self.findEnclosingLoopScope() orelse return self.fail(s.span, "'break' outside loop");
                try self.emitScopeDefers(loop_idx, out);
                const close_id = self.firstCapturedLocalFrom(loop_idx);
                try out.append(self.arena, .{ .line = line, .kind = .{ .break_stmt = .{ .close_from_local = close_id } } });
            },
            .continue_stmt => {
                if (fb.in_defer) return self.fail(s.span, "'continue' is not allowed inside 'defer'");
                const loop_idx = self.findEnclosingLoopScope() orelse return self.fail(s.span, "'continue' outside loop");
                try self.emitScopeDefers(loop_idx, out);
                const close_id = self.firstCapturedLocalFrom(loop_idx);
                try out.append(self.arena, .{ .line = line, .kind = .{ .continue_stmt = .{ .close_from_local = close_id } } });
            },
            .if_stmt => |ifs| try self.lowerIfStmt(ifs.cond, ifs.then_block, ifs.else_branch, line, out),
            .while_stmt => |ws| {
                const cond = try self.lowerExpr(ws.cond, types_mod.ty_bool);
                if (cond.ty != types_mod.ty_bool) {
                    return self.fail(ws.cond.span, "'while' condition must be Bool");
                }
                try fb.pushScope(self.arena, true);
                var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (ws.body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
                if (ws.body.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                if (!stmtsAlwaysExit(body_stmts.items)) {
                    try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
                }
                _ = fb.popScope();
                try out.append(self.arena, .{ .line = line, .kind = .{ .while_stmt = .{
                    .cond = cond,
                    .body = try body_stmts.toOwnedSlice(self.arena),
                } } });
            },
            .for_stmt => |fs| try self.lowerForStmt(fs.var_a, fs.var_b, fs.iter, fs.body, line, out),
            .block_stmt => |blk| {
                try fb.pushScope(self.arena, false);
                const sc_idx = fb.scopes.items.len - 1;
                var inner: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (blk.stmts) |bs| try self.lowerStmt(bs, &inner);
                if (blk.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try inner.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                if (!stmtsAlwaysExit(inner.items)) {
                    try self.emitScopeDefers(sc_idx, &inner);
                }
                const close_id = self.firstCapturedLocalFrom(sc_idx);
                _ = fb.popScope();
                try out.append(self.arena, .{ .line = line, .kind = .{ .block = .{
                    .stmts = try inner.toOwnedSlice(self.arena),
                    .close_from_local = close_id,
                } } });
            },
            .expr_stmt => |e| {
                // Reject calling a fallible function as bare statement without handling err!
                if (try self.checkCallReturnKind(e)) |rk| {
                    if (rk == .fallible) {
                        return self.fail(e.span, "fallible call result must be bound (`const v, err = ...` or `try ...`)");
                    }
                }
                const lowered = try self.lowerExpr(e, null);
                try out.append(self.arena, .{ .line = line, .kind = .{ .expr_stmt = lowered } });
            },
        }
    }

    fn lowerSingleBinding(
        self: *LowerCtx,
        is_const: bool,
        pat: ast.Pattern,
        val_ast: *ast.Expr,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        const fb = self.cur_fn.?;
        // Check if value is a direct call to a fallible function without `try`
        if (try self.checkCallReturnKind(val_ast)) |rk| {
            switch (rk) {
                .fallible => |maybe_v| {
                    if (maybe_v != null) {
                        return self.fail(val_ast.span, "fallible function returns (value, Error?); bind both (`const v, err = ...`) or use `try`");
                    }
                },
                else => {},
            }
        }

        const expected: ?TypeId = if (pat.type_ann) |ta| try self.resolveType(ta) else null;
        const val_ir = try self.lowerExpr(val_ast, expected);
        const final_ty: TypeId = if (expected) |exp| blk: {
            if (!self.types.canAssign(exp, val_ir.ty)) {
                return self.fail(val_ast.span, "binding type mismatch");
            }
            break :blk exp;
        } else blk: {
            if (val_ir.ty == types_mod.ty_none_lit) {
                return self.fail(pat.span, "cannot infer optional type from 'none'; add an explicit type annotation (e.g. `Text?`)");
            }
            if (val_ir.ty == types_mod.ty_void) {
                return self.fail(val_ast.span, "cannot bind a Void expression");
            }
            break :blk val_ir.ty;
        };

        if (pat.name) |name| {
            if (fb.hasLocalInCurrentScope(name)) {
                return self.failFmt(pat.span, "duplicate local variable '{s}' in same scope", .{name});
            }
            const lid = try fb.allocLocal(self.arena, name, is_const);
            try fb.currentScope().vars.append(self.arena, .{
                .name = name,
                .local_id = lid,
                .ty = final_ty,
                .is_const = is_const,
            });
            try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val_ir } } });
        } else {
            try out.append(self.arena, .{ .line = line, .kind = .{ .expr_stmt = val_ir } });
        }
    }

    fn lowerPairBinding(
        self: *LowerCtx,
        is_const: bool,
        first: ast.Pattern,
        second: ast.Pattern,
        val_ast: *ast.Expr,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        const fb = self.cur_fn.?;
        const rk = (try self.checkCallReturnKind(val_ast)) orelse {
            return self.fail(val_ast.span, "pair binding (`const val, err = ...`) requires a call returning `T, Error?`");
        };
        const val_inner_ty: TypeId = switch (rk) {
            .fallible => |maybe_v| maybe_v orelse return self.fail(val_ast.span, "function returns only `Error?`, not a `(value, Error?)` pair"),
            else => return self.fail(val_ast.span, "pair binding requires a fallible function returning `T, Error?`"),
        };

        const call_ir = try self.lowerCallRaw(val_ast, 2);
        const val_opt_ty = try self.types.makeOptional(self.arena, val_inner_ty);
        const err_opt_ty = try self.types.makeOptional(self.arena, types_mod.ty_error);

        var val_lid: ?u32 = null;
        if (first.name) |vname| {
            if (fb.hasLocalInCurrentScope(vname)) {
                return self.failFmt(first.span, "duplicate local variable '{s}'", .{vname});
            }
            const lid = try fb.allocLocal(self.arena, vname, is_const);
            val_lid = lid;
            // Soundness: `val` starts as `T?` until control flow proves `err == none`!
            try fb.currentScope().vars.append(self.arena, .{
                .name = vname,
                .local_id = lid,
                .ty = val_opt_ty,
                .is_const = is_const,
            });
        }

        var err_lid: ?u32 = null;
        if (second.name) |ename| {
            if (fb.hasLocalInCurrentScope(ename)) {
                return self.failFmt(second.span, "duplicate local variable '{s}'", .{ename});
            }
            const lid = try fb.allocLocal(self.arena, ename, is_const);
            err_lid = lid;
            try fb.currentScope().vars.append(self.arena, .{
                .name = ename,
                .local_id = lid,
                .ty = err_opt_ty,
                .is_const = is_const,
            });
        }

        if (val_lid != null and err_lid != null) {
            try fb.currentScope().err_pairs.append(self.arena, .{
                .val_local = val_lid.?,
                .err_local = err_lid.?,
                .narrowed_ty = val_inner_ty,
            });
        }

        try out.append(self.arena, .{ .line = line, .kind = .{ .let_pair = .{
            .val_local = val_lid,
            .err_local = err_lid,
            .call = call_ir,
        } } });
    }

    fn lowerAssign(
        self: *LowerCtx,
        target: *ast.Expr,
        op: ast.AssignOp,
        value: *ast.Expr,
        span: Span,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        // Deep const immutability check!
        if (try self.isTargetConst(target)) {
            return self.fail(target.span, "cannot mutate 'const' binding or deeply immutable value");
        }

        const makeCompound = struct {
            fn build(ctx: *LowerCtx, lhs_ir: *const ir.Expr, rhs_ir: *const ir.Expr, aop: ast.AssignOp, ln: u32, sp: Span) LowerError!*const ir.Expr {
                if (aop == .assign) return rhs_ir;
                if (lhs_ir.ty != types_mod.ty_number or rhs_ir.ty != types_mod.ty_number) {
                    return ctx.fail(sp, "compound arithmetic assignment requires Number operands");
                }
                const bop: ir.BinaryOp = switch (aop) {
                    .assign => unreachable,
                    .add_assign => .add,
                    .sub_assign => .sub,
                    .mul_assign => .mul,
                    .div_assign => .div,
                };
                return ctx.makeExpr(ln, types_mod.ty_number, .{ .binary = .{ .op = bop, .lhs = lhs_ir, .rhs = rhs_ir } });
            }
        }.build;

        switch (target.kind) {
            .ident => |name| {
                const res = try self.resolveIdent(name, target.span);
                switch (res) {
                    .local => |loc| {
                        const rhs_base = try self.lowerExpr(value, if (op == .assign) loc.ty else types_mod.ty_number);
                        const lhs_ir = try self.makeExpr(line, loc.ty, .{ .local = loc.id });
                        const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                        if (!self.types.canAssign(loc.ty, final_rhs.ty)) {
                            return self.failFmt(value.span, "assignment type mismatch for '{s}'", .{name});
                        }
                        try out.append(self.arena, .{ .line = line, .kind = .{ .set_local = .{ .local_id = loc.id, .value = final_rhs } } });
                    },
                    .upval => |uv| {
                        const rhs_base = try self.lowerExpr(value, if (op == .assign) uv.ty else types_mod.ty_number);
                        const lhs_ir = try self.makeExpr(line, uv.ty, .{ .upval = uv.idx });
                        const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                        if (!self.types.canAssign(uv.ty, final_rhs.ty)) {
                            return self.failFmt(value.span, "assignment type mismatch for '{s}'", .{name});
                        }
                        try out.append(self.arena, .{ .line = line, .kind = .{ .set_upval = .{ .upval_idx = uv.idx, .value = final_rhs } } });
                    },
                    .store_state => |ss| {
                        if (self.in_derive) {
                            return self.failFmt(target.span, "cannot mutate store state '{s}' inside 'derive'", .{ss.field});
                        }
                        const rhs_base = try self.lowerExpr(value, if (op == .assign) ss.ty else types_mod.ty_number);
                        const lhs_ir = try self.makeExpr(line, ss.ty, .{ .store_get = .{ .store_name = ss.store_name, .field = ss.field } });
                        const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                        if (!self.types.canAssign(ss.ty, final_rhs.ty)) {
                            return self.failFmt(value.span, "assignment type mismatch for store state '{s}'", .{ss.field});
                        }
                        try out.append(self.arena, .{ .line = line, .kind = .{ .store_set = .{
                            .store_name = ss.store_name,
                            .field = ss.field,
                            .value = final_rhs,
                        } } });
                    },
                    .view_state => |vs| {
                        if (!self.allow_view_mutation) {
                            return self.failFmt(target.span, "cannot mutate view state '{s}' during render or derive; mutate inside on:* or timer", .{vs.field});
                        }
                        const rhs_base = try self.lowerExpr(value, if (op == .assign) vs.ty else types_mod.ty_number);
                        const st_ref = try self.resolveViewSpecial("$st", target.span, line);
                        const lhs_ir = try self.makeExpr(line, vs.ty, .{ .field_get = .{ .object = st_ref, .field = vs.field } });
                        const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                        if (!self.types.canAssign(vs.ty, final_rhs.ty)) {
                            return self.failFmt(value.span, "assignment type mismatch for view state '{s}'", .{vs.field});
                        }
                        try out.append(self.arena, .{ .line = line, .kind = .{ .view_state_set = .{
                            .state_obj = st_ref,
                            .field = vs.field,
                            .value = final_rhs,
                        } } });
                    },
                    else => return self.failFmt(target.span, "cannot assign to '{s}'", .{name}),
                }
            },
            .field => |fld| {
                const obj_ir = try self.lowerExpr(fld.object, null);
                const sidx = switch (self.types.get(obj_ir.ty)) {
                    .struct_ty => |si| si,
                    else => return self.fail(fld.object.span, "field assignment requires a struct"),
                };
                const sdef = &self.types.structs.items[sidx];
                const fidx = sdef.findField(fld.name) orelse return self.failFmt(target.span, "unknown field '{s}' on struct '{s}'", .{ fld.name, sdef.name });
                const fty = sdef.fields[fidx].ty;
                const rhs_base = try self.lowerExpr(value, if (op == .assign) fty else types_mod.ty_number);
                const lhs_ir = try self.makeExpr(line, fty, .{ .field_get = .{ .object = obj_ir, .field = fld.name } });
                const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                if (!self.types.canAssign(fty, final_rhs.ty)) {
                    return self.failFmt(value.span, "field '{s}' assignment type mismatch", .{fld.name});
                }
                try out.append(self.arena, .{ .line = line, .kind = .{ .set_field = .{ .object = obj_ir, .field = fld.name, .value = final_rhs } } });
                const mroot = try self.findMutatedRoot(target);
                try self.emitRootDirty(mroot, target.span, line, out);
            },
            .index => |ix| {
                const obj_ir = try self.lowerExpr(ix.object, null);
                switch (self.types.get(obj_ir.ty)) {
                    .list => |elem_ty| {
                        const idx_ir = try self.lowerExpr(ix.idx, types_mod.ty_number);
                        if (idx_ir.ty != types_mod.ty_number) return self.fail(ix.idx.span, "List index must be Number");
                        const rhs_base = try self.lowerExpr(value, if (op == .assign) elem_ty else types_mod.ty_number);
                        const lhs_ir = try self.makeExpr(line, elem_ty, .{ .list_get_checked = .{ .list = obj_ir, .index = idx_ir } });
                        const final_rhs = try makeCompound(self, lhs_ir, rhs_base, op, line, span);
                        if (!self.types.canAssign(elem_ty, final_rhs.ty)) {
                            return self.fail(value.span, "List element assignment type mismatch");
                        }
                        try out.append(self.arena, .{ .line = line, .kind = .{ .set_list_idx = .{
                            .list = obj_ir,
                            .index = idx_ir,
                            .value = final_rhs,
                        } } });
                        const mroot = try self.findMutatedRoot(target);
                        try self.emitRootDirty(mroot, target.span, line, out);
                    },
                    .map => |mt| {
                        const key_ir = try self.lowerExpr(ix.idx, mt.key);
                        if (!self.types.canAssign(mt.key, key_ir.ty)) return self.fail(ix.idx.span, "Map key type mismatch");
                        if (op != .assign) return self.fail(span, "compound assignment is not allowed on Map entries (keys may be absent)");
                        const rhs_base = try self.lowerExpr(value, mt.val);
                        if (!self.types.canAssign(mt.val, rhs_base.ty)) return self.fail(value.span, "Map value type mismatch");
                        try out.append(self.arena, .{ .line = line, .kind = .{ .set_map_idx = .{
                            .map = obj_ir,
                            .key = key_ir,
                            .value = rhs_base,
                            .key_is_number = mt.key == types_mod.ty_number,
                        } } });
                        const mroot = try self.findMutatedRoot(target);
                        try self.emitRootDirty(mroot, target.span, line, out);
                    },
                    else => return self.fail(ix.object.span, "index assignment requires List or Map"),
                }
            },
            else => return self.fail(target.span, "invalid assignment target"),
        }
    }

    const MutatedRoot = union(enum) {
        none,
        store_state: struct { store_name: []const u8, field: []const u8, ty: TypeId },
        view_state: struct { field: []const u8, ty: TypeId },
    };

    fn findMutatedRoot(self: *LowerCtx, expr: *const ast.Expr) LowerError!MutatedRoot {
        return switch (expr.kind) {
            .ident => |name| blk: {
                if (std.mem.eql(u8, name, "editor") or self.store_map.contains(name)) break :blk .none;
                const res = try self.resolveIdent(name, expr.span);
                break :blk switch (res) {
                    .store_state => |ss| .{ .store_state = .{ .store_name = ss.store_name, .field = ss.field, .ty = ss.ty } },
                    .view_state => |vs| .{ .view_state = .{ .field = vs.field, .ty = vs.ty } },
                    else => .none,
                };
            },
            .field => |f| try self.findMutatedRoot(f.object),
            .index => |i| try self.findMutatedRoot(i.object),
            else => .none,
        };
    }

    fn emitRootDirty(
        self: *LowerCtx,
        root: MutatedRoot,
        span: Span,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        switch (root) {
            .none => {},
            .store_state => |ss| {
                const cur_val = try self.makeExpr(line, ss.ty, .{ .store_get = .{
                    .store_name = ss.store_name,
                    .field = ss.field,
                } });
                try out.append(self.arena, .{ .line = line, .kind = .{ .store_set = .{
                    .store_name = ss.store_name,
                    .field = ss.field,
                    .value = cur_val,
                } } });
            },
            .view_state => |vs| {
                const st_ref = try self.resolveViewSpecial("$st", span, line);
                const cur_val = try self.makeExpr(line, vs.ty, .{ .field_get = .{
                    .object = st_ref,
                    .field = vs.field,
                } });
                try out.append(self.arena, .{ .line = line, .kind = .{ .view_state_set = .{
                    .state_obj = st_ref,
                    .field = vs.field,
                    .value = cur_val,
                } } });
            },
        }
    }

    fn isTargetConst(self: *LowerCtx, expr: *const ast.Expr) LowerError!bool {
        return switch (expr.kind) {
            .ident => |name| blk: {
                if (std.mem.eql(u8, name, "editor")) break :blk true;
                if (self.store_map.contains(name)) break :blk true;
                const res = try self.resolveIdent(name, expr.span);
                break :blk switch (res) {
                    .local => |l| l.is_const,
                    .upval => |u| u.is_const,
                    .store_state => self.in_derive,
                    .view_state => !self.allow_view_mutation,
                    .store_derive, .view_prop, .module_const, .module_fn => true,
                };
            },
            .field => |f| try self.isTargetConst(f.object),
            .index => |i| try self.isTargetConst(i.object),
            else => true,
        };
    }

    fn lowerReturn(
        self: *LowerCtx,
        first: ?*ast.Expr,
        second: ?*ast.Expr,
        span: Span,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        const fb = self.cur_fn.?;
        switch (fb.ret) {
            .void_ret => {
                if (first != null or second != null) {
                    return self.fail(span, "Void function cannot return a value");
                }
                try self.emitScopeDefers(0, out);
                try out.append(self.arena, .{ .line = line, .kind = .return_void });
            },
            .single => |ret_ty| {
                if (first == null or second != null) {
                    return self.fail(span, "expected exactly 1 return value");
                }
                const val_ir = try self.lowerExpr(first.?, ret_ty);
                if (!self.types.canAssign(ret_ty, val_ir.ty)) {
                    return self.fail(first.?.span, "return value type mismatch");
                }
                if (self.hasAnyActiveDefer()) {
                    const tmp = try fb.allocLocal(self.arena, "$ret", true);
                    try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = tmp, .value = val_ir } } });
                    try self.emitScopeDefers(0, out);
                    const ref = try self.makeExpr(line, val_ir.ty, .{ .local = tmp });
                    try out.append(self.arena, .{ .line = line, .kind = .{ .return_one = ref } });
                } else {
                    try out.append(self.arena, .{ .line = line, .kind = .{ .return_one = val_ir } });
                }
            },
            .fallible => |maybe_val_ty| {
                if (maybe_val_ty) |val_ty| {
                    if (first == null or second == null) {
                        return self.fail(span, "function returning `T, Error?` must return two values (`return val, none` or `return none, err`)");
                    }
                    const val_opt = try self.types.makeOptional(self.arena, val_ty);
                    const err_opt = try self.types.makeOptional(self.arena, types_mod.ty_error);
                    const v_ir = try self.lowerExpr(first.?, val_opt);
                    const e_ir = try self.lowerExpr(second.?, err_opt);

                    // Coupled soundness check!
                    if (e_ir.ty == types_mod.ty_none_lit) {
                        if (!self.types.canAssign(val_ty, v_ir.ty)) {
                            return self.fail(first.?.span, "when returning `none` error, the first return value must be a valid non-none value");
                        }
                    } else if (v_ir.ty == types_mod.ty_none_lit) {
                        if (e_ir.ty != types_mod.ty_error) {
                            return self.fail(second.?.span, "when returning `none` value, the second return value must be a non-none `Error`");
                        }
                    } else {
                        return self.fail(span, "coupled return requires either `return val, none` or `return none, err`");
                    }

                    if (self.hasAnyActiveDefer()) {
                        const tv = try fb.allocLocal(self.arena, "$ret_v", true);
                        const te = try fb.allocLocal(self.arena, "$ret_e", true);
                        try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = tv, .value = v_ir } } });
                        try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = te, .value = e_ir } } });
                        try self.emitScopeDefers(0, out);
                        const rv = try self.makeExpr(line, v_ir.ty, .{ .local = tv });
                        const re = try self.makeExpr(line, e_ir.ty, .{ .local = te });
                        try out.append(self.arena, .{ .line = line, .kind = .{ .return_pair = .{ .first = rv, .second = re } } });
                    } else {
                        try out.append(self.arena, .{ .line = line, .kind = .{ .return_pair = .{ .first = v_ir, .second = e_ir } } });
                    }
                } else {
                    if (first == null or second != null) {
                        return self.fail(span, "function returning `Error?` must return 1 value (`none` or `Error`)");
                    }
                    const err_opt = try self.types.makeOptional(self.arena, types_mod.ty_error);
                    const e_ir = try self.lowerExpr(first.?, err_opt);
                    if (!self.types.canAssign(err_opt, e_ir.ty)) {
                        return self.fail(first.?.span, "expected `Error` or `none`");
                    }
                    if (self.hasAnyActiveDefer()) {
                        const te = try fb.allocLocal(self.arena, "$ret_e", true);
                        try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = te, .value = e_ir } } });
                        try self.emitScopeDefers(0, out);
                        const re = try self.makeExpr(line, e_ir.ty, .{ .local = te });
                        try out.append(self.arena, .{ .line = line, .kind = .{ .return_one = re } });
                    } else {
                        try out.append(self.arena, .{ .line = line, .kind = .{ .return_one = e_ir } });
                    }
                }
            },
        }
    }

    const ErrCheckKind = enum { ne_none, eq_none };
    const ErrCheckMatch = struct {
        kind: ErrCheckKind,
        err_local: u32,
        pair: ?ErrPair,
    };

    fn detectErrNoneCheck(self: *const LowerCtx, cond: *const ast.Expr) ?ErrCheckMatch {
        const fb = self.cur_fn orelse return null;
        const bin = switch (cond.kind) {
            .binary => |b| b,
            else => return null,
        };
        const kind: ErrCheckKind = switch (bin.op) {
            .ne => .ne_none,
            .eq => .eq_none,
            else => return null,
        };
        const ident_name: []const u8 = blk: {
            if (bin.lhs.kind == .ident and bin.rhs.kind == .none_lit) break :blk bin.lhs.kind.ident;
            if (bin.rhs.kind == .ident and bin.lhs.kind == .none_lit) break :blk bin.rhs.kind.ident;
            return null;
        };
        const v = fb.lookupLocal(ident_name) orelse return null;
        if (!self.types.isOptional(v.ty)) return null;

        // Check if this local is the error slot of a coupled `(val, err)` pair!
        var found_pair: ?ErrPair = null;
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            for (fb.scopes.items[si].err_pairs.items) |ep| {
                if (ep.err_local == v.local_id) {
                    found_pair = ep;
                    break;
                }
            }
            if (found_pair != null) break;
        }
        return .{ .kind = kind, .err_local = v.local_id, .pair = found_pair };
    }

    fn narrowLocalInCurrentOrParent(self: *LowerCtx, local_id: u32, new_ty: TypeId) void {
        const fb = self.cur_fn orelse return;
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            for (fb.scopes.items[si].vars.items) |*v| {
                if (v.local_id == local_id) {
                    v.ty = new_ty;
                    return;
                }
            }
        }
    }

    fn findLocalType(self: *const LowerCtx, local_id: u32) ?TypeId {
        const fb = self.cur_fn orelse return null;
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            for (fb.scopes.items[si].vars.items) |v| {
                if (v.local_id == local_id) return v.ty;
            }
        }
        return null;
    }

    fn lowerIfStmt(
        self: *LowerCtx,
        cond: ast.IfCond,
        then_blk: ast.Block,
        else_branch: ?ast.ElseBranch,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        const fb = self.cur_fn.?;
        switch (cond) {
            .let_bind => |lb| {
                const val_ir = try self.lowerExpr(lb.value, null);
                const inner_ty = self.types.unwrapOptional(val_ir.ty) orelse {
                    return self.fail(lb.value.span, "'if let' requires an optional `T?` expression");
                };
                const tmp = try fb.allocLocal(self.arena, lb.name, true);
                try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = tmp, .value = val_ir } } });
                const ref = try self.makeExpr(line, val_ir.ty, .{ .local = tmp });
                const none_e = try self.makeExpr(line, types_mod.ty_none_lit, .none_lit);
                const ne_cond = try self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = ref, .rhs = none_e } });

                try fb.pushScope(self.arena, false);
                try fb.currentScope().vars.append(self.arena, .{
                    .name = lb.name,
                    .local_id = tmp,
                    .ty = inner_ty,
                    .is_const = true,
                });
                var then_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (then_blk.stmts) |bs| try self.lowerStmt(bs, &then_stmts);
                if (then_blk.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try then_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                if (!stmtsAlwaysExit(then_stmts.items)) {
                    try self.emitScopeDefers(fb.scopes.items.len - 1, &then_stmts);
                }
                _ = fb.popScope();

                var else_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                if (else_branch) |eb| try self.lowerElseBranch(eb, &else_stmts);

                try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                    .cond = ne_cond,
                    .then_stmts = try then_stmts.toOwnedSlice(self.arena),
                    .else_stmts = try else_stmts.toOwnedSlice(self.arena),
                } } });
            },
            .expr => |cond_ast| {
                const err_chk = self.detectErrNoneCheck(cond_ast);
                const cond_ir = try self.lowerExpr(cond_ast, types_mod.ty_bool);
                if (cond_ir.ty != types_mod.ty_bool) {
                    return self.fail(cond_ast.span, "'if' condition must be Bool");
                }

                // Save original types before narrowing for `then` branch
                var saved_err_ty: ?TypeId = null;
                var saved_val_ty: ?TypeId = null;
                if (err_chk) |ec| {
                    saved_err_ty = self.findLocalType(ec.err_local);
                    if (ec.pair) |p| saved_val_ty = self.findLocalType(p.val_local);

                    if (ec.kind == .ne_none) {
                        if (saved_err_ty) |et| {
                            if (self.types.unwrapOptional(et)) |inner| {
                                self.narrowLocalInCurrentOrParent(ec.err_local, inner);
                            }
                        }
                    } else {
                        if (ec.pair) |p| self.narrowLocalInCurrentOrParent(p.val_local, p.narrowed_ty);
                    }
                }

                try fb.pushScope(self.arena, false);
                var then_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (then_blk.stmts) |bs| try self.lowerStmt(bs, &then_stmts);
                if (then_blk.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try then_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                if (!stmtsAlwaysExit(then_stmts.items)) {
                    try self.emitScopeDefers(fb.scopes.items.len - 1, &then_stmts);
                }
                _ = fb.popScope();

                // Restore before `else` branch
                if (err_chk) |ec| {
                    if (saved_err_ty) |et| self.narrowLocalInCurrentOrParent(ec.err_local, et);
                    if (ec.pair) |p| {
                        if (saved_val_ty) |vt| self.narrowLocalInCurrentOrParent(p.val_local, vt);
                    }
                    // Inside `else` of `if err != none`, `val` is narrowed to `T`!
                    if (ec.kind == .ne_none) {
                        if (ec.pair) |p| self.narrowLocalInCurrentOrParent(p.val_local, p.narrowed_ty);
                    } else {
                        if (saved_err_ty) |et| {
                            if (self.types.unwrapOptional(et)) |inner| {
                                self.narrowLocalInCurrentOrParent(ec.err_local, inner);
                            }
                        }
                    }
                }

                var else_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                if (else_branch) |eb| try self.lowerElseBranch(eb, &else_stmts);

                // Restore after `else`, then apply post-if narrowing if `then` definitely exited!
                if (err_chk) |ec| {
                    if (saved_err_ty) |et| self.narrowLocalInCurrentOrParent(ec.err_local, et);
                    if (ec.pair) |p| {
                        if (saved_val_ty) |vt| self.narrowLocalInCurrentOrParent(p.val_local, vt);
                    }
                    if (ec.kind == .ne_none and stmtsAlwaysExit(then_stmts.items)) {
                        if (ec.pair) |p| self.narrowLocalInCurrentOrParent(p.val_local, p.narrowed_ty);
                    }
                }

                try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                    .cond = cond_ir,
                    .then_stmts = try then_stmts.toOwnedSlice(self.arena),
                    .else_stmts = try else_stmts.toOwnedSlice(self.arena),
                } } });
            },
        }
    }

    fn lowerElseBranch(self: *LowerCtx, eb: ast.ElseBranch, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
        const fb = self.cur_fn.?;
        switch (eb) {
            .block => |blk| {
                try fb.pushScope(self.arena, false);
                for (blk.stmts) |bs| try self.lowerStmt(bs, out);
                if (blk.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try out.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                try self.emitScopeDefers(fb.scopes.items.len - 1, out);
                _ = fb.popScope();
            },
            .else_if => |s| try self.lowerStmt(s.*, out),
        }
    }

    fn lowerForStmt(
        self: *LowerCtx,
        var_a: []const u8,
        var_b: ?[]const u8,
        iter_ast: *ast.Expr,
        body: ast.Block,
        line: u32,
        out: *std.ArrayListUnmanaged(ir.Stmt),
    ) LowerError!void {
        const fb = self.cur_fn.?;
        // Range loop: `for i in a..b` or `a..=b`
        if (iter_ast.kind == .binary and (iter_ast.kind.binary.op == .range_excl or iter_ast.kind.binary.op == .range_incl)) {
            if (var_b != null) return self.fail(iter_ast.span, "range loop accepts only 1 loop variable");
            const bin = iter_ast.kind.binary;
            const start_ir = try self.lowerExpr(bin.lhs, types_mod.ty_number);
            const end_ir = try self.lowerExpr(bin.rhs, types_mod.ty_number);
            if (start_ir.ty != types_mod.ty_number or end_ir.ty != types_mod.ty_number) {
                return self.fail(iter_ast.span, "range bounds must be Number");
            }
            try fb.pushScope(self.arena, true);
            const idx_lid = try fb.allocLocal(self.arena, var_a, true);
            fb.currentScope().loop_var_locals[0] = idx_lid;
            try fb.currentScope().vars.append(self.arena, .{
                .name = var_a,
                .local_id = idx_lid,
                .ty = types_mod.ty_number,
                .is_const = true,
            });
            var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            for (body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
            if (body.tail) |t| {
                const te = try self.lowerExpr(t, null);
                try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
            _ = fb.popScope();
            const captured = fb.locals.items[idx_lid].is_captured;
            try out.append(self.arena, .{ .line = line, .kind = .{ .for_range = .{
                .idx_local = idx_lid,
                .start = start_ir,
                .end_val = end_ir,
                .inclusive = bin.op == .range_incl,
                .captures_loop_var = captured,
                .body = try body_stmts.toOwnedSlice(self.arena),
            } } });
            return;
        }

        const iter_ir = try self.lowerExpr(iter_ast, null);
        switch (self.types.get(iter_ir.ty)) {
            .list => |elem_ty| {
                try fb.pushScope(self.arena, true);
                var idx_lid: ?u32 = null;
                var item_lid: u32 = undefined;
                if (var_b) |item_name| {
                    idx_lid = try fb.allocLocal(self.arena, var_a, true);
                    item_lid = try fb.allocLocal(self.arena, item_name, true);
                    fb.currentScope().loop_var_locals = .{ idx_lid, item_lid };
                    try fb.currentScope().vars.append(self.arena, .{
                        .name = var_a,
                        .local_id = idx_lid.?,
                        .ty = types_mod.ty_number,
                        .is_const = true,
                    });
                    try fb.currentScope().vars.append(self.arena, .{
                        .name = item_name,
                        .local_id = item_lid,
                        .ty = elem_ty,
                        .is_const = true,
                    });
                } else {
                    item_lid = try fb.allocLocal(self.arena, var_a, true);
                    fb.currentScope().loop_var_locals = .{ item_lid, null };
                    try fb.currentScope().vars.append(self.arena, .{
                        .name = var_a,
                        .local_id = item_lid,
                        .ty = elem_ty,
                        .is_const = true,
                    });
                }
                var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
                if (body.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
                _ = fb.popScope();
                const captured = fb.locals.items[item_lid].is_captured or
                    (idx_lid != null and fb.locals.items[idx_lid.?].is_captured);
                try out.append(self.arena, .{ .line = line, .kind = .{ .for_list = .{
                    .idx_local = idx_lid,
                    .item_local = item_lid,
                    .list = iter_ir,
                    .captures_loop_var = captured,
                    .body = try body_stmts.toOwnedSlice(self.arena),
                } } });
            },
            .map => |mt| {
                const vname = var_b orelse return self.fail(iter_ast.span, "Map loop requires `for k, v in map`");
                try fb.pushScope(self.arena, true);
                const k_lid = try fb.allocLocal(self.arena, var_a, true);
                const v_lid = try fb.allocLocal(self.arena, vname, true);
                fb.currentScope().loop_var_locals = .{ k_lid, v_lid };
                try fb.currentScope().vars.append(self.arena, .{ .name = var_a, .local_id = k_lid, .ty = mt.key, .is_const = true });
                try fb.currentScope().vars.append(self.arena, .{ .name = vname, .local_id = v_lid, .ty = mt.val, .is_const = true });
                var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
                if (body.tail) |t| {
                    const te = try self.lowerExpr(t, null);
                    try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
                }
                try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
                _ = fb.popScope();
                const captured = fb.locals.items[k_lid].is_captured or fb.locals.items[v_lid].is_captured;
                try out.append(self.arena, .{ .line = line, .kind = .{ .for_map = .{
                    .key_local = k_lid,
                    .val_local = v_lid,
                    .map = iter_ir,
                    .captures_loop_var = captured,
                    .body = try body_stmts.toOwnedSlice(self.arena),
                } } });
            },
            else => return self.fail(iter_ast.span, "'for' expects a List, Map, or range (`0..n`)"),
        }
    }

    fn findEnclosingLoopScope(self: *const LowerCtx) ?usize {
        const fb = self.cur_fn orelse return null;
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            if (fb.scopes.items[si].is_loop) return si;
        }
        return null;
    }

    fn firstCapturedLocalFrom(self: *const LowerCtx, scope_idx: usize) ?u32 {
        const fb = self.cur_fn orelse return null;
        const start_id = fb.scopes.items[scope_idx].first_local_id;
        for (fb.locals.items[start_id..]) |loc| {
            if (loc.is_captured) return loc.id;
        }
        return null;
    }

    fn checkCallReturnKind(self: *LowerCtx, expr: *const ast.Expr) LowerError!?types_mod.ReturnKind {
        const call = switch (expr.kind) {
            .call => |c| c,
            else => return null,
        };
        if (call.callee.kind == .ident) {
            const name = call.callee.kind.ident;
            if (self.cur_store) |sm| {
                if (sm.findAction(name)) |ac| return ac.ret;
            }
            if (self.fn_map.get(name)) |fm| return fm.ret;
            if (self.extern_fn_map.get(name)) |em| return em.ret;
            if (self.cur_fn) |fb| {
                if (fb.lookupLocal(name)) |v| {
                    if (self.types.get(v.ty) == .fn_ty) return self.types.get(v.ty).fn_ty.ret;
                }
            }
        } else if (call.callee.kind == .field and call.callee.kind.field.object.kind == .ident) {
            const qname = call.callee.kind.field.object.kind.ident;
            if (self.store_map.getPtr(qname)) |sm| {
                if (sm.findAction(call.callee.kind.field.name)) |ac| return ac.ret;
            }
        }
        return null;
    }

    fn lowerCallRaw(self: *LowerCtx, expr: *const ast.Expr, ret_count: u8) LowerError!*const ir.Expr {
        const line = self.lineOf(expr.span);
        const call = switch (expr.kind) {
            .call => |c| c,
            else => return self.fail(expr.span, "expected function call"),
        };

        // Direct extern function call
        if (call.callee.kind == .ident) {
            const name = call.callee.kind.ident;
            if (self.extern_fn_map.get(name)) |efm| {
                if (self.cur_fn) |fb| fb.uses_module = true;
                if (call.args.len != efm.params.len) {
                    return self.failFmt(expr.span, "extern '{s}' expects {d} argument(s), got {d}", .{ name, efm.params.len, call.args.len });
                }
                var args_ir: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                for (call.args, efm.params) |arg, pty| {
                    const ae = try self.lowerExpr(arg.value, pty);
                    if (!self.types.canAssign(pty, ae.ty)) return self.fail(arg.span, "argument type mismatch");
                    try args_ir.append(self.arena, ae);
                }
                const out_ty: TypeId = switch (efm.ret) {
                    .void_ret => types_mod.ty_void,
                    .single => |t| t,
                    .fallible => |maybe_t| maybe_t orelse try self.types.makeOptional(self.arena, types_mod.ty_error),
                };
                return self.makeExpr(line, out_ty, .{ .extern_call = .{
                    .extern_id = efm.extern_id,
                    .fn_idx = efm.fn_idx,
                    .args = try args_ir.toOwnedSlice(self.arena),
                    .ret_count = ret_count,
                    .check_boundary = efm.checked,
                } });
            }
            // Bare store action call inside the store
            if (self.cur_store) |sm| {
                if (sm.findAction(name)) |ac| {
                    if (self.in_derive) return self.failFmt(expr.span, "cannot call store action '{s}' inside 'derive'", .{name});
                    return self.lowerStoreActionCall(sm.name, ac, call.args, ret_count, expr.span, line);
                }
            }
        }

        // Qualified store action call: `MyStore.action(...)`
        if (call.callee.kind == .field and call.callee.kind.field.object.kind == .ident) {
            const qname = call.callee.kind.field.object.kind.ident;
            if (self.store_map.getPtr(qname)) |sm| {
                const aname = call.callee.kind.field.name;
                const ac = sm.findAction(aname) orelse return self.failFmt(call.callee.span, "unknown action '{s}' on store '{s}'", .{ aname, qname });
                if (self.in_derive) return self.failFmt(expr.span, "cannot call store action '{s}.{s}' inside 'derive'", .{ qname, aname });
                return self.lowerStoreActionCall(sm.name, ac, call.args, ret_count, expr.span, line);
            }
        }

        const callee_ir = try self.lowerExpr(call.callee, null);
        const fty = switch (self.types.get(callee_ir.ty)) {
            .fn_ty => |ft| ft,
            else => return self.fail(call.callee.span, "value is not callable"),
        };
        if (call.args.len != fty.params.len) {
            return self.failFmt(expr.span, "expected {d} argument(s), got {d}", .{ fty.params.len, call.args.len });
        }
        var args_ir: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        for (call.args, fty.params) |arg, pty| {
            const ae = try self.lowerExpr(arg.value, pty);
            if (!self.types.canAssign(pty, ae.ty)) {
                return self.fail(arg.span, "argument type mismatch");
            }
            try args_ir.append(self.arena, ae);
        }
        const out_ty: TypeId = switch (fty.ret) {
            .void_ret => types_mod.ty_void,
            .single => |t| t,
            .fallible => |maybe_t| maybe_t orelse try self.types.makeOptional(self.arena, types_mod.ty_error),
        };
        return self.makeExpr(line, out_ty, .{ .call = .{
            .callee = callee_ir,
            .args = try args_ir.toOwnedSlice(self.arena),
            .ret_count = ret_count,
        } });
    }

    fn lowerStoreActionCall(
        self: *LowerCtx,
        store_name: []const u8,
        ac: *const StoreActionMeta,
        args: []const ast.Arg,
        ret_count: u8,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        if (self.cur_fn) |fb| fb.uses_module = true;
        if (args.len != ac.params.len) {
            return self.failFmt(sp, "action '{s}.{s}' expects {d} argument(s), got {d}", .{ store_name, ac.name, ac.params.len, args.len });
        }
        var args_ir: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        for (args, ac.params) |arg, pty| {
            const ae = try self.lowerExpr(arg.value, pty);
            if (!self.types.canAssign(pty, ae.ty)) return self.fail(arg.span, "argument type mismatch");
            try args_ir.append(self.arena, ae);
        }
        const out_ty: TypeId = switch (ac.ret) {
            .void_ret => types_mod.ty_void,
            .single => |t| t,
            .fallible => |maybe_t| maybe_t orelse try self.types.makeOptional(self.arena, types_mod.ty_error),
        };
        return self.makeExpr(line, out_ty, .{ .store_action_call = .{
            .store_name = store_name,
            .action = ac.name,
            .args = try args_ir.toOwnedSlice(self.arena),
            .ret_count = ret_count,
        } });
    }

    fn resolveIdent(self: *LowerCtx, name: []const u8, sp: Span) LowerError!ResolvedIdent {
        if (self.cur_fn) |fb| {
            if (fb.lookupLocal(name)) |v| {
                return .{ .local = .{ .id = v.local_id, .ty = v.ty, .is_const = v.is_const } };
            }
            if (try self.resolveUpvalue(fb, name)) |uv| {
                return .{ .upval = .{ .idx = uv.idx, .ty = uv.ty, .is_const = uv.is_const } };
            }
        }
        if (self.cur_store) |sm| {
            if (sm.findState(name)) |st| {
                if (self.cur_fn) |fb| fb.uses_module = true;
                return .{ .store_state = .{ .store_name = sm.name, .field = st.name, .ty = st.ty } };
            }
            if (sm.findDeriveIdx(name)) |didx| {
                if (self.cur_fn) |fb| fb.uses_module = true;
                if (self.cur_derive_deps) |deps| {
                    try deps.append(self.arena, didx);
                }
                const dv = &sm.derives.items[didx];
                return .{ .store_derive = .{ .store_name = sm.name, .field = dv.name, .ty = dv.ty } };
            }
        }
        if (self.cur_view) |vm| {
            if (vm.findState(name)) |st| {
                return .{ .view_state = .{ .field = st.name, .ty = st.ty } };
            }
            if (vm.findParam(name)) |pr| {
                return .{ .view_prop = .{ .field = name, .ty = pr.ty } };
            }
        }
        if (self.const_map.get(name)) |cm| {
            if (self.cur_fn) |fb| fb.uses_module = true;
            return .{ .module_const = .{ .name = cm.name, .ty = cm.ty } };
        }
        if (self.fn_map.getPtr(name)) |fm| {
            if (self.cur_fn) |fb| fb.uses_module = true;
            return .{ .module_fn = .{ .name = name, .meta = fm } };
        }
        return self.failFmt(sp, "undefined identifier '{s}'", .{name});
    }

    const ResolvedUpval = struct { idx: u32, ty: TypeId, is_const: bool };

    fn resolveUpvalue(self: *LowerCtx, fb: *FnBuild, name: []const u8) LowerError!?ResolvedUpval {
        const parent = fb.parent orelse return null;
        if (parent.lookupLocal(name)) |v| {
            parent.markCaptured(v.local_id);
            const idx = try fb.findOrAddUpval(self.arena, true, v.local_id, v.is_const, name);
            return .{ .idx = idx, .ty = v.ty, .is_const = v.is_const };
        }
        if (try self.resolveUpvalue(parent, name)) |puv| {
            const idx = try fb.findOrAddUpval(self.arena, false, puv.idx, puv.is_const, name);
            return .{ .idx = idx, .ty = puv.ty, .is_const = puv.is_const };
        }
        return null;
    }

    fn makeExpr(self: *LowerCtx, line: u32, ty: TypeId, kind: ir.Expr.Kind) LowerError!*const ir.Expr {
        const node = try self.arena.create(ir.Expr);
        node.* = .{ .line = line, .ty = ty, .kind = kind };
        return node;
    }

    fn lowerExpr(self: *LowerCtx, expr: *const ast.Expr, expected: ?TypeId) LowerError!*const ir.Expr {
        const line = self.lineOf(expr.span);
        switch (expr.kind) {
            .number => |n| return self.makeExpr(line, types_mod.ty_number, .{ .number = n }),
            .string => |s| return self.makeExpr(line, types_mod.ty_text, .{ .string = s }),
            .bool_lit => |b| return self.makeExpr(line, types_mod.ty_bool, .{ .bool_lit = b }),
            .none_lit => return self.makeExpr(line, types_mod.ty_none_lit, .none_lit),
            .ident => |name| {
                const res = try self.resolveIdent(name, expr.span);
                return switch (res) {
                    .local => |l| self.makeExpr(line, l.ty, .{ .local = l.id }),
                    .upval => |u| self.makeExpr(line, u.ty, .{ .upval = u.idx }),
                    .store_state => |ss| self.makeExpr(line, ss.ty, .{ .store_get = .{ .store_name = ss.store_name, .field = ss.field } }),
                    .store_derive => |sd| self.makeExpr(line, sd.ty, .{ .store_get = .{ .store_name = sd.store_name, .field = sd.field } }),
                    .view_state => |vs| blk: {
                        const st_ref = try self.resolveViewSpecial("$st", expr.span, line);
                        break :blk self.makeExpr(line, vs.ty, .{ .field_get = .{ .object = st_ref, .field = vs.field } });
                    },
                    .view_prop => |vp| blk: {
                        const pr_ref = try self.resolveViewSpecial("$props", expr.span, line);
                        break :blk self.makeExpr(line, vp.ty, .{ .field_get = .{ .object = pr_ref, .field = vp.field } });
                    },
                    .module_const => |mc| self.makeExpr(line, mc.ty, .{ .module_get = mc.name }),
                    .module_fn => |mf| self.makeExpr(line, mf.meta.type_id, .{ .module_get = mf.name }),
                };
            },
            .enum_shorthand => |es| return self.lowerEnumShorthand(es.variant, es.args, expected, expr.span, line),
            .unary => |u| return self.lowerUnary(u.op, u.operand, expr.span, line),
            .binary => |b| return self.lowerBinary(b.op, b.lhs, b.rhs, expr.span, line),
            .call => |c| return self.lowerCall(expr, c.callee, c.args, line),
            .field => |f| return self.lowerField(f.object, f.name, expr.span, line),
            .index => |ix| return self.lowerIndex(ix.object, ix.idx, expr.span, line),
            .list_lit => |items| return self.lowerListLit(items, expected, expr.span, line),
            .map_lit => |entries| return self.lowerMapLit(entries, expected, expr.span, line),
            .struct_lit => |sl| return self.lowerStructLit(sl.type_name, sl.fields, expr.span, line),
            .block => |blk| return self.lowerBlockExpr(blk, expected, line),
            .if_expr => |ie| return self.lowerIfExpr(ie.cond, ie.then_block, ie.else_expr, expected, line),
            .match_expr => |me| return self.lowerMatchExpr(me.scrutinee, me.arms, expected, expr.span, line),
            .closure => |cl| return self.lowerClosure(cl.params, cl.ret, cl.body, line),
            .svg_elem => |se| return self.lowerSvgElement(se, expr.span, line),
        }
    }

    fn resolveViewSpecial(self: *LowerCtx, name: []const u8, sp: Span, line: u32) LowerError!*const ir.Expr {
        const res = try self.resolveIdent(name, sp);
        return switch (res) {
            .local => |l| self.makeExpr(line, l.ty, .{ .local = l.id }),
            .upval => |u| self.makeExpr(line, u.ty, .{ .upval = u.idx }),
            else => self.failFmt(sp, "internal view binding '{s}' unavailable", .{name}),
        };
    }

    fn lowerSvgElement(self: *LowerCtx, se: ast.SvgElement, sp: Span, line: u32) LowerError!*const ir.Expr {
        // Composable user-defined view component: `<RuleRow rule={r} />` or `<Card title="Hi">...</Card>`
        if (self.view_map.getPtr(se.tag)) |target_vm| {
            if (self.cur_fn) |fb| fb.uses_module = true;
            var accepts_children = false;
            for (target_vm.decl.params) |p| {
                if (std.mem.eql(u8, p.name, "children")) {
                    accepts_children = true;
                    break;
                }
            }
            if (se.children.len > 0 and !accepts_children) {
                return self.failFmt(sp, "component '<{s}>' does not accept children (declare a 'children: Children' parameter)", .{se.tag});
            }

            var props: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
            for (target_vm.decl.params, target_vm.param_types) |p, pty| {
                var supplied: ?ast.SvgAttr = null;
                for (se.attrs) |a| {
                    if (std.mem.eql(u8, a.name, p.name)) {
                        supplied = a;
                        break;
                    }
                }
                const val_ir = if (supplied) |att| switch (att.value) {
                    .string => |s| try self.makeExpr(line, types_mod.ty_text, .{ .string = s }),
                    .bool_true => try self.makeExpr(line, types_mod.ty_bool, .{ .bool_lit = true }),
                    .expr => |ex| try self.lowerExpr(ex, pty),
                    .handler => |blk| try self.lowerSvgHandlerClosure(blk, null, line),
                } else if (std.mem.eql(u8, p.name, "children"))
                    try self.lowerSvgChildrenFragment(se.children, line)
                else if (p.default) |def|
                    try self.lowerExpr(def, pty)
                else
                    return self.failFmt(sp, "missing required prop '{s}' on <{s}>", .{ p.name, se.tag });

                if (!self.types.canAssign(pty, val_ir.ty)) {
                    return self.failFmt(sp, "prop '{s}' type mismatch on <{s}>", .{ p.name, se.tag });
                }
                try props.append(self.arena, .{ .name = p.name, .value = val_ir });
            }
            return self.makeExpr(line, self.ty_svg_node, .{ .view_call = .{
                .view_name = se.tag,
                .props = try props.toOwnedSlice(self.arena),
            } });
        }

        const is_input = std.mem.eql(u8, se.tag, "input");
        if (is_input) self.cur_view_has_input = true;

        var attr_vals: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
        for (se.attrs) |att| {
            const val_ir: *const ir.Expr = switch (att.value) {
                .string => |s| try self.makeExpr(line, types_mod.ty_text, .{ .string = s }),
                .bool_true => try self.makeExpr(line, types_mod.ty_bool, .{ .bool_lit = true }),
                .expr => |ex| blk: {
                    const exp: ?TypeId = if (is_input and (std.mem.eql(u8, att.name, "value") or
                        std.mem.eql(u8, att.name, "placeholder") or
                        std.mem.eql(u8, att.name, "prompt")))
                        types_mod.ty_text
                    else if (is_input and std.mem.eql(u8, att.name, "debounce"))
                        types_mod.ty_number
                    else
                        null;
                    const lowered = try self.lowerExpr(ex, exp);
                    if (exp) |et| {
                        if (!self.types.canAssign(et, lowered.ty)) {
                            return self.failFmt(att.span, "attribute '{s}' on <{s}> has wrong type", .{ att.name, se.tag });
                        }
                    }
                    break :blk lowered;
                },
                .handler => |blk| blk2: {
                    const param_name: ?[]const u8 = if (is_input and (std.mem.eql(u8, att.name, "on:change") or std.mem.eql(u8, att.name, "on:submit")))
                        "value"
                    else
                        null;
                    break :blk2 try self.lowerSvgHandlerClosure(blk, param_name, line);
                },
            };
            try attr_vals.append(self.arena, .{ .name = att.name, .value = val_ir });
        }

        const fb = self.cur_fn.?;
        const ch_lid = try fb.allocLocal(self.arena, "$ch", false);
        const list_ty = try self.types.makeList(self.arena, self.ty_svg_node);
        const empty_list = try self.makeExpr(line, list_ty, .{ .list_lit = &.{} });
        var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        try stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = ch_lid, .value = empty_list } } });
        const ch_ref = try self.makeExpr(line, list_ty, .{ .local = ch_lid });

        for (se.children) |ch| {
            try self.lowerSvgChild(ch, ch_ref, &stmts);
        }

        const tag_e = try self.makeExpr(line, types_mod.ty_text, .{ .string = se.tag });
        const attrs_e = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = try attr_vals.toOwnedSlice(self.arena) });
        const fields = try self.arena.dupe(ir.FieldVal, &.{
            .{ .name = "tag", .value = tag_e },
            .{ .name = "attrs", .value = attrs_e },
            .{ .name = "children", .value = ch_ref },
        });
        const node_lit = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = fields });
        return self.makeExpr(line, self.ty_svg_node, .{ .block_expr = .{
            .stmts = try stmts.toOwnedSlice(self.arena),
            .result = node_lit,
        } });
    }

    fn lowerSvgChildrenFragment(self: *LowerCtx, children: []const ast.SvgChild, line: u32) LowerError!*const ir.Expr {
        const fb = self.cur_fn.?;
        const ch_lid = try fb.allocLocal(self.arena, "$ch", false);
        const list_ty = try self.types.makeList(self.arena, self.ty_svg_node);
        const empty_list = try self.makeExpr(line, list_ty, .{ .list_lit = &.{} });
        var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        try stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = ch_lid, .value = empty_list } } });
        const ch_ref = try self.makeExpr(line, list_ty, .{ .local = ch_lid });

        for (children) |ch| {
            try self.lowerSvgChild(ch, ch_ref, &stmts);
        }

        const tag_e = try self.makeExpr(line, types_mod.ty_text, .{ .string = "fragment" });
        const attrs_e = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = &.{} });
        const fields = try self.arena.dupe(ir.FieldVal, &.{
            .{ .name = "tag", .value = tag_e },
            .{ .name = "attrs", .value = attrs_e },
            .{ .name = "children", .value = ch_ref },
        });
        const node_lit = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = fields });
        return self.makeExpr(line, self.ty_svg_node, .{ .block_expr = .{
            .stmts = try stmts.toOwnedSlice(self.arena),
            .result = node_lit,
        } });
    }

    fn lowerSvgHandlerClosure(self: *LowerCtx, blk: ast.Block, param_name: ?[]const u8, line: u32) LowerError!*const ir.Expr {
        const fid = self.next_func_id;
        self.next_func_id += 1;
        try self.functions.resize(self.arena, self.next_func_id);

        var params: []const ast.Param = &.{};
        var ptypes: []const TypeId = &.{};
        if (param_name) |pn| {
            params = try self.arena.dupe(ast.Param, &.{.{
                .span = blk.span,
                .name = pn,
                .type_expr = .{ .span = blk.span, .kind = .{ .named = "Text" } },
                .default = null,
            }});
            ptypes = try self.arena.dupe(TypeId, &.{types_mod.ty_text});
        }

        const prev_mut = self.allow_view_mutation;
        self.allow_view_mutation = true;
        defer self.allow_view_mutation = prev_mut;

        const ir_fn = try self.lowerFn(fid, "$handler", params, ptypes, .void_ret, blk, false, self.cur_fn);
        self.functions.items[fid] = ir_fn;
        if (ir_fn.uses_module) {
            if (self.cur_fn) |p| p.uses_module = true;
        }
        const fn_tid = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = ptypes, .ret = .void_ret } });
        return self.makeExpr(line, fn_tid, .{ .closure = fid });
    }

    fn lowerSvgChild(self: *LowerCtx, ch: ast.SvgChild, ch_ref: *const ir.Expr, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
        const line = self.lineOf(ch.span);
        const fb = self.cur_fn.?;
        switch (ch.kind) {
            .node => |n| {
                const ne = try self.lowerExpr(n, self.ty_svg_node);
                try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = ne } } });
            },
            .text => |t| {
                const te = try self.makeExpr(line, types_mod.ty_text, .{ .string = t });
                try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = te } } });
            },
            .expr => |ex| {
                const e = try self.lowerExpr(ex, null);
                const is_opt_svg = if (self.types.unwrapOptional(e.ty)) |inner| inner == self.ty_svg_node else false;
                const val = if (e.ty == types_mod.ty_text or e.ty == self.ty_svg_node or is_opt_svg)
                    e
                else
                    try self.makeExpr(line, types_mod.ty_text, .{ .builtin_call = .{
                        .builtin = .tostring,
                        .args = try self.arena.dupe(*const ir.Expr, &.{e}),
                    } });
                try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = val } } });
            },
            .svg_if => |si| {
                switch (si.cond) {
                    .expr => |ce| {
                        const cond_ir = try self.lowerExpr(ce, types_mod.ty_bool);
                        if (cond_ir.ty != types_mod.ty_bool) return self.fail(ce.span, "SVG 'if' condition must be Bool");
                        var then_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        for (si.then_children) |tc| try self.lowerSvgChild(tc, ch_ref, &then_s);
                        var else_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        for (si.else_children) |ec| try self.lowerSvgChild(ec, ch_ref, &else_s);
                        try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                            .cond = cond_ir,
                            .then_stmts = try then_s.toOwnedSlice(self.arena),
                            .else_stmts = try else_s.toOwnedSlice(self.arena),
                        } } });
                    },
                    .let_bind => |lb| {
                        const val_ir = try self.lowerExpr(lb.value, null);
                        const inner = self.types.unwrapOptional(val_ir.ty) orelse {
                            return self.fail(lb.value.span, "SVG 'if let' requires optional `T?`");
                        };
                        const lid = try fb.allocLocal(self.arena, lb.name, true);
                        try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val_ir } } });
                        const ref = try self.makeExpr(line, val_ir.ty, .{ .local = lid });
                        const none_e = try self.makeExpr(line, types_mod.ty_none_lit, .none_lit);
                        const cond_ir = try self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = ref, .rhs = none_e } });

                        try fb.pushScope(self.arena, false);
                        try fb.currentScope().vars.append(self.arena, .{ .name = lb.name, .local_id = lid, .ty = inner, .is_const = true });
                        var then_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        for (si.then_children) |tc| try self.lowerSvgChild(tc, ch_ref, &then_s);
                        _ = fb.popScope();

                        var else_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        for (si.else_children) |ec| try self.lowerSvgChild(ec, ch_ref, &else_s);

                        try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                            .cond = cond_ir,
                            .then_stmts = try then_s.toOwnedSlice(self.arena),
                            .else_stmts = try else_s.toOwnedSlice(self.arena),
                        } } });
                    },
                }
            },
            .svg_for => |sf| {
                const iter_ir = try self.lowerExpr(sf.iter, null);
                const elem_ty = switch (self.types.get(iter_ir.ty)) {
                    .list => |et| et,
                    else => return self.fail(sf.iter.span, "SVG 'for' expects a List<T>"),
                };
                try fb.pushScope(self.arena, true);
                var idx_lid: ?u32 = null;
                var item_lid: u32 = undefined;
                if (sf.var_b) |iname| {
                    idx_lid = try fb.allocLocal(self.arena, sf.var_a, true);
                    item_lid = try fb.allocLocal(self.arena, iname, true);
                    fb.currentScope().loop_var_locals = .{ idx_lid, item_lid };
                    try fb.currentScope().vars.append(self.arena, .{ .name = sf.var_a, .local_id = idx_lid.?, .ty = types_mod.ty_number, .is_const = true });
                    try fb.currentScope().vars.append(self.arena, .{ .name = iname, .local_id = item_lid, .ty = elem_ty, .is_const = true });
                } else {
                    item_lid = try fb.allocLocal(self.arena, sf.var_a, true);
                    fb.currentScope().loop_var_locals = .{ item_lid, null };
                    try fb.currentScope().vars.append(self.arena, .{ .name = sf.var_a, .local_id = item_lid, .ty = elem_ty, .is_const = true });
                }
                // Validate key expression if provided
                if (sf.key_expr) |ke| {
                    _ = try self.lowerExpr(ke, null);
                }
                var body_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                for (sf.children) |bc| try self.lowerSvgChild(bc, ch_ref, &body_s);
                _ = fb.popScope();
                const captured = fb.locals.items[item_lid].is_captured or
                    (idx_lid != null and fb.locals.items[idx_lid.?].is_captured);
                try out.append(self.arena, .{ .line = line, .kind = .{ .for_list = .{
                    .idx_local = idx_lid,
                    .item_local = item_lid,
                    .list = iter_ir,
                    .captures_loop_var = captured,
                    .body = try body_s.toOwnedSlice(self.arena),
                } } });
            },
            .svg_match => |sm| {
                // Build an AST MatchExpr whose arms push into `ch_ref` via block expressions
                const scr_ir = try self.lowerExpr(sm.scrutinee, null);
                const scr_lid = try fb.allocLocal(self.arena, "$smatch", true);
                try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = scr_lid, .value = scr_ir } } });
                const scr_ref = try self.makeExpr(line, scr_ir.ty, .{ .local = scr_lid });

                var cur_else: []const ir.Stmt = &.{};
                var ai: usize = sm.arms.len;
                while (ai > 0) {
                    ai -= 1;
                    const arm = sm.arms[ai];
                    const arm_line = self.lineOf(arm.span);
                    try fb.pushScope(self.arena, false);
                    var arm_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                    var cond: ?*const ir.Expr = null;

                    switch (arm.pattern.kind) {
                        .wildcard => cond = null,
                        .none_lit => {
                            const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                            cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                        },
                        .some_bind => |bname| {
                            const inner = self.types.unwrapOptional(scr_ir.ty) orelse return self.fail(arm.pattern.span, "'some(x)' requires optional scrutinee");
                            const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                            cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = scr_ref, .rhs = lit } });
                            const blid = try fb.allocLocal(self.arena, bname, true);
                            try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = inner, .is_const = true });
                            try arm_stmts.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = scr_ref } } });
                        },
                        .enum_variant => |ev| {
                            const eidx = switch (self.types.get(scr_ir.ty)) {
                                .enum_ty => |idx| idx,
                                else => return self.fail(arm.pattern.span, "enum pattern requires enum scrutinee"),
                            };
                            const edef = &self.types.enums.items[eidx];
                            const vidx = edef.findVariant(ev.variant) orelse return self.failFmt(arm.pattern.span, "unknown variant '{s}'", .{ev.variant});
                            const v = &edef.variants[vidx];
                            if (v.fields.len == 0) {
                                const tlit = if (edef.backing == .text)
                                    try self.makeExpr(arm_line, scr_ir.ty, .{ .string = v.text_val.? })
                                else
                                    try self.makeExpr(arm_line, scr_ir.ty, .{ .number = @floatFromInt(v.tag) });
                                cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = tlit } });
                            } else {
                                cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .tagged_is = .{ .value = scr_ref, .tag = v.tag } });
                                for (ev.bindings, v.fields) |bname, vf| {
                                    if (std.mem.eql(u8, bname, "_")) continue;
                                    const blid = try fb.allocLocal(self.arena, bname, true);
                                    try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = vf.ty, .is_const = true });
                                    const fg = try self.makeExpr(arm_line, vf.ty, .{ .field_get = .{ .object = scr_ref, .field = vf.name } });
                                    try arm_stmts.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = fg } } });
                                }
                            }
                        },
                        else => return self.fail(arm.pattern.span, "unsupported SVG match pattern"),
                    }

                    for (arm.children) |ac| try self.lowerSvgChild(ac, ch_ref, &arm_stmts);
                    _ = fb.popScope();

                    const then_slice = try arm_stmts.toOwnedSlice(self.arena);
                    if (cond) |c| {
                        cur_else = try self.arena.dupe(ir.Stmt, &.{.{
                            .line = arm_line,
                            .kind = .{ .if_stmt = .{
                                .cond = c,
                                .then_stmts = then_slice,
                                .else_stmts = cur_else,
                            } },
                        }});
                    } else {
                        cur_else = then_slice;
                    }
                }
                for (cur_else) |s| try out.append(self.arena, s);
            },
        }
    }

    fn lowerEnumShorthand(
        self: *LowerCtx,
        variant_name: []const u8,
        args: []const ast.Arg,
        expected: ?TypeId,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        const exp_ty = expected orelse return self.failFmt(sp, "cannot infer enum type for '.{s}' without context", .{variant_name});
        const base_ty = self.types.unwrapOptional(exp_ty) orelse exp_ty;
        const eidx = switch (self.types.get(base_ty)) {
            .enum_ty => |idx| idx,
            else => return self.failFmt(sp, "expected enum type for '.{s}'", .{variant_name}),
        };
        return self.buildEnumVariant(eidx, base_ty, variant_name, args, sp, line);
    }

    fn buildEnumVariant(
        self: *LowerCtx,
        eidx: u32,
        enum_ty: TypeId,
        variant_name: []const u8,
        args: []const ast.Arg,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        const edef = &self.types.enums.items[eidx];
        const vidx = edef.findVariant(variant_name) orelse return self.failFmt(sp, "unknown variant '{s}' on enum '{s}'", .{ variant_name, edef.name });
        const v = &edef.variants[vidx];

        if (v.fields.len == 0) {
            if (args.len != 0) return self.failFmt(sp, "unit variant '{s}.{s}' takes no arguments", .{ edef.name, v.name });
            if (edef.backing == .text) {
                return self.makeExpr(line, enum_ty, .{ .string = v.text_val.? });
            }
            if (edef.backing == .number) {
                return self.makeExpr(line, enum_ty, .{ .number = v.num_val.? });
            }
            return self.makeExpr(line, enum_ty, .{ .number = @floatFromInt(v.tag) });
        }

        if (args.len != v.fields.len) {
            return self.failFmt(sp, "variant '{s}.{s}' expects {d} argument(s), got {d}", .{ edef.name, v.name, v.fields.len, args.len });
        }
        var fvals: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
        for (v.fields, 0..) |vf, fi| {
            var chosen: ?*const ast.Expr = null;
            if (args[fi].label != null) {
                for (args) |a| {
                    if (a.label != null and std.mem.eql(u8, a.label.?, vf.name)) {
                        chosen = a.value;
                        break;
                    }
                }
            } else {
                chosen = args[fi].value;
            }
            const val_ast = chosen orelse return self.failFmt(sp, "missing argument '{s}' for variant '{s}.{s}'", .{ vf.name, edef.name, v.name });
            const val_ir = try self.lowerExpr(val_ast, vf.ty);
            if (!self.types.canAssign(vf.ty, val_ir.ty)) {
                return self.failFmt(val_ast.span, "type mismatch for variant field '{s}'", .{vf.name});
            }
            try fvals.append(self.arena, .{ .name = vf.name, .value = val_ir });
        }
        return self.makeExpr(line, enum_ty, .{ .tagged_variant = .{
            .tag = v.tag,
            .fields = try fvals.toOwnedSlice(self.arena),
        } });
    }

    fn lowerUnary(self: *LowerCtx, op: ast.UnaryOp, operand: *ast.Expr, sp: Span, line: u32) LowerError!*const ir.Expr {
        switch (op) {
            .neg => {
                const e = try self.lowerExpr(operand, types_mod.ty_number);
                if (e.ty != types_mod.ty_number) return self.fail(operand.span, "unary '-' requires Number");
                return self.makeExpr(line, types_mod.ty_number, .{ .unary = .{ .op = .neg, .operand = e } });
            },
            .not => {
                const e = try self.lowerExpr(operand, types_mod.ty_bool);
                if (e.ty != types_mod.ty_bool) return self.fail(operand.span, "unary '!' / 'not' requires Bool");
                return self.makeExpr(line, types_mod.ty_bool, .{ .unary = .{ .op = .not, .operand = e } });
            },
            .try_op => {
                const fb = self.cur_fn orelse return self.fail(sp, "'try' can only be used inside a function");
                if (fb.in_defer) return self.fail(sp, "'try' is not allowed inside 'defer'");
                const ret_has_value: bool = switch (fb.ret) {
                    .fallible => |v| v != null,
                    else => return self.fail(sp, "'try' requires the enclosing function to return `..., Error?`"),
                };
                const rk = (try self.checkCallReturnKind(operand)) orelse {
                    return self.fail(operand.span, "'try' requires a fallible function call");
                };
                const out_ty: TypeId = switch (rk) {
                    .fallible => |v| v orelse types_mod.ty_void,
                    else => return self.fail(operand.span, "'try' target does not return `Error?`"),
                };
                const ret_count: u8 = if (out_ty == types_mod.ty_void) 1 else 2;
                const call_ir = try self.lowerCallRaw(operand, ret_count);
                var defer_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                try self.emitScopeDefers(0, &defer_stmts);
                return self.makeExpr(line, out_ty, .{ .try_expr = .{
                    .call = call_ir,
                    .defers = try defer_stmts.toOwnedSlice(self.arena),
                    .ret_has_value = ret_has_value,
                } });
            },
        }
    }

    fn lowerBinary(
        self: *LowerCtx,
        op: ast.BinaryOp,
        lhs_ast: *ast.Expr,
        rhs_ast: *ast.Expr,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        if (op == .range_excl or op == .range_incl) {
            return self.fail(sp, "range expression (`..` / `..=`) is only valid in `for` loops");
        }
        if (op == .coalesce) {
            const lhs = try self.lowerExpr(lhs_ast, null);
            const inner = self.types.unwrapOptional(lhs.ty) orelse {
                return self.fail(lhs_ast.span, "left side of '??' must be optional `T?`");
            };
            const rhs = try self.lowerExpr(rhs_ast, inner);
            if (!self.types.canAssign(inner, rhs.ty)) {
                return self.fail(rhs_ast.span, "right side of '??' must match unwrapped optional type");
            }
            return self.makeExpr(line, inner, .{ .coalesce = .{ .lhs = lhs, .rhs = rhs } });
        }
        if (op == .and_op or op == .or_op) {
            const lhs = try self.lowerExpr(lhs_ast, types_mod.ty_bool);
            const rhs = try self.lowerExpr(rhs_ast, types_mod.ty_bool);
            if (lhs.ty != types_mod.ty_bool or rhs.ty != types_mod.ty_bool) {
                return self.fail(sp, "'and' / 'or' require strict Bool operands");
            }
            const iop: ir.BinaryOp = if (op == .and_op) .and_op else .or_op;
            return self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = iop, .lhs = lhs, .rhs = rhs } });
        }
        if (op == .eq or op == .ne) {
            // Propagate expected enum type across `x == .idle` or `.idle == x`
            const lhs = if (lhs_ast.kind == .enum_shorthand) blk: {
                const r = try self.lowerExpr(rhs_ast, null);
                break :blk try self.lowerExpr(lhs_ast, r.ty);
            } else try self.lowerExpr(lhs_ast, null);
            const rhs = try self.lowerExpr(rhs_ast, lhs.ty);

            if (!self.types.canEquate(lhs.ty, rhs.ty)) {
                return self.fail(sp, "cannot compare these types with '==' / '!='");
            }
            // Structural equality for structs and tagged enums!
            const base_ty = self.types.unwrapOptional(lhs.ty) orelse lhs.ty;
            if (lhs.ty != types_mod.ty_none_lit and rhs.ty != types_mod.ty_none_lit) {
                switch (self.types.get(base_ty)) {
                    .struct_ty => |sidx| {
                        return self.makeExpr(line, types_mod.ty_bool, .{ .struct_eq = .{
                            .lhs = lhs,
                            .rhs = rhs,
                            .struct_idx = sidx,
                            .negate = op == .ne,
                        } });
                    },
                    .enum_ty => |eidx| {
                        if (self.types.enums.items[eidx].is_tagged) {
                            return self.makeExpr(line, types_mod.ty_bool, .{ .enum_eq = .{
                                .lhs = lhs,
                                .rhs = rhs,
                                .enum_idx = eidx,
                                .negate = op == .ne,
                            } });
                        }
                    },
                    else => {},
                }
            }
            const iop: ir.BinaryOp = if (op == .eq) .eq else .ne;
            return self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = iop, .lhs = lhs, .rhs = rhs } });
        }

        const lhs = try self.lowerExpr(lhs_ast, null);
        const rhs = try self.lowerExpr(rhs_ast, lhs.ty);
        switch (op) {
            .lt, .le, .gt, .ge => {
                if ((lhs.ty != types_mod.ty_number or rhs.ty != types_mod.ty_number) and
                    (lhs.ty != types_mod.ty_text or rhs.ty != types_mod.ty_text))
                {
                    return self.fail(sp, "ordering comparison requires matching Number or Text operands");
                }
                const iop: ir.BinaryOp = switch (op) {
                    .lt => .lt,
                    .le => .le,
                    .gt => .gt,
                    .ge => .ge,
                    else => unreachable,
                };
                return self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = iop, .lhs = lhs, .rhs = rhs } });
            },
            .add, .sub, .mul, .div, .mod => {
                if (lhs.ty != types_mod.ty_number or rhs.ty != types_mod.ty_number) {
                    return self.fail(sp, "arithmetic operator requires Number operands");
                }
                const iop: ir.BinaryOp = switch (op) {
                    .add => .add,
                    .sub => .sub,
                    .mul => .mul,
                    .div => .div,
                    .mod => .mod,
                    else => unreachable,
                };
                return self.makeExpr(line, types_mod.ty_number, .{ .binary = .{ .op = iop, .lhs = lhs, .rhs = rhs } });
            },
            else => unreachable,
        }
    }

    fn lowerCall(
        self: *LowerCtx,
        call_expr: *const ast.Expr,
        callee: *ast.Expr,
        args: []const ast.Arg,
        line: u32,
    ) LowerError!*const ir.Expr {
        // Qualified enum variant constructor, store actions, or editor actions
        if (callee.kind == .field and callee.kind.field.object.kind == .ident) {
            const type_name = callee.kind.field.object.kind.ident;
            const mname = callee.kind.field.name;
            if (self.enum_map.get(type_name)) |em| {
                return self.buildEnumVariant(em.idx, em.type_id, mname, args, call_expr.span, line);
            }
            if (self.store_map.contains(type_name)) {
                return self.lowerCallRaw(call_expr, 1);
            }
            if (std.mem.eql(u8, type_name, "editor")) {
                if (self.in_derive) return self.fail(call_expr.span, "cannot invoke editor action inside 'derive'");
                if (std.mem.eql(u8, mname, "jump")) {
                    if (args.len != 3) return self.fail(call_expr.span, "editor.jump expects (buffer: BufferId, line: Number, col: Number)");
                    const b_ir = try self.lowerExpr(args[0].value, self.ty_buffer_id);
                    const l_ir = try self.lowerExpr(args[1].value, types_mod.ty_number);
                    const c_ir = try self.lowerExpr(args[2].value, types_mod.ty_number);
                    if (b_ir.ty != self.ty_buffer_id or l_ir.ty != types_mod.ty_number or c_ir.ty != types_mod.ty_number) {
                        return self.fail(call_expr.span, "editor.jump argument types must be (BufferId, Number, Number)");
                    }
                    return self.makeExpr(line, types_mod.ty_void, .{ .editor_action = .{
                        .kind = .jump,
                        .args = try self.arena.dupe(*const ir.Expr, &.{ b_ir, l_ir, c_ir }),
                    } });
                }
                if (std.mem.eql(u8, mname, "open")) {
                    if (args.len != 1) return self.fail(call_expr.span, "editor.open expects (path: Text)");
                    const p_ir = try self.lowerExpr(args[0].value, types_mod.ty_text);
                    if (p_ir.ty != types_mod.ty_text) return self.fail(args[0].span, "editor.open expects Text path");
                    return self.makeExpr(line, types_mod.ty_void, .{ .editor_action = .{
                        .kind = .open,
                        .args = try self.arena.dupe(*const ir.Expr, &.{p_ir}),
                    } });
                }
                if (std.mem.eql(u8, mname, "close")) {
                    if (args.len != 0) return self.fail(call_expr.span, "editor.close takes no arguments");
                    return self.makeExpr(line, types_mod.ty_void, .{ .editor_action = .{
                        .kind = .close,
                        .args = &.{},
                    } });
                }
                return self.failFmt(callee.span, "unknown editor action 'editor.{s}'", .{mname});
            }
        }

        // Method calls on List (`list.push`, `list.pop`, `list.get`, `list.slice`)
        if (callee.kind == .field) {
            const fld = callee.kind.field;
            const obj_ir = try self.lowerExpr(fld.object, null);
            switch (self.types.get(obj_ir.ty)) {
                .list => |elem_ty| {
                    if (std.mem.eql(u8, fld.name, "get")) {
                        if (args.len != 1) return self.fail(call_expr.span, "List.get expects 1 index argument");
                        const idx_ir = try self.lowerExpr(args[0].value, types_mod.ty_number);
                        if (idx_ir.ty != types_mod.ty_number) return self.fail(args[0].span, "List.get index must be Number");
                        const opt_ty = try self.types.makeOptional(self.arena, elem_ty);
                        return self.makeExpr(line, opt_ty, .{ .list_get_opt = .{ .list = obj_ir, .index = idx_ir } });
                    }
                    if (std.mem.eql(u8, fld.name, "push")) {
                        if (try self.isTargetConst(fld.object)) {
                            return self.fail(fld.object.span, "cannot call '.push()' on a 'const' List");
                        }
                        if (args.len != 1) return self.fail(call_expr.span, "List.push expects 1 argument");
                        const val_ir = try self.lowerExpr(args[0].value, elem_ty);
                        if (!self.types.canAssign(elem_ty, val_ir.ty)) return self.fail(args[0].span, "List.push element type mismatch");
                        var push_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        try push_stmts.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = obj_ir, .value = val_ir } } });
                        const mroot = try self.findMutatedRoot(fld.object);
                        try self.emitRootDirty(mroot, fld.object.span, line, &push_stmts);
                        const none_e = try self.makeExpr(line, types_mod.ty_void, .none_lit);
                        return self.makeExpr(line, types_mod.ty_void, .{ .block_expr = .{
                            .stmts = try push_stmts.toOwnedSlice(self.arena),
                            .result = none_e,
                        } });
                    }
                    if (std.mem.eql(u8, fld.name, "pop")) {
                        if (try self.isTargetConst(fld.object)) {
                            return self.fail(fld.object.span, "cannot call '.pop()' on a 'const' List");
                        }
                        if (args.len != 0) return self.fail(call_expr.span, "List.pop takes no arguments");
                        const opt_ty = try self.types.makeOptional(self.arena, elem_ty);
                        const a_slice = try self.arena.dupe(*const ir.Expr, &.{obj_ir});
                        const pop_e = try self.makeExpr(line, opt_ty, .{ .builtin_call = .{ .builtin = .list_pop, .args = a_slice } });
                        const mroot = try self.findMutatedRoot(fld.object);
                        if (mroot == .none) return pop_e;
                        const lid = try self.cur_fn.?.allocLocal(self.arena, "$pop", true);
                        var pop_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                        try pop_stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = pop_e } } });
                        try self.emitRootDirty(mroot, fld.object.span, line, &pop_stmts);
                        const res_e = try self.makeExpr(line, opt_ty, .{ .local = lid });
                        return self.makeExpr(line, opt_ty, .{ .block_expr = .{
                            .stmts = try pop_stmts.toOwnedSlice(self.arena),
                            .result = res_e,
                        } });
                    }
                    if (std.mem.eql(u8, fld.name, "slice")) {
                        if (args.len != 2) return self.fail(call_expr.span, "List.slice expects (start, end)");
                        const s_ir = try self.lowerExpr(args[0].value, types_mod.ty_number);
                        const e_ir = try self.lowerExpr(args[1].value, types_mod.ty_number);
                        if (s_ir.ty != types_mod.ty_number or e_ir.ty != types_mod.ty_number) {
                            return self.fail(call_expr.span, "List.slice bounds must be Number");
                        }
                        const a_slice = try self.arena.dupe(*const ir.Expr, &.{ obj_ir, s_ir, e_ir });
                        return self.makeExpr(line, obj_ir.ty, .{ .builtin_call = .{ .builtin = .list_slice, .args = a_slice } });
                    }
                    return self.failFmt(callee.span, "unknown method '{s}' on List", .{fld.name});
                },
                else => {},
            }
        }

        // Builtin functions
        if (callee.kind == .ident) {
            const name = callee.kind.ident;
            if (std.mem.eql(u8, name, "Error")) {
                if (args.len != 1) return self.fail(call_expr.span, "Error(message) expects 1 Text argument");
                const msg = try self.lowerExpr(args[0].value, types_mod.ty_text);
                if (msg.ty != types_mod.ty_text) return self.fail(args[0].span, "Error message must be Text");
                const a_slice = try self.arena.dupe(*const ir.Expr, &.{msg});
                return self.makeExpr(line, types_mod.ty_error, .{ .builtin_call = .{ .builtin = .make_error, .args = a_slice } });
            }
            if (std.mem.eql(u8, name, "div")) {
                if (args.len != 2) return self.fail(call_expr.span, "div(a, b) expects 2 Number arguments");
                const a0 = try self.lowerExpr(args[0].value, types_mod.ty_number);
                const a1 = try self.lowerExpr(args[1].value, types_mod.ty_number);
                if (a0.ty != types_mod.ty_number or a1.ty != types_mod.ty_number) return self.fail(call_expr.span, "div(a, b) requires Number arguments");
                const a_slice = try self.arena.dupe(*const ir.Expr, &.{ a0, a1 });
                return self.makeExpr(line, types_mod.ty_number, .{ .builtin_call = .{ .builtin = .div, .args = a_slice } });
            }
            if (std.mem.eql(u8, name, "len")) {
                if (args.len != 1) return self.fail(call_expr.span, "len(x) expects 1 argument");
                const a0 = try self.lowerExpr(args[0].value, null);
                return switch (self.types.get(a0.ty)) {
                    .list => self.makeExpr(line, types_mod.ty_number, .{ .list_len = a0 }),
                    .text => self.makeExpr(line, types_mod.ty_number, .{ .builtin_call = .{ .builtin = .byte_len, .args = try self.arena.dupe(*const ir.Expr, &.{a0}) } }),
                    else => self.fail(args[0].span, "len(x) expects List or Text"),
                };
            }
            if (std.mem.eql(u8, name, "byte_len")) {
                if (args.len != 1) return self.fail(call_expr.span, "byte_len(s) expects 1 Text argument");
                const a0 = try self.lowerExpr(args[0].value, types_mod.ty_text);
                if (a0.ty != types_mod.ty_text) return self.fail(args[0].span, "byte_len(s) requires Text");
                return self.makeExpr(line, types_mod.ty_number, .{ .builtin_call = .{ .builtin = .byte_len, .args = try self.arena.dupe(*const ir.Expr, &.{a0}) } });
            }
            if (std.mem.eql(u8, name, "lower") or std.mem.eql(u8, name, "upper")) {
                if (args.len != 1) return self.failFmt(call_expr.span, "{s}(s) expects 1 Text argument", .{name});
                const a0 = try self.lowerExpr(args[0].value, types_mod.ty_text);
                if (a0.ty != types_mod.ty_text) return self.fail(args[0].span, "expected Text");
                const bk: ir.BuiltinKind = if (std.mem.eql(u8, name, "lower")) .lower else .upper;
                return self.makeExpr(line, types_mod.ty_text, .{ .builtin_call = .{ .builtin = bk, .args = try self.arena.dupe(*const ir.Expr, &.{a0}) } });
            }
            if (std.mem.eql(u8, name, "contains")) {
                if (args.len != 2) return self.fail(call_expr.span, "contains(haystack, needle) expects 2 Text arguments");
                const a0 = try self.lowerExpr(args[0].value, types_mod.ty_text);
                const a1 = try self.lowerExpr(args[1].value, types_mod.ty_text);
                if (a0.ty != types_mod.ty_text or a1.ty != types_mod.ty_text) return self.fail(call_expr.span, "contains expects Text arguments");
                return self.makeExpr(line, types_mod.ty_bool, .{ .builtin_call = .{ .builtin = .contains, .args = try self.arena.dupe(*const ir.Expr, &.{ a0, a1 }) } });
            }
            if (std.mem.eql(u8, name, "format")) {
                if (args.len < 1) return self.fail(call_expr.span, "format(fmt, ...) expects at least 1 argument");
                var lowered_args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
                for (args, 0..) |arg, idx| {
                    const ae = try self.lowerExpr(arg.value, if (idx == 0) types_mod.ty_text else null);
                    if (idx == 0 and ae.ty != types_mod.ty_text) return self.fail(arg.span, "format string must be Text");
                    try lowered_args.append(self.arena, ae);
                }
                return self.makeExpr(line, types_mod.ty_text, .{ .builtin_call = .{
                    .builtin = .format,
                    .args = try lowered_args.toOwnedSlice(self.arena),
                } });
            }
        }

        return self.lowerCallRaw(call_expr, 1);
    }

    fn lowerField(self: *LowerCtx, obj_ast: *ast.Expr, field: []const u8, sp: Span, line: u32) LowerError!*const ir.Expr {
        // Qualified enum unit variant, built-in `editor.*`, or `Store.field`
        if (obj_ast.kind == .ident) {
            const qname = obj_ast.kind.ident;
            if (self.enum_map.get(qname)) |em| {
                return self.buildEnumVariant(em.idx, em.type_id, field, &.{}, sp, line);
            }
            if (std.mem.eql(u8, qname, "editor")) {
                if (std.mem.eql(u8, field, "buffer")) {
                    self.recordEditorDep(.buffer);
                    return self.makeExpr(line, self.ty_editor_buffer, .{ .editor_read = .buffer });
                }
                if (std.mem.eql(u8, field, "cursor")) {
                    self.recordEditorDep(.cursor);
                    return self.makeExpr(line, self.ty_editor_cursor, .{ .editor_read = .cursor });
                }
                if (std.mem.eql(u8, field, "diagnostics")) {
                    self.recordEditorDep(.diagnostics);
                    return self.makeExpr(line, self.ty_editor_diag_list, .{ .editor_read = .diagnostics });
                }
                if (std.mem.eql(u8, field, "mode")) {
                    self.recordEditorDep(.mode);
                    return self.makeExpr(line, types_mod.ty_text, .{ .editor_read = .mode });
                }
                return self.failFmt(sp, "unknown editor field 'editor.{s}'", .{field});
            }
            if (self.store_map.getPtr(qname)) |sm| {
                if (self.cur_fn) |fb| fb.uses_module = true;
                try self.recordStoreDep(sm.name, field);
                if (sm.findState(field)) |st| {
                    return self.makeExpr(line, st.ty, .{ .store_get = .{ .store_name = sm.name, .field = st.name } });
                }
                if (sm.findDerive(field)) |dv| {
                    return self.makeExpr(line, dv.ty, .{ .store_get = .{ .store_name = sm.name, .field = dv.name } });
                }
                return self.failFmt(sp, "unknown field '{s}' on store '{s}'", .{ field, qname });
            }
        }

        const obj_ir = try self.lowerExpr(obj_ast, null);
        switch (self.types.get(obj_ir.ty)) {
            .struct_ty => |sidx| {
                const sdef = &self.types.structs.items[sidx];
                const fidx = sdef.findField(field) orelse return self.failFmt(sp, "unknown field '{s}' on struct '{s}'", .{ field, sdef.name });
                return self.makeExpr(line, sdef.fields[fidx].ty, .{ .field_get = .{ .object = obj_ir, .field = field } });
            },
            .error_ty => {
                if (std.mem.eql(u8, field, "message")) {
                    return self.makeExpr(line, types_mod.ty_text, .{ .field_get = .{ .object = obj_ir, .field = "message" } });
                }
                return self.failFmt(sp, "unknown field '{s}' on Error", .{field});
            },
            .list => {
                if (std.mem.eql(u8, field, "len")) {
                    return self.makeExpr(line, types_mod.ty_number, .{ .list_len = obj_ir });
                }
                return self.failFmt(sp, "unknown property '{s}' on List", .{field});
            },
            .text => {
                if (std.mem.eql(u8, field, "bytes")) {
                    return self.makeExpr(line, types_mod.ty_number, .{ .builtin_call = .{ .builtin = .byte_len, .args = try self.arena.dupe(*const ir.Expr, &.{obj_ir}) } });
                }
                return self.failFmt(sp, "unknown property '{s}' on Text", .{field});
            },
            .optional => return self.failFmt(sp, "cannot access '.{s}' on optional value; unwrap with `if let` or check `!= none` first", .{field}),
            else => return self.failFmt(sp, "cannot access field '.{s}' on this type", .{field}),
        }
    }

    fn lowerIndex(self: *LowerCtx, obj_ast: *ast.Expr, idx_ast: *ast.Expr, sp: Span, line: u32) LowerError!*const ir.Expr {
        const obj_ir = try self.lowerExpr(obj_ast, null);
        switch (self.types.get(obj_ir.ty)) {
            .list => |elem_ty| {
                const idx_ir = try self.lowerExpr(idx_ast, types_mod.ty_number);
                if (idx_ir.ty != types_mod.ty_number) return self.fail(idx_ast.span, "List index must be Number");
                return self.makeExpr(line, elem_ty, .{ .list_get_checked = .{ .list = obj_ir, .index = idx_ir } });
            },
            .map => |mt| {
                const key_ir = try self.lowerExpr(idx_ast, mt.key);
                if (!self.types.canAssign(mt.key, key_ir.ty)) return self.fail(idx_ast.span, "Map key type mismatch");
                const opt_val = try self.types.makeOptional(self.arena, mt.val);
                return self.makeExpr(line, opt_val, .{ .map_get = .{ .map = obj_ir, .key = key_ir } });
            },
            .text => return self.fail(sp, "indexing Text (`s[i]`) is forbidden to prevent UTF-8 splitting; use byte_len/truncate/chars"),
            else => return self.fail(sp, "indexing requires List or Map"),
        }
    }

    fn lowerListLit(self: *LowerCtx, items: []const *ast.Expr, expected: ?TypeId, sp: Span, line: u32) LowerError!*const ir.Expr {
        var elem_ty: ?TypeId = null;
        if (expected) |exp| {
            const base = self.types.unwrapOptional(exp) orelse exp;
            if (self.types.get(base) == .list) elem_ty = self.types.get(base).list;
        }
        var out: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        for (items) |it| {
            const e = try self.lowerExpr(it, elem_ty);
            if (elem_ty) |et| {
                if (!self.types.canAssign(et, e.ty)) return self.fail(it.span, "List element type mismatch");
            } else {
                if (self.types.isOptional(e.ty) or e.ty == types_mod.ty_none_lit) {
                    return self.fail(it.span, "List elements cannot be optional/none");
                }
                elem_ty = e.ty;
            }
            try out.append(self.arena, e);
        }
        const final_elem = elem_ty orelse return self.fail(sp, "empty list literal requires a type annotation (e.g. `let xs: List<Number> = []`)");
        const list_ty = try self.types.makeList(self.arena, final_elem);
        return self.makeExpr(line, list_ty, .{ .list_lit = try out.toOwnedSlice(self.arena) });
    }

    fn lowerMapLit(self: *LowerCtx, entries: []const ast.MapEntry, expected: ?TypeId, sp: Span, line: u32) LowerError!*const ir.Expr {
        var key_ty: ?TypeId = null;
        var val_ty: ?TypeId = null;
        if (expected) |exp| {
            const base = self.types.unwrapOptional(exp) orelse exp;
            if (self.types.get(base) == .map) {
                key_ty = self.types.get(base).map.key;
                val_ty = self.types.get(base).map.val;
            }
        }
        var keys: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        var vals: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        for (entries) |ent| {
            const k = try self.lowerExpr(ent.key, key_ty);
            const v = try self.lowerExpr(ent.value, val_ty);
            if (key_ty) |kt| {
                if (!self.types.canAssign(kt, k.ty)) return self.fail(ent.key.span, "Map key type mismatch");
            } else {
                if (!self.types.isValidMapKey(k.ty)) return self.fail(ent.key.span, "invalid Map key type");
                key_ty = k.ty;
            }
            if (val_ty) |vt| {
                if (!self.types.canAssign(vt, v.ty)) return self.fail(ent.value.span, "Map value type mismatch");
            } else {
                val_ty = v.ty;
            }
            try keys.append(self.arena, k);
            try vals.append(self.arena, v);
        }
        const final_k = key_ty orelse return self.fail(sp, "empty Map {} requires a type annotation");
        const final_v = val_ty orelse return self.fail(sp, "empty Map {} requires a type annotation");
        const map_ty = try self.types.makeMap(self.arena, final_k, final_v);
        return self.makeExpr(line, map_ty, .{ .map_lit = .{
            .keys = try keys.toOwnedSlice(self.arena),
            .vals = try vals.toOwnedSlice(self.arena),
            .key_is_number = final_k == types_mod.ty_number,
        } });
    }

    fn lowerStructLit(
        self: *LowerCtx,
        type_name: []const u8,
        inits: []const ast.StructFieldInit,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        if (std.mem.eql(u8, type_name, "Error")) {
            var msg_expr: ?*const ir.Expr = null;
            for (inits) |fi| {
                if (std.mem.eql(u8, fi.name, "message")) {
                    msg_expr = try self.lowerExpr(fi.value, types_mod.ty_text);
                } else {
                    return self.failFmt(fi.span, "unknown field '{s}' on Error", .{fi.name});
                }
            }
            const m = msg_expr orelse return self.fail(sp, "Error literal requires 'message' field");
            return self.makeExpr(line, types_mod.ty_error, .{ .builtin_call = .{
                .builtin = .make_error,
                .args = try self.arena.dupe(*const ir.Expr, &.{m}),
            } });
        }

        const sm = self.struct_map.get(type_name) orelse return self.failFmt(sp, "unknown struct '{s}'", .{type_name});
        const sdef = &self.types.structs.items[sm.idx];

        // Check for unknown fields
        for (inits) |fi| {
            if (sdef.findField(fi.name) == null) {
                return self.failFmt(fi.span, "unknown field '{s}' on struct '{s}'", .{ fi.name, type_name });
            }
        }

        var fvals: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
        for (sdef.fields, 0..) |f, fi_idx| {
            var supplied: ?*const ast.Expr = null;
            for (inits) |init_f| {
                if (std.mem.eql(u8, init_f.name, f.name)) {
                    supplied = init_f.value;
                    break;
                }
            }
            const val_ast = supplied orelse sm.decl.fields[fi_idx].default orelse {
                return self.failFmt(sp, "missing required field '{s}' in struct '{s}'", .{ f.name, type_name });
            };
            const val_ir = try self.lowerExpr(val_ast, f.ty);
            if (!self.types.canAssign(f.ty, val_ir.ty)) {
                return self.failFmt(val_ast.span, "field '{s}' type mismatch in struct '{s}'", .{ f.name, type_name });
            }
            try fvals.append(self.arena, .{ .name = f.name, .value = val_ir });
        }
        return self.makeExpr(line, sm.type_id, .{ .struct_lit = try fvals.toOwnedSlice(self.arena) });
    }

    fn lowerBlockExpr(self: *LowerCtx, blk: ast.Block, expected: ?TypeId, line: u32) LowerError!*const ir.Expr {
        const fb = self.cur_fn orelse return self.fail(blk.span, "block expression outside function");
        try fb.pushScope(self.arena, false);
        const sc_idx = fb.scopes.items.len - 1;
        var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        for (blk.stmts) |s| try self.lowerStmt(s, &stmts);
        const tail_ast = blk.tail orelse {
            try self.emitScopeDefers(sc_idx, &stmts);
            _ = fb.popScope();
            const none_e = try self.makeExpr(line, types_mod.ty_void, .none_lit);
            return self.makeExpr(line, types_mod.ty_void, .{ .block_expr = .{
                .stmts = try stmts.toOwnedSlice(self.arena),
                .result = none_e,
            } });
        };
        const tail_ir = try self.lowerExpr(tail_ast, expected);
        const has_defers = fb.scopes.items[sc_idx].defers.items.len > 0;
        if (has_defers) {
            const tmp = try fb.allocLocal(self.arena, "$blk", true);
            try stmts.append(self.arena, .{ .line = tail_ir.line, .kind = .{ .let_local = .{ .local_id = tmp, .value = tail_ir } } });
            try self.emitScopeDefers(sc_idx, &stmts);
            _ = fb.popScope();
            const ref = try self.makeExpr(tail_ir.line, tail_ir.ty, .{ .local = tmp });
            return self.makeExpr(line, tail_ir.ty, .{ .block_expr = .{
                .stmts = try stmts.toOwnedSlice(self.arena),
                .result = ref,
            } });
        }
        _ = fb.popScope();
        return self.makeExpr(line, tail_ir.ty, .{ .block_expr = .{
            .stmts = try stmts.toOwnedSlice(self.arena),
            .result = tail_ir,
        } });
    }

    fn lowerIfExpr(
        self: *LowerCtx,
        cond: ast.IfCond,
        then_blk: ast.Block,
        else_ast: *ast.Expr,
        expected: ?TypeId,
        line: u32,
    ) LowerError!*const ir.Expr {
        const fb = self.cur_fn orelse return self.fail(then_blk.span, "if expression outside function");
        var cond_ir: *const ir.Expr = undefined;
        var prefix_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        var let_bind_info: ?struct { name: []const u8, lid: u32, ty: TypeId } = null;

        var err_chk: ?ErrCheckMatch = null;
        var saved_err_ty: ?TypeId = null;
        var saved_val_ty: ?TypeId = null;

        switch (cond) {
            .expr => |ce| {
                err_chk = self.detectErrNoneCheck(ce);
                cond_ir = try self.lowerExpr(ce, types_mod.ty_bool);
                if (cond_ir.ty != types_mod.ty_bool) return self.fail(ce.span, "'if' condition must be Bool");
            },
            .let_bind => |lb| {
                const val_ir = try self.lowerExpr(lb.value, null);
                const inner = self.types.unwrapOptional(val_ir.ty) orelse {
                    return self.fail(lb.value.span, "'if let' requires optional `T?`");
                };
                const lid = try fb.allocLocal(self.arena, lb.name, true);
                try prefix_stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val_ir } } });
                const ref = try self.makeExpr(line, val_ir.ty, .{ .local = lid });
                const none_e = try self.makeExpr(line, types_mod.ty_none_lit, .none_lit);
                cond_ir = try self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = ref, .rhs = none_e } });
                let_bind_info = .{ .name = lb.name, .lid = lid, .ty = inner };
            },
        }

        if (err_chk) |ec| {
            saved_err_ty = self.findLocalType(ec.err_local);
            if (ec.pair) |p| saved_val_ty = self.findLocalType(p.val_local);
            if (ec.kind == .ne_none) {
                if (saved_err_ty) |et| {
                    if (self.types.unwrapOptional(et)) |inner| {
                        self.narrowLocalInCurrentOrParent(ec.err_local, inner);
                    }
                }
            } else {
                if (ec.pair) |p| self.narrowLocalInCurrentOrParent(p.val_local, p.narrowed_ty);
            }
        }

        try fb.pushScope(self.arena, false);
        if (let_bind_info) |lbi| {
            try fb.currentScope().vars.append(self.arena, .{
                .name = lbi.name,
                .local_id = lbi.lid,
                .ty = lbi.ty,
                .is_const = true,
            });
        }
        var then_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        for (then_blk.stmts) |s| try self.lowerStmt(s, &then_stmts);
        const then_tail = then_blk.tail orelse return self.fail(then_blk.span, "'if' expression branch must yield a value");
        const then_val = try self.lowerExpr(then_tail, expected);
        try self.emitScopeDefers(fb.scopes.items.len - 1, &then_stmts);
        _ = fb.popScope();

        if (err_chk) |ec| {
            if (saved_err_ty) |et| self.narrowLocalInCurrentOrParent(ec.err_local, et);
            if (ec.pair) |p| {
                if (saved_val_ty) |vt| self.narrowLocalInCurrentOrParent(p.val_local, vt);
            }
            if (ec.kind == .ne_none) {
                if (ec.pair) |p| self.narrowLocalInCurrentOrParent(p.val_local, p.narrowed_ty);
            } else {
                if (saved_err_ty) |et| {
                    if (self.types.unwrapOptional(et)) |inner| {
                        self.narrowLocalInCurrentOrParent(ec.err_local, inner);
                    }
                }
            }
        }

        const branch_exp = expected orelse (if (then_val.ty == types_mod.ty_none_lit) null else then_val.ty);
        const else_val = try self.lowerExpr(else_ast, branch_exp);

        if (err_chk) |ec| {
            if (saved_err_ty) |et| self.narrowLocalInCurrentOrParent(ec.err_local, et);
            if (ec.pair) |p| {
                if (saved_val_ty) |vt| self.narrowLocalInCurrentOrParent(p.val_local, vt);
            }
        }

        const res_ty = try self.unifyBranchTypes(then_val.ty, else_val.ty, then_blk.span);
        const if_e = try self.makeExpr(line, res_ty, .{ .if_expr = .{
            .cond = cond_ir,
            .then_stmts = try then_stmts.toOwnedSlice(self.arena),
            .then_val = then_val,
            .else_stmts = &.{},
            .else_val = else_val,
        } });
        if (prefix_stmts.items.len > 0) {
            return self.makeExpr(line, res_ty, .{ .block_expr = .{
                .stmts = try prefix_stmts.toOwnedSlice(self.arena),
                .result = if_e,
            } });
        }
        return if_e;
    }

    fn lowerMatchExpr(
        self: *LowerCtx,
        scrutinee_ast: *ast.Expr,
        arms: []const ast.MatchArm,
        expected: ?TypeId,
        sp: Span,
        line: u32,
    ) LowerError!*const ir.Expr {
        const fb = self.cur_fn orelse return self.fail(sp, "match expression outside function");
        if (arms.len == 0) return self.fail(sp, "match expression must have at least one arm");

        const scr_ir = try self.lowerExpr(scrutinee_ast, null);
        const scr_lid = try fb.allocLocal(self.arena, "$match", true);
        const scr_ref = try self.makeExpr(line, scr_ir.ty, .{ .local = scr_lid });

        var has_wildcard = false;
        var seen_some = false;
        var seen_none = false;
        var seen_true = false;
        var seen_false = false;
        var seen_variants: std.ArrayListUnmanaged(bool) = .empty;
        if (self.types.get(scr_ir.ty) == .enum_ty) {
            const edef = &self.types.enums.items[self.types.get(scr_ir.ty).enum_ty];
            try seen_variants.appendNTimes(self.arena, false, edef.variants.len);
        }

        var ir_arms: std.ArrayListUnmanaged(ir.MatchArm) = .empty;
        var result_ty: ?TypeId = expected;

        for (arms) |arm| {
            if (has_wildcard) {
                return self.fail(arm.span, "unreachable match arm after wildcard '_'");
            }
            const arm_line = self.lineOf(arm.span);
            try fb.pushScope(self.arena, false);
            var binds: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            var cond: ?*const ir.Expr = null;

            switch (arm.pattern.kind) {
                .wildcard => {
                    has_wildcard = true;
                    cond = null;
                },
                .number => |n| {
                    if (scr_ir.ty != types_mod.ty_number) return self.fail(arm.pattern.span, "number pattern does not match scrutinee type");
                    const lit = try self.makeExpr(arm_line, types_mod.ty_number, .{ .number = n });
                    cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                },
                .string => |s| {
                    if (scr_ir.ty != types_mod.ty_text) return self.fail(arm.pattern.span, "string pattern does not match scrutinee type");
                    const lit = try self.makeExpr(arm_line, types_mod.ty_text, .{ .string = s });
                    cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                },
                .bool_lit => |b| {
                    if (scr_ir.ty != types_mod.ty_bool) return self.fail(arm.pattern.span, "bool pattern does not match scrutinee type");
                    if (b) seen_true = true else seen_false = true;
                    const lit = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .bool_lit = b });
                    cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                },
                .none_lit => {
                    if (!self.types.isOptional(scr_ir.ty)) return self.fail(arm.pattern.span, "'none' pattern requires optional scrutinee");
                    seen_none = true;
                    const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                    cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                },
                .some_bind => |bname| {
                    const inner = self.types.unwrapOptional(scr_ir.ty) orelse {
                        return self.fail(arm.pattern.span, "'some(x)' pattern requires optional scrutinee");
                    };
                    seen_some = true;
                    const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                    cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = scr_ref, .rhs = lit } });
                    const blid = try fb.allocLocal(self.arena, bname, true);
                    try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = inner, .is_const = true });
                    try binds.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = scr_ref } } });
                },
                .enum_variant => |ev| {
                    const eidx = switch (self.types.get(scr_ir.ty)) {
                        .enum_ty => |idx| idx,
                        else => return self.fail(arm.pattern.span, "enum pattern requires enum scrutinee"),
                    };
                    const edef = &self.types.enums.items[eidx];
                    if (ev.type_name) |tn| {
                        if (!std.mem.eql(u8, tn, edef.name)) {
                            return self.failFmt(arm.pattern.span, "expected enum '{s}', found '{s}'", .{ edef.name, tn });
                        }
                    }
                    const vidx = edef.findVariant(ev.variant) orelse return self.failFmt(arm.pattern.span, "unknown variant '{s}' on enum '{s}'", .{ ev.variant, edef.name });
                    if (seen_variants.items[vidx]) {
                        return self.failFmt(arm.pattern.span, "duplicate match arm for variant '.{s}'", .{ev.variant});
                    }
                    seen_variants.items[vidx] = true;
                    const v = &edef.variants[vidx];
                    if (ev.bindings.len != v.fields.len) {
                        return self.failFmt(arm.pattern.span, "variant '.{s}' has {d} field(s), pattern binds {d}", .{ v.name, v.fields.len, ev.bindings.len });
                    }
                    if (v.fields.len == 0) {
                        const tag_lit = if (edef.backing == .text)
                            try self.makeExpr(arm_line, scr_ir.ty, .{ .string = v.text_val.? })
                        else if (edef.backing == .number)
                            try self.makeExpr(arm_line, scr_ir.ty, .{ .number = v.num_val.? })
                        else
                            try self.makeExpr(arm_line, scr_ir.ty, .{ .number = @floatFromInt(v.tag) });
                        cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = tag_lit } });
                    } else {
                        // Tagged payload variant: safely checks table + `_tag == v.tag`
                        cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .tagged_is = .{
                            .value = scr_ref,
                            .tag = v.tag,
                        } });

                        for (ev.bindings, v.fields) |bname, vf| {
                            if (std.mem.eql(u8, bname, "_")) continue;
                            const blid = try fb.allocLocal(self.arena, bname, true);
                            try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = vf.ty, .is_const = true });
                            const fget = try self.makeExpr(arm_line, vf.ty, .{ .field_get = .{ .object = scr_ref, .field = vf.name } });
                            try binds.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = fget } } });
                        }
                    }
                },
            }

            const body_ir = try self.lowerExpr(arm.body, result_ty);
            _ = fb.popScope();

            if (result_ty) |rt| {
                result_ty = try self.unifyBranchTypes(rt, body_ir.ty, arm.body.span);
            } else if (body_ir.ty != types_mod.ty_none_lit) {
                result_ty = body_ir.ty;
            }

            try ir_arms.append(self.arena, .{
                .cond = cond,
                .binds = try binds.toOwnedSlice(self.arena),
                .body = body_ir,
            });
        }

        // Exhaustiveness check!
        if (!has_wildcard) {
            switch (self.types.get(scr_ir.ty)) {
                .enum_ty => |eidx| {
                    const edef = &self.types.enums.items[eidx];
                    for (seen_variants.items, 0..) |seen, vi| {
                        if (!seen) {
                            return self.failFmt(sp, "non-exhaustive match on enum '{s}': missing variant '.{s}'", .{
                                edef.name,
                                edef.variants[vi].name,
                            });
                        }
                    }
                },
                .optional => {
                    if (!seen_some or !seen_none) {
                        return self.fail(sp, "non-exhaustive match on optional: must cover both 'some(x)' and 'none'");
                    }
                },
                .bool_ty => {
                    if (!seen_true or !seen_false) {
                        return self.fail(sp, "non-exhaustive match on Bool: must cover both 'true' and 'false'");
                    }
                },
                else => {
                    return self.fail(sp, "non-exhaustive match: add a wildcard '_' arm");
                },
            }
        }

        return self.makeExpr(line, result_ty orelse types_mod.ty_void, .{ .match_expr = .{
            .scrutinee_local = scr_lid,
            .scrutinee = scr_ir,
            .arms = try ir_arms.toOwnedSlice(self.arena),
        } });
    }

    fn lowerClosure(
        self: *LowerCtx,
        params: []const ast.Param,
        ret_sig: ast.ReturnSig,
        body: ast.Block,
        line: u32,
    ) LowerError!*const ir.Expr {
        var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
        for (params) |p| {
            try ptypes.append(self.arena, try self.resolveType(p.type_expr));
        }
        const pslice = try ptypes.toOwnedSlice(self.arena);
        const ret = try self.resolveReturnSig(ret_sig);
        const fn_tid = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = pslice, .ret = ret } });

        const fid = self.next_func_id;
        self.next_func_id += 1;
        try self.functions.resize(self.arena, self.next_func_id);

        const ir_fn = try self.lowerFn(fid, "$closure", params, pslice, ret, body, false, self.cur_fn);
        self.functions.items[fid] = ir_fn;

        // If the closure needs `_M`, propagate `uses_module` up to its parent too so `_M` is available as upvalue!
        if (ir_fn.uses_module) {
            if (self.cur_fn) |p| p.uses_module = true;
        }

        return self.makeExpr(line, fn_tid, .{ .closure = fid });
    }

    fn unifyBranchTypes(self: *LowerCtx, a: TypeId, b: TypeId, sp: Span) LowerError!TypeId {
        if (a == types_mod.ty_never) return b;
        if (b == types_mod.ty_never) return a;
        if (a == b) return a;
        if (self.types.canAssign(a, b)) return a;
        if (self.types.canAssign(b, a)) return b;
        if (a == types_mod.ty_none_lit) return self.types.makeOptional(self.arena, b);
        if (b == types_mod.ty_none_lit) return self.types.makeOptional(self.arena, a);
        return self.fail(sp, "incompatible branch types");
    }
};

fn isReservedStoreMember(name: []const u8) bool {
    return std.mem.eql(u8, name, "subscribe") or
        std.mem.eql(u8, name, "mount") or
        std.mem.eql(u8, name, "unmount") or
        std.mem.eql(u8, name, "_set") or
        std.mem.eql(u8, name, "_mounted");
}

fn stmtsAlwaysExit(stmts: []const ir.Stmt) bool {
    for (stmts) |s| {
        switch (s.kind) {
            .return_void, .return_one, .return_pair, .break_stmt, .continue_stmt => return true,
            .if_stmt => |ifs| {
                if (ifs.else_stmts.len > 0 and stmtsAlwaysExit(ifs.then_stmts) and stmtsAlwaysExit(ifs.else_stmts)) {
                    return true;
                }
            },
            .block => |b| {
                if (stmtsAlwaysExit(b.stmts)) return true;
            },
            else => {},
        }
    }
    return false;
}
