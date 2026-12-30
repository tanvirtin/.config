const std = @import("std");
const foundation = @import("foundation");
const span = @import("span.zig");
const ast = @import("ast.zig");
const types = @import("types.zig");

const Span = span.Span;
const TypeId = types.TypeId;
const InternPool = foundation.intern.InternPool;
const SymId = foundation.intern.SymId;
const CheckError = error{ OutOfMemory, WriteFailed };

pub const SourceUnit = struct {
    path: []const u8,
    source: []const u8,
    program: ast.Program,
    is_entry: bool,
};

pub const Hit = struct {
    span: Span,
    def_path: []const u8,
    def_span: Span,
    label: []const u8,
};

pub const SemanticInfo = struct {
    arena: std.heap.ArenaAllocator,
    pool: InternPool,
    type_table: types.TypeTable,
    hits: []const Hit,

    pub fn deinit(self: *SemanticInfo) void {
        self.pool.deinit();
        self.arena.deinit();
    }

    pub fn hitAt(self: *const SemanticInfo, offset: u32) ?Hit {
        var best: ?Hit = null;
        var best_len: u32 = std.math.maxInt(u32);
        for (self.hits) |h| {
            if (offset >= h.span.start and offset < h.span.end) {
                const width = h.span.end - h.span.start;
                if (width <= best_len) {
                    best = h;
                    best_len = width;
                }
            }
        }
        return best;
    }
};

const DefLoc = struct {
    path: []const u8,
    span: Span,
    label: []const u8,
};

const StructFieldMeta = struct {
    sym: SymId,
    name: []const u8,
    ty: TypeId,
    def: DefLoc,
};

const StructMeta = struct {
    idx: u32,
    ty: TypeId,
    def: DefLoc,
    fields: []const StructFieldMeta,
};

const VariantMeta = struct {
    sym: SymId,
    name: []const u8,
    def: DefLoc,
    param_types: []const TypeId,
};

const EnumMeta = struct {
    idx: u32,
    ty: TypeId,
    def: DefLoc,
    variants: []const VariantMeta,
};

const MemberMeta = struct {
    sym: SymId,
    name: []const u8,
    ty: TypeId,
    def: DefLoc,
};

const StoreMeta = struct {
    def: DefLoc,
    members: []const MemberMeta,
};

const SymbolMeta = struct {
    ty: TypeId,
    def: DefLoc,
};

const LocalVar = struct {
    sym: SymId,
    ty: TypeId,
    def: DefLoc,
};

const Scope = struct {
    vars: std.ArrayListUnmanaged(LocalVar) = .empty,
};

const Checker = struct {
    arena: std.mem.Allocator,
    pool: *InternPool,
    type_table: *types.TypeTable,
    hits: std.ArrayListUnmanaged(Hit) = .empty,

    structs: std.AutoHashMapUnmanaged(SymId, StructMeta) = .empty,
    struct_by_idx: std.AutoHashMapUnmanaged(u32, StructMeta) = .empty,
    enums: std.AutoHashMapUnmanaged(SymId, EnumMeta) = .empty,
    enum_by_idx: std.AutoHashMapUnmanaged(u32, EnumMeta) = .empty,
    opaques: std.AutoHashMapUnmanaged(SymId, TypeId) = .empty,
    stores: std.AutoHashMapUnmanaged(SymId, StoreMeta) = .empty,
    globals: std.AutoHashMapUnmanaged(SymId, SymbolMeta) = .empty,
    methods: std.AutoHashMapUnmanaged(u64, SymbolMeta) = .empty,

    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    cur_store: ?SymId = null,
    cur_unit_path: []const u8 = "",
    cur_source: []const u8 = "",

    ty_buffer_id: TypeId = types.ty_invalid,
    ty_editor_buffer: TypeId = types.ty_invalid,
    ty_editor_cursor: TypeId = types.ty_invalid,
    ty_editor_diag_list: TypeId = types.ty_invalid,
    ty_children: TypeId = types.ty_invalid,

    fn methodKey(ty: TypeId, sym: SymId) u64 {
        return (@as(u64, ty) << 32) | @as(u64, @backingInt(sym));
    }

    fn registerFnSym(
        self: *Checker,
        unit: SourceUnit,
        receiver: ?[]const u8,
        name: []const u8,
        params: []const ast.Param,
        rk: types.ReturnKind,
        label: []const u8,
    ) !void {
        const sym = try self.intern(name);
        var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
        for (params) |p| try ptypes.append(self.arena, try self.resolveTypeExpr(p.type_expr));
        const fn_ty = try self.type_table.intern(self.arena, .{ .fn_ty = .{
            .params = try ptypes.toOwnedSlice(self.arena),
            .ret = rk,
        } });
        const meta = SymbolMeta{
            .ty = fn_ty,
            .def = .{ .path = unit.path, .span = nameSpanIn(unit.source, name), .label = label },
        };
        if (receiver) |recv| {
            if (try self.resolveReceiverTy(recv)) |rty| {
                try self.methods.put(self.arena, methodKey(rty, sym), meta);
            }
        } else {
            try self.globals.put(self.arena, sym, meta);
        }
    }

    fn resolveReceiverTy(self: *Checker, name: []const u8) !?TypeId {
        const sym = try self.intern(name);
        if (self.structs.get(sym)) |sm| return sm.ty;
        if (self.opaques.get(sym)) |ot| return ot;
        return null;
    }

    fn intern(self: *Checker, text: []const u8) !SymId {
        return self.pool.intern(text);
    }

    fn recordHit(self: *Checker, sp: Span, def: DefLoc) !void {
        if (sp.end <= sp.start) return;
        try self.hits.append(self.arena, .{
            .span = sp,
            .def_path = def.path,
            .def_span = def.span,
            .label = def.label,
        });
    }

    fn nameSpanIn(source: []const u8, name: []const u8) Span {
        const s_start = @intFromPtr(source.ptr);
        const s_end = s_start + source.len;
        const n_start = @intFromPtr(name.ptr);
        if (n_start >= s_start and n_start + name.len <= s_end) {
            const off: u32 = @intCast(n_start - s_start);
            return .{ .start = off, .end = off + @as(u32, @intCast(name.len)) };
        }
        return .empty;
    }

    fn declSignature(self: *Checker, source: []const u8, decl: ast.Decl) ![]const u8 {
        const raw = decl.span.slice(source);
        const end = std.mem.indexOfScalar(u8, raw, if (decl.kind == .const_decl) '=' else '{') orelse raw.len;
        const signature = std.mem.trim(u8, raw[0..end], " \t\r\n");
        var first: usize = decl.span.start;
        while (first > 0 and source[first - 1] == '\n') {
            const prior = if (std.mem.lastIndexOfScalar(u8, source[0 .. first - 1], '\n')) |i| i + 1 else 0;
            if (!std.mem.startsWith(u8, source[prior..], "//")) break;
            first = prior;
        }
        return std.fmt.allocPrint(self.arena, "{s}{s}", .{ source[first..decl.span.start], signature });
    }

    fn formatType(self: *Checker, tid: TypeId) ![]const u8 {
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try self.writeType(&out.writer, tid);
        return out.toOwnedSlice();
    }

    fn writeType(self: *const Checker, writer: *std.Io.Writer, tid: TypeId) std.Io.Writer.Error!void {
        if (tid >= self.type_table.types.items.len) {
            try writer.writeAll("<invalid>");
            return;
        }
        switch (self.type_table.types.items[tid]) {
            .number => try writer.writeAll("Number"),
            .bool_ty => try writer.writeAll("Bool"),
            .text => try writer.writeAll("Text"),
            .void_ty => try writer.writeAll("Void"),
            .error_ty => try writer.writeAll("Error"),
            .never => try writer.writeAll("Never"),
            .none_lit => try writer.writeAll("none"),
            .invalid => try writer.writeAll("<invalid>"),
            .struct_ty => |idx| try writer.writeAll(self.type_table.structs.items[idx].name),
            .enum_ty => |idx| {
                const def = self.type_table.enums.items[idx];
                try writer.writeAll(def.name);
                if (def.async_value) |value| {
                    try writer.writeByte('<');
                    try self.writeType(writer, value);
                    try writer.writeByte('>');
                }
            },
            .opaque_ty => |idx| try writer.writeAll(self.type_table.opaques.items[idx].name),
            .optional => |inner| {
                try self.writeType(writer, inner);
                try writer.writeByte('?');
            },
            .list => |inner| {
                try writer.writeAll("List<");
                try self.writeType(writer, inner);
                try writer.writeByte('>');
            },
            .map => |pair| {
                try writer.writeAll("Map<");
                try self.writeType(writer, pair.key);
                try writer.writeAll(", ");
                try self.writeType(writer, pair.val);
                try writer.writeByte('>');
            },
            .task => try writer.writeAll("Task"),
            .fn_ty => |func| {
                try writer.writeAll("fn(");
                for (func.params, 0..) |param, idx| {
                    if (idx > 0) try writer.writeAll(", ");
                    try self.writeType(writer, param);
                }
                try writer.writeByte(')');
                if (func.ret != .void_ret) try writer.writeAll(" -> ");
                switch (func.ret) {
                    .void_ret => {},
                    .single => |ty| try self.writeType(writer, ty),
                    .fallible => |val| {
                        if (val) |ty| {
                            try self.writeType(writer, ty);
                            try writer.writeAll(", ");
                        }
                        try writer.writeAll("Error?");
                    },
                }
            },
        }
    }

    fn formatBindingLabel(self: *Checker, name: []const u8, tid: TypeId) ![]const u8 {
        if (tid == types.ty_invalid) return name;
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try out.writer.print("{s}: ", .{name});
        try self.writeType(&out.writer, tid);
        return out.toOwnedSlice();
    }

    fn pushScope(self: *Checker) !void {
        try self.scopes.append(self.arena, .{});
    }

    fn popScope(self: *Checker) void {
        _ = self.scopes.pop();
    }

    fn defineLocal(self: *Checker, name: []const u8, sp: Span, ty: TypeId) !void {
        if (self.scopes.items.len == 0) return;
        const sym = try self.intern(name);
        const label = try self.formatBindingLabel(name, ty);
        const def = DefLoc{ .path = self.cur_unit_path, .span = sp, .label = label };
        try self.scopes.items[self.scopes.items.len - 1].vars.append(self.arena, .{
            .sym = sym,
            .ty = ty,
            .def = def,
        });
        try self.recordHit(sp, def);
    }

    fn lookupLocal(self: *const Checker, sym: SymId) ?LocalVar {
        var si = self.scopes.items.len;
        while (si > 0) {
            si -= 1;
            const vars = self.scopes.items[si].vars.items;
            var vi = vars.len;
            while (vi > 0) {
                vi -= 1;
                if (vars[vi].sym == sym) return vars[vi];
            }
        }
        return null;
    }

    fn registerBuiltins(self: *Checker) !void {
        const bidx: u32 = @intCast(self.type_table.opaques.items.len);
        try self.type_table.opaques.append(self.arena, .{ .name = "BufferId" });
        self.ty_buffer_id = try self.type_table.intern(self.arena, .{ .opaque_ty = bidx });
        try self.opaques.put(self.arena, try self.intern("BufferId"), self.ty_buffer_id);

        try self.registerBuiltinStruct("EditorBuffer", &.{
            .{ "id", self.ty_buffer_id },
            .{ "name", types.ty_text },
            .{ "path", types.ty_text },
            .{ "modified", types.ty_bool },
            .{ "filetype", types.ty_text },
        }, &self.ty_editor_buffer);

        try self.registerBuiltinStruct("EditorCursor", &.{
            .{ "line", types.ty_number },
            .{ "col", types.ty_number },
        }, &self.ty_editor_cursor);

        var ty_diag: TypeId = types.ty_invalid;
        try self.registerBuiltinStruct("EditorDiagnostic", &.{
            .{ "buffer", self.ty_buffer_id },
            .{ "line", types.ty_number },
            .{ "col", types.ty_number },
            .{ "severity", types.ty_number },
            .{ "message", types.ty_text },
        }, &ty_diag);
        self.ty_editor_diag_list = try self.type_table.makeList(self.arena, ty_diag);

        const cidx: u32 = @intCast(self.type_table.opaques.items.len);
        try self.type_table.opaques.append(self.arena, .{ .name = "Children" });
        self.ty_children = try self.type_table.intern(self.arena, .{ .opaque_ty = cidx });
        try self.opaques.put(self.arena, try self.intern("Children"), self.ty_children);
    }

    fn registerBuiltinStruct(
        self: *Checker,
        name: []const u8,
        fields: []const struct { []const u8, TypeId },
        out_ty: *TypeId,
    ) !void {
        const idx: u32 = @intCast(self.type_table.structs.items.len);
        var defs: std.ArrayListUnmanaged(types.StructFieldDef) = .empty;
        var metas: std.ArrayListUnmanaged(StructFieldMeta) = .empty;
        for (fields) |f| {
            try defs.append(self.arena, .{ .name = f[0], .ty = f[1], .has_default = false });
            try metas.append(self.arena, .{
                .sym = try self.intern(f[0]),
                .name = f[0],
                .ty = f[1],
                .def = .{ .path = "", .span = .empty, .label = try self.formatBindingLabel(f[0], f[1]) },
            });
        }
        try self.type_table.structs.append(self.arena, .{
            .name = name,
            .fields = try defs.toOwnedSlice(self.arena),
        });
        const tid = try self.type_table.intern(self.arena, .{ .struct_ty = idx });
        out_ty.* = tid;
        const sym = try self.intern(name);
        const sm = StructMeta{
            .idx = idx,
            .ty = tid,
            .def = .{ .path = "", .span = .empty, .label = name },
            .fields = try metas.toOwnedSlice(self.arena),
        };
        try self.structs.put(self.arena, sym, sm);
        try self.struct_by_idx.put(self.arena, idx, sm);
    }

    fn resolveTypeExpr(self: *Checker, te: ast.TypeExpr) CheckError!TypeId {
        return switch (te.kind) {
            .named => |n| {
                if (std.mem.eql(u8, n, "Number")) return types.ty_number;
                if (std.mem.eql(u8, n, "Bool")) return types.ty_bool;
                if (std.mem.eql(u8, n, "Text")) return types.ty_text;
                if (std.mem.eql(u8, n, "Error")) return types.ty_error;
                if (std.mem.eql(u8, n, "Void")) return types.ty_void;
                const sym = try self.intern(n);
                if (self.structs.get(sym)) |sm| return sm.ty;
                if (self.enums.get(sym)) |em| return em.ty;
                if (self.opaques.get(sym)) |oid| return oid;
                return types.ty_invalid;
            },
            .optional => |inner| try self.type_table.makeOptional(self.arena, try self.resolveTypeExpr(inner.*)),
            .list => |elem| try self.type_table.makeList(self.arena, try self.resolveTypeExpr(elem.*)),
            .map => |m| try self.type_table.makeMap(self.arena, try self.resolveTypeExpr(m.key.*), try self.resolveTypeExpr(m.val.*)),
            .fn_type => |ft| blk: {
                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                for (ft.params) |p| try ptypes.append(self.arena, try self.resolveTypeExpr(p));
                const rk = try self.resolveReturnSig(ft.ret.*);
                break :blk try self.type_table.intern(self.arena, .{ .fn_ty = .{
                    .params = try ptypes.toOwnedSlice(self.arena),
                    .ret = rk,
                } });
            },
        };
    }

    fn resolveReturnSig(self: *Checker, rs: ast.ReturnSig) CheckError!types.ReturnKind {
        return switch (rs) {
            .void_ret => .void_ret,
            .single => |te| .{ .single = try self.resolveTypeExpr(te) },
            .fallible => |maybe| .{ .fallible = if (maybe) |te| try self.resolveTypeExpr(te) else null },
        };
    }

    fn returnValType(rk: types.ReturnKind) TypeId {
        return switch (rk) {
            .void_ret => types.ty_void,
            .single => |t| t,
            .fallible => |v| v orelse types.ty_error,
        };
    }

    fn registerTypeNames(self: *Checker, unit: SourceUnit) !void {
        for (unit.program.decls) |decl| {
            switch (decl.kind) {
                .struct_decl => |sd| {
                    const sym = try self.intern(sd.name);
                    if (self.structs.contains(sym)) continue;
                    const idx: u32 = @intCast(self.type_table.structs.items.len);
                    try self.type_table.structs.append(self.arena, .{ .name = sd.name, .fields = &.{} });
                    const tid = try self.type_table.intern(self.arena, .{ .struct_ty = idx });
                    const def = DefLoc{
                        .path = unit.path,
                        .span = nameSpanIn(unit.source, sd.name),
                        .label = try self.declSignature(unit.source, decl),
                    };
                    const sm = StructMeta{ .idx = idx, .ty = tid, .def = def, .fields = &.{} };
                    try self.structs.put(self.arena, sym, sm);
                    try self.struct_by_idx.put(self.arena, idx, sm);
                },
                .enum_decl => |ed| {
                    const sym = try self.intern(ed.name);
                    if (self.enums.contains(sym)) continue;
                    const idx: u32 = @intCast(self.type_table.enums.items.len);
                    try self.type_table.enums.append(self.arena, .{
                        .name = ed.name,
                        .backing = .none,
                        .is_tagged = false,
                        .variants = &.{},
                    });
                    const tid = try self.type_table.intern(self.arena, .{ .enum_ty = idx });
                    const def = DefLoc{
                        .path = unit.path,
                        .span = nameSpanIn(unit.source, ed.name),
                        .label = try self.declSignature(unit.source, decl),
                    };
                    const em = EnumMeta{ .idx = idx, .ty = tid, .def = def, .variants = &.{} };
                    try self.enums.put(self.arena, sym, em);
                    try self.enum_by_idx.put(self.arena, idx, em);
                },
                .extern_decl => |ex| {
                    for (ex.members) |m| {
                        if (m.kind == .opaque_type) {
                            const oname = m.kind.opaque_type;
                            const sym = try self.intern(oname);
                            if (self.opaques.contains(sym)) continue;
                            const idx: u32 = @intCast(self.type_table.opaques.items.len);
                            try self.type_table.opaques.append(self.arena, .{ .name = oname });
                            const tid = try self.type_table.intern(self.arena, .{ .opaque_ty = idx });
                            try self.opaques.put(self.arena, sym, tid);
                        }
                    }
                },
                else => {},
            }
        }
    }

    fn registerSignatures(self: *Checker, unit: SourceUnit) !void {
        for (unit.program.decls) |decl| {
            switch (decl.kind) {
                .struct_decl => |sd| {
                    const sym = try self.intern(sd.name);
                    const sm = self.structs.getPtr(sym) orelse continue;
                    var fdefs: std.ArrayListUnmanaged(types.StructFieldDef) = .empty;
                    var fmetas: std.ArrayListUnmanaged(StructFieldMeta) = .empty;
                    for (sd.fields) |f| {
                        const fty = try self.resolveTypeExpr(f.type_expr);
                        try fdefs.append(self.arena, .{ .name = f.name, .ty = fty, .has_default = f.default != null });
                        try fmetas.append(self.arena, .{
                            .sym = try self.intern(f.name),
                            .name = f.name,
                            .ty = fty,
                            .def = .{
                                .path = unit.path,
                                .span = nameSpanIn(unit.source, f.name),
                                .label = f.span.slice(unit.source),
                            },
                        });
                    }
                    self.type_table.structs.items[sm.idx].fields = try fdefs.toOwnedSlice(self.arena);
                    sm.fields = try fmetas.toOwnedSlice(self.arena);
                    try self.struct_by_idx.put(self.arena, sm.idx, sm.*);
                },
                .enum_decl => |ed| {
                    const sym = try self.intern(ed.name);
                    const em = self.enums.getPtr(sym) orelse continue;
                    var vmetas: std.ArrayListUnmanaged(VariantMeta) = .empty;
                    for (ed.variants) |v| {
                        var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                        for (v.params) |p| try ptypes.append(self.arena, try self.resolveTypeExpr(p.type_expr));
                        try vmetas.append(self.arena, .{
                            .sym = try self.intern(v.name),
                            .name = v.name,
                            .def = .{
                                .path = unit.path,
                                .span = nameSpanIn(unit.source, v.name),
                                .label = v.span.slice(unit.source),
                            },
                            .param_types = try ptypes.toOwnedSlice(self.arena),
                        });
                    }
                    em.variants = try vmetas.toOwnedSlice(self.arena);
                    try self.enum_by_idx.put(self.arena, em.idx, em.*);
                },
                .fn_decl => |fd| {
                    const inner = try self.resolveReturnSig(fd.ret);
                    const rk: types.ReturnKind = if (fd.is_async) .{ .single = try self.type_table.makeTask(self.arena, inner) } else inner;
                    try self.registerFnSym(unit, fd.receiver, fd.name, fd.params, rk, try self.declSignature(unit.source, decl));
                },
                .const_decl => |cd| {
                    const sym = try self.intern(cd.name);
                    const ty = if (cd.type_ann) |ann| try self.resolveTypeExpr(ann) else types.ty_invalid;
                    const label = if (cd.type_ann != null)
                        try self.declSignature(unit.source, decl)
                    else
                        try self.formatBindingLabel(cd.name, ty);
                    try self.globals.put(self.arena, sym, .{
                        .ty = ty,
                        .def = .{
                            .path = unit.path,
                            .span = nameSpanIn(unit.source, cd.name),
                            .label = label,
                        },
                    });
                },
                .extern_decl => |ex| {
                    for (ex.members) |m| {
                        if (m.kind == .fn_decl) {
                            const fd = m.kind.fn_decl;
                            const inner = try self.resolveReturnSig(fd.ret);
                            const rk: types.ReturnKind = if (fd.is_async) .{ .single = try self.type_table.makeTask(self.arena, inner) } else inner;
                            try self.registerFnSym(unit, fd.receiver, fd.name, fd.params, rk, m.span.slice(unit.source));
                        }
                    }
                },
                .store_decl => |sd| {
                    const sym = try self.intern(sd.name);
                    var members: std.ArrayListUnmanaged(MemberMeta) = .empty;
                    for (sd.members) |m| {
                        switch (m.kind) {
                            .state_decl => |st| {
                                const sty = try self.resolveTypeExpr(st.type_expr);
                                try members.append(self.arena, .{
                                    .sym = try self.intern(st.name),
                                    .name = st.name,
                                    .ty = sty,
                                    .def = .{
                                        .path = unit.path,
                                        .span = nameSpanIn(unit.source, st.name),
                                        .label = try self.formatBindingLabel(st.name, sty),
                                    },
                                });
                            },
                            .derive_decl => |dv| {
                                const result = if (dv.type_ann) |ann| try self.resolveTypeExpr(ann) else types.ty_invalid;
                                const dty = if (dv.async_spec != null) try self.type_table.makeAsync(self.arena, result) else result;
                                try members.append(self.arena, .{
                                    .sym = try self.intern(dv.name),
                                    .name = dv.name,
                                    .ty = dty,
                                    .def = .{
                                        .path = unit.path,
                                        .span = nameSpanIn(unit.source, dv.name),
                                        .label = try self.formatBindingLabel(dv.name, dty),
                                    },
                                });
                            },
                            .fn_decl => |fd| {
                                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                                for (fd.params) |p| try ptypes.append(self.arena, try self.resolveTypeExpr(p.type_expr));
                                const inner = try self.resolveReturnSig(fd.ret);
                                const rk: types.ReturnKind = if (fd.is_async) .{ .single = try self.type_table.makeTask(self.arena, inner) } else inner;
                                const fn_ty = try self.type_table.intern(self.arena, .{ .fn_ty = .{
                                    .params = try ptypes.toOwnedSlice(self.arena),
                                    .ret = rk,
                                } });
                                const raw = m.span.slice(unit.source);
                                const brace = std.mem.indexOfScalar(u8, raw, '{') orelse raw.len;
                                try members.append(self.arena, .{
                                    .sym = try self.intern(fd.name),
                                    .name = fd.name,
                                    .ty = fn_ty,
                                    .def = .{
                                        .path = unit.path,
                                        .span = nameSpanIn(unit.source, fd.name),
                                        .label = std.mem.trim(u8, raw[0..brace], " \t\r\n"),
                                    },
                                });
                            },
                            .on_decl, .invariant_decl => {},
                        }
                    }
                    try self.stores.put(self.arena, sym, .{
                        .def = .{
                            .path = unit.path,
                            .span = nameSpanIn(unit.source, sd.name),
                            .label = try self.declSignature(unit.source, decl),
                        },
                        .members = try members.toOwnedSlice(self.arena),
                    });
                },
                .view_decl => |vd| {
                    const sym = try self.intern(vd.name);
                    try self.globals.put(self.arena, sym, .{
                        .ty = types.ty_void,
                        .def = .{
                            .path = unit.path,
                            .span = nameSpanIn(unit.source, vd.name),
                            .label = try self.declSignature(unit.source, decl),
                        },
                    });
                },
                .test_decl, .invalid => {},
            }
        }
    }

    fn checkTypeExprRefs(self: *Checker, te: ast.TypeExpr) CheckError!void {
        switch (te.kind) {
            .named => |n| {
                const sym = try self.intern(n);
                if (self.structs.get(sym)) |sm| {
                    try self.recordHit(te.span, sm.def);
                } else if (self.enums.get(sym)) |em| {
                    try self.recordHit(te.span, em.def);
                }
            },
            .optional => |inner| try self.checkTypeExprRefs(inner.*),
            .list => |elem| try self.checkTypeExprRefs(elem.*),
            .map => |m| {
                try self.checkTypeExprRefs(m.key.*);
                try self.checkTypeExprRefs(m.val.*);
            },
            .fn_type => |ft| {
                for (ft.params) |p| try self.checkTypeExprRefs(p);
                switch (ft.ret.*) {
                    .void_ret => {},
                    .single => |r| try self.checkTypeExprRefs(r),
                    .fallible => |r| if (r) |rt| try self.checkTypeExprRefs(rt),
                }
            },
        }
    }

    fn checkEntryUnit(self: *Checker, unit: SourceUnit) !void {
        self.cur_unit_path = unit.path;
        self.cur_source = unit.source;

        for (unit.program.decls) |decl| {
            switch (decl.kind) {
                .const_decl => |cd| {
                    if (cd.type_ann) |ann| try self.checkTypeExprRefs(ann);
                    const inferred = try self.checkExpr(cd.value);
                    const sym = try self.intern(cd.name);
                    if (self.globals.getPtr(sym)) |g| {
                        if (g.ty == types.ty_invalid and inferred != types.ty_invalid) {
                            g.ty = inferred;
                            g.def.label = try self.formatBindingLabel(cd.name, inferred);
                        }
                        try self.recordHit(g.def.span, g.def);
                    }
                },
                .struct_decl => |sd| {
                    const sym = try self.intern(sd.name);
                    if (self.structs.get(sym)) |sm| {
                        try self.recordHit(sm.def.span, sm.def);
                        for (sm.fields) |fm| try self.recordHit(fm.def.span, fm.def);
                    }
                    for (sd.fields) |f| {
                        try self.checkTypeExprRefs(f.type_expr);
                        if (f.default) |def_expr| _ = try self.checkExpr(def_expr);
                    }
                },
                .enum_decl => |ed| {
                    const sym = try self.intern(ed.name);
                    if (self.enums.get(sym)) |em| {
                        try self.recordHit(em.def.span, em.def);
                        for (em.variants) |vm| try self.recordHit(vm.def.span, vm.def);
                    }
                    for (ed.variants) |v| {
                        for (v.params) |p| try self.checkTypeExprRefs(p.type_expr);
                        if (v.explicit_value) |ev| _ = try self.checkExpr(ev);
                    }
                },
                .fn_decl => |fd| {
                    const sym = try self.intern(fd.name);
                    if (self.globals.get(sym)) |g| try self.recordHit(g.def.span, g.def);
                    try self.checkFnBody(fd.params, fd.ret, fd.body);
                },
                .store_decl => |sd| {
                    const sym = try self.intern(sd.name);
                    if (self.stores.get(sym)) |sm| {
                        try self.recordHit(sm.def.span, sm.def);
                        for (sm.members) |mm| try self.recordHit(mm.def.span, mm.def);
                    }
                    const prev_store = self.cur_store;
                    self.cur_store = sym;
                    defer self.cur_store = prev_store;
                    for (sd.members) |m| {
                        switch (m.kind) {
                            .state_decl => |st| {
                                try self.checkTypeExprRefs(st.type_expr);
                                _ = try self.checkExpr(st.init);
                            },
                            .derive_decl => |dv| {
                                if (dv.type_ann) |ann| try self.checkTypeExprRefs(ann);
                                const dty = try self.checkExpr(dv.value);
                                if (dv.async_spec) |spec| {
                                    try self.checkFnBody(&.{spec.param}, .{ .single = dv.type_ann.? }, spec.body);
                                    continue;
                                }
                                if (self.stores.getPtr(sym)) |sm| {
                                    const dsym = try self.intern(dv.name);
                                    for (@constCast(sm.members)) |*mm| {
                                        if (mm.sym == dsym and mm.ty == types.ty_invalid and dty != types.ty_invalid) {
                                            mm.ty = dty;
                                            mm.def.label = try self.formatBindingLabel(dv.name, dty);
                                        }
                                    }
                                }
                            },
                            .on_decl => |od| _ = try self.checkBlock(od.body),
                            .invariant_decl => |inv| _ = try self.checkExpr(inv.cond),
                            .fn_decl => |fd| try self.checkFnBody(fd.params, fd.ret, fd.body),
                        }
                    }
                },
                .view_decl => |vd| {
                    const sym = try self.intern(vd.name);
                    if (self.globals.get(sym)) |g| try self.recordHit(g.def.span, g.def);
                    try self.pushScope();
                    defer self.popScope();
                    for (vd.params) |p| {
                        try self.checkTypeExprRefs(p.type_expr);
                        const pty = try self.resolveTypeExpr(p.type_expr);
                        try self.defineLocal(p.name, nameSpanIn(unit.source, p.name), pty);
                    }
                    for (vd.host_configs) |hc| _ = try self.checkExpr(hc.value);
                    for (vd.members) |m| {
                        switch (m.kind) {
                            .state_decl => |st| {
                                try self.checkTypeExprRefs(st.type_expr);
                                const sty = try self.resolveTypeExpr(st.type_expr);
                                _ = try self.checkExpr(st.init);
                                try self.defineLocal(st.name, nameSpanIn(unit.source, st.name), sty);
                            },
                            .derive_decl => |dv| {
                                if (dv.type_ann) |ann| try self.checkTypeExprRefs(ann);
                                const ann_ty = if (dv.type_ann) |ann| try self.resolveTypeExpr(ann) else types.ty_invalid;
                                const val_ty = try self.checkExpr(dv.value);
                                try self.defineLocal(dv.name, nameSpanIn(unit.source, dv.name), if (ann_ty != types.ty_invalid) ann_ty else val_ty);
                            },
                            .const_decl => |cd| {
                                if (cd.type_ann) |ann| try self.checkTypeExprRefs(ann);
                                const ann_ty = if (cd.type_ann) |ann| try self.resolveTypeExpr(ann) else types.ty_invalid;
                                const val_ty = try self.checkExpr(cd.value);
                                try self.defineLocal(cd.name, nameSpanIn(unit.source, cd.name), if (ann_ty != types.ty_invalid) ann_ty else val_ty);
                            },
                            .timer_decl => |td| {
                                _ = try self.checkExpr(td.delay);
                                if (td.when_cond) |wc| _ = try self.checkExpr(wc);
                                _ = try self.checkBlock(td.body);
                            },
                            .fn_decl => |fd| try self.checkFnBody(fd.params, fd.ret, fd.body),
                        }
                    }
                    _ = try self.checkExpr(vd.root);
                },
                .extern_decl => |ex| {
                    for (ex.members) |m| {
                        if (m.kind == .fn_decl) {
                            const fd = m.kind.fn_decl;
                            for (fd.params) |p| try self.checkTypeExprRefs(p.type_expr);
                        }
                    }
                },
                .test_decl => |td| _ = try self.checkBlock(td.body),
                .invalid => {},
            }
        }
    }

    fn checkFnBody(self: *Checker, params: []const ast.Param, ret: ast.ReturnSig, body: ast.Block) !void {
        switch (ret) {
            .void_ret => {},
            .single => |r| try self.checkTypeExprRefs(r),
            .fallible => |r| if (r) |rt| try self.checkTypeExprRefs(rt),
        }
        try self.pushScope();
        defer self.popScope();
        for (params) |p| {
            try self.checkTypeExprRefs(p.type_expr);
            const pty = try self.resolveTypeExpr(p.type_expr);
            try self.defineLocal(p.name, nameSpanIn(self.cur_source, p.name), pty);
        }
        _ = try self.checkBlock(body);
    }

    fn checkBlock(self: *Checker, blk: ast.Block) CheckError!TypeId {
        try self.pushScope();
        defer self.popScope();
        for (blk.stmts) |stmt| try self.checkStmt(stmt);
        if (blk.tail) |tail| return self.checkExpr(tail);
        return types.ty_void;
    }

    fn checkStmt(self: *Checker, stmt: ast.Stmt) CheckError!void {
        switch (stmt.kind) {
            .binding => |b| {
                const vty = try self.checkExpr(b.value);
                if (b.first.type_ann) |ann| try self.checkTypeExprRefs(ann);
                const first_ty = if (b.first.type_ann) |ann| try self.resolveTypeExpr(ann) else vty;
                if (b.first.name) |n| {
                    try self.defineLocal(n, nameSpanIn(self.cur_source, n), first_ty);
                }
                if (b.second) |sec| {
                    if (sec.type_ann) |ann| try self.checkTypeExprRefs(ann);
                    const sec_ty = if (sec.type_ann) |ann| try self.resolveTypeExpr(ann) else try self.type_table.makeOptional(self.arena, types.ty_error);
                    if (sec.name) |n| {
                        try self.defineLocal(n, nameSpanIn(self.cur_source, n), sec_ty);
                    }
                }
            },
            .assign => |as| {
                _ = try self.checkExpr(as.target);
                _ = try self.checkExpr(as.value);
            },
            .defer_stmt => |inner| try self.checkStmt(inner.*),
            .defer_cancel => |blk| _ = try self.checkBlock(blk),
            .return_stmt => |r| {
                if (r.first) |f| _ = try self.checkExpr(f);
                if (r.second) |s| _ = try self.checkExpr(s);
            },
            .break_stmt, .continue_stmt, .invalid => {},
            .if_stmt => |ifs| {
                try self.pushScope();
                switch (ifs.cond) {
                    .expr => |ce| _ = try self.checkExpr(ce),
                    .let_bind => |lb| {
                        const vty = try self.checkExpr(lb.value);
                        const inner = self.type_table.unwrapOptional(vty) orelse types.ty_invalid;
                        try self.defineLocal(lb.name, nameSpanIn(self.cur_source, lb.name), inner);
                    },
                }
                _ = try self.checkBlock(ifs.then_block);
                self.popScope();
                if (ifs.else_branch) |eb| {
                    switch (eb) {
                        .block => |blk| _ = try self.checkBlock(blk),
                        .else_if => |s| try self.checkStmt(s.*),
                    }
                }
            },
            .while_stmt => |ws| {
                _ = try self.checkExpr(ws.cond);
                _ = try self.checkBlock(ws.body);
            },
            .for_stmt => |fs| {
                const iter_ty = try self.checkExpr(fs.iter);
                try self.pushScope();
                defer self.popScope();
                try self.bindForVars(fs.var_a, fs.var_b, iter_ty);
                _ = try self.checkBlock(fs.body);
            },
            .block_stmt => |blk| _ = try self.checkBlock(blk),
            .expr_stmt => |e| _ = try self.checkExpr(e),
        }
    }

    fn bindForVars(self: *Checker, var_a: []const u8, var_b: ?[]const u8, iter_ty: TypeId) !void {
        const sp_a = nameSpanIn(self.cur_source, var_a);
        if (iter_ty < self.type_table.types.items.len) {
            switch (self.type_table.get(iter_ty)) {
                .list => |elem| {
                    if (var_b) |vb| {
                        try self.defineLocal(var_a, sp_a, types.ty_number);
                        try self.defineLocal(vb, nameSpanIn(self.cur_source, vb), elem);
                    } else {
                        try self.defineLocal(var_a, sp_a, elem);
                    }
                    return;
                },
                .map => |m| {
                    try self.defineLocal(var_a, sp_a, m.key);
                    if (var_b) |vb| try self.defineLocal(vb, nameSpanIn(self.cur_source, vb), m.val);
                    return;
                },
                else => {},
            }
        }
        try self.defineLocal(var_a, sp_a, types.ty_number);
        if (var_b) |vb| try self.defineLocal(vb, nameSpanIn(self.cur_source, vb), types.ty_invalid);
    }

    fn checkMatchPatBinds(self: *Checker, pat: ast.MatchPat, scr_ty: TypeId) !void {
        switch (pat.kind) {
            .some_bind => |name| {
                const inner = if (scr_ty < self.type_table.types.items.len)
                    self.type_table.unwrapOptional(scr_ty) orelse types.ty_invalid
                else
                    types.ty_invalid;
                try self.defineLocal(name, nameSpanIn(self.cur_source, name), inner);
            },
            .enum_variant => |ev| {
                var em_opt: ?EnumMeta = null;
                if (ev.type_name) |tn| {
                    em_opt = self.enums.get(try self.intern(tn));
                } else if (scr_ty < self.type_table.types.items.len) {
                    const base = self.type_table.unwrapOptional(scr_ty) orelse scr_ty;
                    if (self.type_table.get(base) == .enum_ty) {
                        const idx = self.type_table.get(base).enum_ty;
                        const def = self.type_table.enums.items[idx];
                        if (def.async_value != null) {
                            const tag = def.findVariant(ev.variant) orelse return;
                            const fields = def.variants[tag].fields;
                            for (ev.bindings, 0..) |name, i| {
                                const ty = if (i < fields.len) fields[i].ty else types.ty_invalid;
                                try self.defineLocal(name, nameSpanIn(self.cur_source, name), ty);
                            }
                            return;
                        }
                        em_opt = self.enum_by_idx.get(idx);
                    }
                }
                if (em_opt) |em| {
                    const vsym = try self.intern(ev.variant);
                    for (em.variants) |vm| {
                        if (vm.sym == vsym) {
                            try self.recordHit(nameSpanIn(self.cur_source, ev.variant), vm.def);
                            for (ev.bindings, 0..) |bname, bi| {
                                const bty = if (bi < vm.param_types.len) vm.param_types[bi] else types.ty_invalid;
                                try self.defineLocal(bname, nameSpanIn(self.cur_source, bname), bty);
                            }
                            return;
                        }
                    }
                }
                for (ev.bindings) |bname| {
                    try self.defineLocal(bname, nameSpanIn(self.cur_source, bname), types.ty_invalid);
                }
            },
            else => {},
        }
    }

    fn checkSvgChild(self: *Checker, ch: ast.SvgChild) CheckError!void {
        switch (ch.kind) {
            .node => |n| _ = try self.checkExpr(n),
            .expr => |e| _ = try self.checkExpr(e),
            .text => {},
            .svg_if => |si| {
                try self.pushScope();
                switch (si.cond) {
                    .expr => |ce| _ = try self.checkExpr(ce),
                    .let_bind => |lb| {
                        const vty = try self.checkExpr(lb.value);
                        const inner = self.type_table.unwrapOptional(vty) orelse types.ty_invalid;
                        try self.defineLocal(lb.name, nameSpanIn(self.cur_source, lb.name), inner);
                    },
                }
                for (si.then_children) |c| try self.checkSvgChild(c);
                self.popScope();
                for (si.else_children) |c| try self.checkSvgChild(c);
            },
            .svg_for => |sf| {
                const iter_ty = try self.checkExpr(sf.iter);
                try self.pushScope();
                defer self.popScope();
                try self.bindForVars(sf.var_a, sf.var_b, iter_ty);
                if (sf.key_expr) |ke| _ = try self.checkExpr(ke);
                for (sf.children) |c| try self.checkSvgChild(c);
            },
            .svg_match => |sm| {
                const scr_ty = try self.checkExpr(sm.scrutinee);
                for (sm.arms) |arm| {
                    try self.pushScope();
                    try self.checkMatchPatBinds(arm.pattern, scr_ty);
                    for (arm.children) |c| try self.checkSvgChild(c);
                    self.popScope();
                }
            },
        }
    }

    fn checkExpr(self: *Checker, expr: *const ast.Expr) CheckError!TypeId {
        switch (expr.kind) {
            .number => return types.ty_number,
            .string => return types.ty_text,
            .bool_lit => return types.ty_bool,
            .none_lit => return types.ty_none_lit,
            .invalid => return types.ty_invalid,
            .ident => |name| {
                const sym = try self.intern(name);
                if (self.lookupLocal(sym)) |lv| {
                    try self.recordHit(expr.span, lv.def);
                    return lv.ty;
                }
                if (self.cur_store) |ssym| {
                    if (self.stores.get(ssym)) |sm| {
                        for (sm.members) |mm| {
                            if (mm.sym == sym) {
                                try self.recordHit(expr.span, mm.def);
                                return mm.ty;
                            }
                        }
                    }
                }
                if (self.globals.get(sym)) |g| {
                    try self.recordHit(expr.span, g.def);
                    return g.ty;
                }
                if (self.stores.get(sym)) |sm| {
                    try self.recordHit(expr.span, sm.def);
                    return types.ty_invalid;
                }
                if (self.structs.get(sym)) |sm| {
                    try self.recordHit(expr.span, sm.def);
                    return sm.ty;
                }
                if (self.enums.get(sym)) |em| {
                    try self.recordHit(expr.span, em.def);
                    return em.ty;
                }
                return types.ty_invalid;
            },
            .enum_shorthand => |es| {
                for (es.args) |a| _ = try self.checkExpr(a.value);
                return types.ty_invalid;
            },
            .unary => |u| {
                const ty = try self.checkExpr(u.operand);
                return switch (u.op) {
                    .neg => types.ty_number,
                    .not => types.ty_bool,
                    .try_op => ty,
                    .await_op => switch (self.type_table.get(ty)) {
                        .task => |ret| returnValType(ret),
                        else => types.ty_invalid,
                    },
                };
            },
            .try_catch => |tc| {
                const tty = try self.checkExpr(tc.try_expr);
                try self.pushScope();
                if (tc.err_name) |en| try self.defineLocal(en, nameSpanIn(self.cur_source, en), types.ty_error);
                const cty = try self.checkBlock(tc.catch_block);
                self.popScope();
                return if (tty != types.ty_invalid) tty else cty;
            },
            .binary => |b| {
                const lt = try self.checkExpr(b.lhs);
                const rt = try self.checkExpr(b.rhs);
                return switch (b.op) {
                    .or_op, .and_op, .eq, .ne, .lt, .le, .gt, .ge => types.ty_bool,
                    .coalesce => if (lt < self.type_table.types.items.len)
                        self.type_table.unwrapOptional(lt) orelse rt
                    else
                        rt,
                    .add, .sub, .mul, .div, .mod, .range_excl, .range_incl => types.ty_number,
                };
            },
            .field => |f| {
                const field_span = Span{
                    .start = expr.span.end -| @as(u32, @intCast(f.name.len)),
                    .end = expr.span.end,
                };
                if (f.object.kind == .ident) {
                    const qname = f.object.kind.ident;
                    const qsym = try self.intern(qname);
                    if (std.mem.eql(u8, qname, "editor")) {
                        if (std.mem.eql(u8, f.name, "buffer")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "buffer: EditorBuffer" });
                            return self.ty_editor_buffer;
                        }
                        if (std.mem.eql(u8, f.name, "cursor")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "cursor: EditorCursor" });
                            return self.ty_editor_cursor;
                        }
                        if (std.mem.eql(u8, f.name, "diagnostics")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "diagnostics: List<EditorDiagnostic>" });
                            return self.ty_editor_diag_list;
                        }
                        if (std.mem.eql(u8, f.name, "mode")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "mode: Text" });
                            return types.ty_text;
                        }
                    }
                    if (self.stores.get(qsym)) |sm| {
                        try self.recordHit(f.object.span, sm.def);
                        const fsym = try self.intern(f.name);
                        for (sm.members) |mm| {
                            if (mm.sym == fsym) {
                                try self.recordHit(field_span, mm.def);
                                return mm.ty;
                            }
                        }
                        return types.ty_invalid;
                    }
                    if (self.enums.get(qsym)) |em| {
                        try self.recordHit(f.object.span, em.def);
                        const vsym = try self.intern(f.name);
                        for (em.variants) |vm| {
                            if (vm.sym == vsym) {
                                try self.recordHit(field_span, vm.def);
                                return em.ty;
                            }
                        }
                        return em.ty;
                    }
                    if (self.structs.get(qsym)) |sm| {
                        try self.recordHit(f.object.span, sm.def);
                        if (self.methods.get(methodKey(sm.ty, try self.intern(f.name)))) |mm| {
                            try self.recordHit(field_span, mm.def);
                            return mm.ty;
                        }
                    }
                    if (self.opaques.get(qsym)) |ot| {
                        if (self.methods.get(methodKey(ot, try self.intern(f.name)))) |mm| {
                            try self.recordHit(field_span, mm.def);
                            return mm.ty;
                        }
                    }
                }
                const obj_ty = try self.checkExpr(f.object);
                if (obj_ty >= self.type_table.types.items.len) return types.ty_invalid;
                const fsym = try self.intern(f.name);
                if (self.methods.get(methodKey(obj_ty, fsym))) |mm| {
                    try self.recordHit(field_span, mm.def);
                    return mm.ty;
                }
                switch (self.type_table.get(obj_ty)) {
                    .fn_ty => |func| {
                        if (func.ret != .single or self.type_table.get(func.ret.single) != .task) return types.ty_invalid;
                        switch (f.object.kind) {
                            .ident => |name| {
                                const store = self.stores.get(self.cur_store orelse return types.ty_invalid) orelse return types.ty_invalid;
                                const id = try self.intern(name);
                                if (self.lookupLocal(id) != null) return types.ty_invalid;
                                for (store.members) |member| {
                                    if (member.sym == id) break;
                                } else return types.ty_invalid;
                            },
                            .field => |member| {
                                if (member.object.kind != .ident or !self.stores.contains(try self.intern(member.object.kind.ident))) return types.ty_invalid;
                            },
                            else => return types.ty_invalid,
                        }
                        const label: []const u8 = if (std.mem.eql(u8, f.name, "pending"))
                            "pending: Bool"
                        else if (std.mem.eql(u8, f.name, "error"))
                            "error: Error?"
                        else if (std.mem.eql(u8, f.name, "reset"))
                            "fn reset()"
                        else
                            return types.ty_invalid;
                        try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = label });
                        if (std.mem.eql(u8, f.name, "pending")) return types.ty_bool;
                        if (std.mem.eql(u8, f.name, "error")) return self.type_table.makeOptional(self.arena, types.ty_error);
                        return types.ty_void;
                    },
                    .struct_ty => |sidx| {
                        if (self.struct_by_idx.get(sidx)) |sm| {
                            for (sm.fields) |fm| {
                                if (fm.sym == fsym) {
                                    try self.recordHit(field_span, fm.def);
                                    return fm.ty;
                                }
                            }
                        }
                        return types.ty_invalid;
                    },
                    .list => {
                        if (std.mem.eql(u8, f.name, "len")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "len: Number" });
                            return types.ty_number;
                        }
                        return types.ty_invalid;
                    },
                    .text => {
                        if (std.mem.eql(u8, f.name, "bytes")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "bytes: Number" });
                            return types.ty_number;
                        }
                        return types.ty_invalid;
                    },
                    .error_ty => {
                        if (std.mem.eql(u8, f.name, "message")) {
                            try self.recordHit(field_span, .{ .path = "", .span = .empty, .label = "message: Text" });
                            return types.ty_text;
                        }
                        return types.ty_invalid;
                    },
                    else => return types.ty_invalid,
                }
            },
            .call => |c| {
                const callee_ty = try self.checkExpr(c.callee);
                for (c.args) |arg| _ = try self.checkExpr(arg.value);
                if (c.callee.kind == .field) {
                    const fld = c.callee.kind.field;
                    if (std.mem.eql(u8, fld.name, "get")) {
                        const obj_ty = try self.checkExpr(fld.object);
                        if (obj_ty < self.type_table.types.items.len and self.type_table.get(obj_ty) == .list) {
                            return try self.type_table.makeOptional(self.arena, self.type_table.get(obj_ty).list);
                        }
                    }
                }
                if (callee_ty < self.type_table.types.items.len and self.type_table.get(callee_ty) == .fn_ty) {
                    return returnValType(self.type_table.get(callee_ty).fn_ty.ret);
                }
                if (c.callee.kind == .ident) {
                    const name = c.callee.kind.ident;
                    if (std.mem.eql(u8, name, "format") or std.mem.eql(u8, name, "lower") or std.mem.eql(u8, name, "upper") or std.mem.eql(u8, name, "tostring")) return types.ty_text;
                    if (std.mem.eql(u8, name, "len") or std.mem.eql(u8, name, "byte_len") or std.mem.eql(u8, name, "div")) return types.ty_number;
                    if (std.mem.eql(u8, name, "contains")) return types.ty_bool;
                }
                return types.ty_invalid;
            },
            .index => |ix| {
                const obj_ty = try self.checkExpr(ix.object);
                _ = try self.checkExpr(ix.idx);
                if (obj_ty >= self.type_table.types.items.len) return types.ty_invalid;
                return switch (self.type_table.get(obj_ty)) {
                    .list => |elem| elem,
                    .map => |m| try self.type_table.makeOptional(self.arena, m.val),
                    else => types.ty_invalid,
                };
            },
            .block => |blk| return self.checkBlock(blk),
            .if_expr => |ie| {
                try self.pushScope();
                switch (ie.cond) {
                    .expr => |ce| _ = try self.checkExpr(ce),
                    .let_bind => |lb| {
                        const vty = try self.checkExpr(lb.value);
                        const inner = self.type_table.unwrapOptional(vty) orelse types.ty_invalid;
                        try self.defineLocal(lb.name, nameSpanIn(self.cur_source, lb.name), inner);
                    },
                }
                const tt = try self.checkBlock(ie.then_block);
                self.popScope();
                const et = try self.checkExpr(ie.else_expr);
                return if (tt != types.ty_invalid and tt != types.ty_none_lit) tt else et;
            },
            .match_expr => |me| {
                const scr_ty = try self.checkExpr(me.scrutinee);
                var result_ty: TypeId = types.ty_invalid;
                for (me.arms) |arm| {
                    try self.pushScope();
                    try self.checkMatchPatBinds(arm.pattern, scr_ty);
                    const bty = try self.checkExpr(arm.body);
                    self.popScope();
                    if (result_ty == types.ty_invalid and bty != types.ty_invalid) result_ty = bty;
                }
                return result_ty;
            },
            .closure => |cl| {
                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                for (cl.params) |p| try ptypes.append(self.arena, try self.resolveTypeExpr(p.type_expr));
                const rk = try self.resolveReturnSig(cl.ret);
                try self.checkFnBody(cl.params, cl.ret, cl.body);
                return try self.type_table.intern(self.arena, .{ .fn_ty = .{
                    .params = try ptypes.toOwnedSlice(self.arena),
                    .ret = rk,
                } });
            },
            .list_lit => |items| {
                var elem_ty: TypeId = types.ty_invalid;
                for (items) |it| {
                    const t = try self.checkExpr(it);
                    if (elem_ty == types.ty_invalid and t != types.ty_invalid) elem_ty = t;
                }
                if (elem_ty == types.ty_invalid) return types.ty_invalid;
                return try self.type_table.makeList(self.arena, elem_ty);
            },
            .map_lit => |entries| {
                var kt: TypeId = types.ty_invalid;
                var vt: TypeId = types.ty_invalid;
                for (entries) |ent| {
                    const k = try self.checkExpr(ent.key);
                    const v = try self.checkExpr(ent.value);
                    if (kt == types.ty_invalid and k != types.ty_invalid) kt = k;
                    if (vt == types.ty_invalid and v != types.ty_invalid) vt = v;
                }
                if (kt == types.ty_invalid or vt == types.ty_invalid) return types.ty_invalid;
                return try self.type_table.makeMap(self.arena, kt, vt);
            },
            .struct_lit => |sl| {
                const sym = try self.intern(sl.type_name);
                const sm_opt = self.structs.get(sym);
                if (sm_opt) |sm| {
                    try self.recordHit(nameSpanIn(self.cur_source, sl.type_name), sm.def);
                }
                for (sl.fields) |fi| {
                    _ = try self.checkExpr(fi.value);
                    if (sm_opt) |sm| {
                        const fsym = try self.intern(fi.name);
                        for (sm.fields) |fm| {
                            if (fm.sym == fsym) {
                                try self.recordHit(nameSpanIn(self.cur_source, fi.name), fm.def);
                                break;
                            }
                        }
                    }
                }
                return if (sm_opt) |sm| sm.ty else types.ty_invalid;
            },
            .svg_elem => |se| {
                const sym = try self.intern(se.tag);
                if (self.globals.get(sym)) |g| {
                    try self.recordHit(nameSpanIn(self.cur_source, se.tag), g.def);
                }
                for (se.attrs) |attr| {
                    switch (attr.value) {
                        .expr => |e| _ = try self.checkExpr(e),
                        .handler => |blk| _ = try self.checkBlock(blk),
                        .string, .bool_true => {},
                    }
                }
                for (se.children) |ch| try self.checkSvgChild(ch);
                return self.ty_children;
            },
        }
    }
};

pub fn analyze(gpa: std.mem.Allocator, units: []const SourceUnit) !SemanticInfo {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    var pool = InternPool.init(gpa);
    errdefer pool.deinit();

    const a = arena.allocator();
    var type_table = try types.TypeTable.init(a);
    var c = Checker{
        .arena = a,
        .pool = &pool,
        .type_table = &type_table,
    };
    try c.registerBuiltins();
    for (units) |u| try c.registerTypeNames(u);
    for (units) |u| try c.registerSignatures(u);
    for (units) |u| {
        if (u.is_entry) try c.checkEntryUnit(u);
    }

    return .{
        .arena = arena,
        .pool = pool,
        .type_table = type_table,
        .hits = try c.hits.toOwnedSlice(a),
    };
}
