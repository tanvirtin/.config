const std = @import("std");
const ir = @import("ir.zig");
const types = @import("types.zig");
const ir_walk = @import("ir_walk.zig");

pub const VerifyError = error{
    TypeIdOutOfBounds,
    StructIndexOutOfBounds,
    EnumIndexOutOfBounds,
    OpaqueIndexOutOfBounds,
    FuncIdOutOfBounds,
    ExternIdOutOfBounds,
    ExternFnIndexOutOfBounds,
    ExternEventIndexOutOfBounds,
    BindingIndexOutOfBounds,
    LocalIdOutOfBounds,
    LocalIdMismatch,
    ParamCountExceedsLocals,
    UpvalueIndexOutOfBounds,
    UncapturedClosureUpvalue,
    CloseLocalNotCaptured,
    LocalOutsideFunction,
    UpvalueOutsideFunction,
    MapLiteralLengthMismatch,
    IdSequenceMismatch,
    DeriveOrderCycle,
    GuardTypeNotBool,
};

fn checkTypeId(mod: *const ir.Module, tid: ir.TypeId) VerifyError!void {
    if (tid >= mod.types.len) return error.TypeIdOutOfBounds;
}

fn checkReturnKind(mod: *const ir.Module, rk: types.ReturnKind) VerifyError!void {
    switch (rk) {
        .void_ret => {},
        .single => |t| try checkTypeId(mod, t),
        .fallible => |maybe| if (maybe) |t| try checkTypeId(mod, t),
    }
}

const BodyChecker = struct {
    mod: *const ir.Module,
    func: ?*const ir.Function,
    derive_store: ?*const ir.StoreInfo = null,
    derive_index: usize = 0,

    fn checkLocal(self: *const BodyChecker, id: u32) VerifyError!void {
        const f = self.func orelse return error.LocalOutsideFunction;
        if (id >= f.locals.len) return error.LocalIdOutOfBounds;
    }

    fn checkCloseLocal(self: *const BodyChecker, close_from: ?u32) VerifyError!void {
        const cid = close_from orelse return;
        const f = self.func orelse return error.LocalOutsideFunction;
        if (cid >= f.locals.len) return error.LocalIdOutOfBounds;
        if (!f.locals[cid].is_captured) return error.CloseLocalNotCaptured;
    }

    pub fn onStmt(self: *BodyChecker, stmt: ir.Stmt) VerifyError!void {
        switch (stmt.kind) {
            .let_local => |ll| try self.checkLocal(ll.local_id),
            .let_pair => |lp| {
                if (lp.val_local) |v| try self.checkLocal(v);
                if (lp.err_local) |e| try self.checkLocal(e);
            },
            .set_local => |sl| try self.checkLocal(sl.local_id),
            .set_upval => |su| {
                const f = self.func orelse return error.UpvalueOutsideFunction;
                if (su.upval_idx >= f.upvalues.len) return error.UpvalueIndexOutOfBounds;
            },
            .for_range => |fr| {
                try self.checkLocal(fr.idx_local);
                try self.checkCloseLocal(fr.close_from_local);
            },
            .for_list => |fl| {
                const f = self.func orelse return error.LocalOutsideFunction;
                if (fl.idx_local) |idx| try self.checkLocal(idx);
                try self.checkLocal(fl.item_local);
                if (fl.locals_end > f.locals.len) return error.LocalIdOutOfBounds;
                try self.checkCloseLocal(fl.close_from_local);
            },
            .for_map => |fm| {
                try self.checkLocal(fm.key_local);
                try self.checkLocal(fm.val_local);
                try self.checkCloseLocal(fm.close_from_local);
            },
            .while_stmt => |ws| try self.checkCloseLocal(ws.close_from_local),
            .break_stmt => |bs| try self.checkCloseLocal(bs.close_from_local),
            .continue_stmt => |cs| try self.checkCloseLocal(cs.close_from_local),
            .block => |b| try self.checkCloseLocal(b.close_from_local),
            .set_field, .set_list_idx, .set_map_idx, .list_push, .store_set, .view_state_set, .expr_stmt, .return_void, .return_one, .return_pair, .if_stmt => {},
        }
    }

    pub fn onExpr(self: *BodyChecker, expr: *const ir.Expr) VerifyError!void {
        try checkTypeId(self.mod, expr.ty);
        switch (expr.kind) {
            .local => |lid| try self.checkLocal(lid),
            .upval => |uid| {
                const f = self.func orelse return error.UpvalueOutsideFunction;
                if (uid >= f.upvalues.len) return error.UpvalueIndexOutOfBounds;
            },
            .closure => |fid| {
                if (fid >= self.mod.functions.len) return error.FuncIdOutOfBounds;
                const child = &self.mod.functions[fid];
                for (child.upvalues) |uv| {
                    if (uv.is_local) {
                        const parent = self.func orelse return error.LocalOutsideFunction;
                        if (uv.index >= parent.locals.len) return error.LocalIdOutOfBounds;
                        if (!parent.locals[uv.index].is_captured) return error.UncapturedClosureUpvalue;
                    } else {
                        const parent = self.func orelse return error.UpvalueOutsideFunction;
                        if (uv.index >= parent.upvalues.len) return error.UpvalueIndexOutOfBounds;
                    }
                }
            },
            .try_catch => |tc| {
                if (tc.thunk_func_id >= self.mod.functions.len) return error.FuncIdOutOfBounds;
                const child = &self.mod.functions[tc.thunk_func_id];
                for (child.upvalues) |uv| {
                    if (uv.is_local) {
                        const parent = self.func orelse return error.LocalOutsideFunction;
                        if (uv.index >= parent.locals.len) return error.LocalIdOutOfBounds;
                        if (!parent.locals[uv.index].is_captured) return error.UncapturedClosureUpvalue;
                    } else {
                        const parent = self.func orelse return error.UpvalueOutsideFunction;
                        if (uv.index >= parent.upvalues.len) return error.UpvalueIndexOutOfBounds;
                    }
                }
                if (tc.err_local) |el| try self.checkLocal(el);
            },
            .extern_call => |ec| {
                if (ec.extern_id >= self.mod.externs.len) return error.ExternIdOutOfBounds;
                if (ec.fn_idx >= self.mod.externs[ec.extern_id].functions.len) return error.ExternFnIndexOutOfBounds;
                if (ec.binding) |b| {
                    if (b >= self.mod.bindings.len) return error.BindingIndexOutOfBounds;
                }
            },
            .struct_eq => |se| {
                if (se.struct_idx >= self.mod.structs.len) return error.StructIndexOutOfBounds;
            },
            .enum_eq => |ee| {
                if (ee.enum_idx >= self.mod.enums.len) return error.EnumIndexOutOfBounds;
            },
            .map_lit => |ml| {
                if (ml.keys.len != ml.vals.len) return error.MapLiteralLengthMismatch;
            },
            .match_expr => |me| {
                try self.checkLocal(me.scrutinee_local);
                for (me.arms) |arm| {
                    if (arm.guard) |g| {
                        if (g.ty != types.ty_bool) return error.GuardTypeNotBool;
                    }
                }
            },
            .store_get => |sg| {
                if (self.derive_store) |st| {
                    if (std.mem.eql(u8, sg.store_name, st.name)) {
                        for (st.derives, 0..) |d, di| {
                            if (std.mem.eql(u8, d.name, sg.field) and di >= self.derive_index) {
                                return error.DeriveOrderCycle;
                            }
                        }
                    }
                }
            },
            else => {},
        }
    }
};

fn verifyFunction(mod: *const ir.Module, f: *const ir.Function) VerifyError!void {
    if (f.param_count > f.locals.len) return error.ParamCountExceedsLocals;
    for (f.locals, 0..) |loc, i| {
        if (loc.id != i) return error.LocalIdMismatch;
    }
    var checker = BodyChecker{ .mod = mod, .func = f };
    try ir_walk.walkStmts(&checker, f.body);
}

fn verifyExprTop(mod: *const ir.Module, expr: *const ir.Expr) VerifyError!void {
    var checker = BodyChecker{ .mod = mod, .func = null };
    try ir_walk.walkExpr(&checker, expr);
}

pub fn verify(mod: *const ir.Module) VerifyError!void {
    for (mod.types) |t| {
        switch (t) {
            .number, .bool_ty, .text, .void_ty, .error_ty, .never, .none_lit, .invalid => {},
            .optional => |inner| try checkTypeId(mod, inner),
            .list => |elem| try checkTypeId(mod, elem),
            .map => |m| {
                try checkTypeId(mod, m.key);
                try checkTypeId(mod, m.val);
            },
            .struct_ty => |idx| if (idx >= mod.structs.len) return error.StructIndexOutOfBounds,
            .enum_ty => |idx| if (idx >= mod.enums.len) return error.EnumIndexOutOfBounds,
            .opaque_ty => |idx| if (idx >= mod.opaques.len) return error.OpaqueIndexOutOfBounds,
            .fn_ty => |ft| {
                for (ft.params) |p| try checkTypeId(mod, p);
                try checkReturnKind(mod, ft.ret);
            },
            .task => |rk| try checkReturnKind(mod, rk),
        }
    }

    for (mod.structs) |sd| {
        for (sd.fields) |f| try checkTypeId(mod, f.ty);
    }

    for (mod.enums) |ed| {
        for (ed.variants) |v| {
            for (v.fields) |f| try checkTypeId(mod, f.ty);
        }
    }

    for (mod.externs, 0..) |ext, i| {
        if (ext.id != i) return error.IdSequenceMismatch;
        for (ext.functions) |ef| {
            for (ef.param_types) |pt| try checkTypeId(mod, pt);
            if (ef.ret_val_ty) |rt| try checkTypeId(mod, rt);
        }
        for (ext.events) |ev| {
            for (ev.subscribe_args) |arg| try verifyExprTop(mod, arg);
        }
    }

    for (mod.consts) |c| {
        try verifyExprTop(mod, c.value);
    }

    for (mod.exports) |ex| {
        if (ex.kind == .func and ex.func_id >= mod.functions.len) {
            return error.FuncIdOutOfBounds;
        }
    }

    for (mod.functions) |*f| {
        try verifyFunction(mod, f);
    }

    for (mod.stores, 0..) |*st, i| {
        if (st.id != i) return error.IdSequenceMismatch;
        for (st.states) |s| try verifyExprTop(mod, s.init);
        for (st.derives, 0..) |d, di| {
            if (d.func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
            var dchecker = BodyChecker{
                .mod = mod,
                .func = &mod.functions[d.func_id],
                .derive_store = st,
                .derive_index = di,
            };
            try ir_walk.walkStmts(&dchecker, mod.functions[d.func_id].body);
        }
        for (st.handlers) |h| {
            if (h.func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
            for (h.triggers) |tr| {
                switch (tr) {
                    .extern_event => |ee| {
                        if (ee.extern_id >= mod.externs.len) return error.ExternIdOutOfBounds;
                        if (ee.event_idx >= mod.externs[ee.extern_id].events.len) return error.ExternEventIndexOutOfBounds;
                    },
                    .mount, .unmount, .editor_event => {},
                }
            }
        }
        for (st.actions) |a| {
            if (a.func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
        }
        for (st.invariants) |inv| {
            if (inv.func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
        }
    }

    for (mod.views, 0..) |*v, i| {
        if (v.id != i) return error.IdSequenceMismatch;
        if (v.render_func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
        for (v.host_configs) |hc| try verifyExprTop(mod, hc.value);
        for (v.states) |s| try verifyExprTop(mod, s.init);
        for (v.timers) |t| {
            if (t.delay_func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
            if (t.when_func_id) |wf| if (wf >= mod.functions.len) return error.FuncIdOutOfBounds;
            if (t.action_func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
        }
        if (v.direct) |*proj| {
            try verifyFunction(mod, &proj.function);
            for (proj.handlers) |*h| {
                try verifyFunction(mod, h);
            }
        }
    }

    for (mod.tests) |t| {
        if (t.func_id >= mod.functions.len) return error.FuncIdOutOfBounds;
    }
}

fn minimalModule(funcs: []const ir.Function) ir.Module {
    return .{
        .filename = "test.vex",
        .types = &.{ .number, .bool_ty, .text, .void_ty, .error_ty, .never, .none_lit, .invalid },
        .structs = &.{},
        .enums = &.{},
        .opaques = &.{},
        .externs = &.{},
        .stores = &.{},
        .views = &.{},
        .consts = &.{},
        .functions = funcs,
        .exports = &.{},
    };
}

test "verify accepts valid module and rejects out-of-bounds local and type IDs" {
    const ok_expr = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .local = 0 } };
    const ok_body = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &ok_expr } }};
    const ok_locals = [_]ir.LocalInfo{.{ .id = 0, .name = "x", .is_const = true, .is_captured = false }};
    const ok_fn = [_]ir.Function{.{
        .id = 0,
        .name = "id",
        .line = 1,
        .end_line = 1,
        .param_count = 1,
        .locals = &ok_locals,
        .upvalues = &.{},
        .uses_module = false,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = true,
        .body = &ok_body,
    }};
    const ok_mod = minimalModule(&ok_fn);
    try verify(&ok_mod);

    const bad_local_expr = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .local = 3 } };
    const bad_local_body = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &bad_local_expr } }};
    var bad_local_fn = ok_fn;
    bad_local_fn[0].body = &bad_local_body;
    const bad_local_mod = minimalModule(&bad_local_fn);
    try std.testing.expectError(error.LocalIdOutOfBounds, verify(&bad_local_mod));

    const bad_ty_expr = ir.Expr{ .line = 1, .ty = 999, .kind = .{ .number = 1 } };
    const bad_ty_body = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &bad_ty_expr } }};
    var bad_ty_fn = ok_fn;
    bad_ty_fn[0].body = &bad_ty_body;
    const bad_ty_mod = minimalModule(&bad_ty_fn);
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&bad_ty_mod));
}

test "verify rejects uncaptured closure upvalue and cyclic derive order" {
    const child_body = [_]ir.Stmt{.{ .line = 1, .kind = .return_void }};
    const child_uv = [_]ir.UpvalueInfo{.{ .is_local = true, .index = 0, .is_immutable = true, .name = "x" }};
    const closure_expr = ir.Expr{ .line = 1, .ty = types.ty_void, .kind = .{ .closure = 1 } };
    const parent_body = [_]ir.Stmt{.{ .line = 1, .kind = .{ .expr_stmt = &closure_expr } }};
    const parent_locals = [_]ir.LocalInfo{.{ .id = 0, .name = "x", .is_const = true, .is_captured = false }};
    const funcs = [_]ir.Function{
        .{
            .id = 0,
            .name = "parent",
            .line = 1,
            .end_line = 1,
            .param_count = 1,
            .locals = &parent_locals,
            .upvalues = &.{},
            .uses_module = false,
            .is_top_level = true,
            .ret_is_fallible = false,
            .ret_has_value = false,
            .body = &parent_body,
        },
        .{
            .id = 1,
            .name = "$closure",
            .line = 1,
            .end_line = 1,
            .param_count = 0,
            .locals = &.{},
            .upvalues = &child_uv,
            .uses_module = false,
            .is_top_level = false,
            .ret_is_fallible = false,
            .ret_has_value = false,
            .body = &child_body,
        },
    };
    const bad_cap_mod = minimalModule(&funcs);
    try std.testing.expectError(error.UncapturedClosureUpvalue, verify(&bad_cap_mod));

    const self_read = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .store_get = .{ .store_name = "S", .field = "b" } } };
    const d_body = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &self_read } }};
    const d_funcs = [_]ir.Function{
        .{
            .id = 0,
            .name = "a",
            .line = 1,
            .end_line = 1,
            .param_count = 0,
            .locals = &.{},
            .upvalues = &.{},
            .uses_module = false,
            .is_top_level = false,
            .ret_is_fallible = false,
            .ret_has_value = true,
            .body = &d_body,
        },
        .{
            .id = 1,
            .name = "b",
            .line = 1,
            .end_line = 1,
            .param_count = 0,
            .locals = &.{},
            .upvalues = &.{},
            .uses_module = false,
            .is_top_level = false,
            .ret_is_fallible = false,
            .ret_has_value = false,
            .body = &child_body,
        },
    };
    const derives = [_]ir.StoreDerive{
        .{ .read_mask = 1, .name = "a", .line = 1, .func_id = 0 },
        .{ .read_mask = 1, .name = "b", .line = 2, .func_id = 1 },
    };
    const stores = [_]ir.StoreInfo{.{
        .id = 0,
        .name = "S",
        .is_exported = true,
        .states = &.{},
        .derives = &derives,
        .handlers = &.{},
        .actions = &.{},
    }};
    var cyc_mod = minimalModule(&d_funcs);
    cyc_mod.stores = &stores;
    try std.testing.expectError(error.DeriveOrderCycle, verify(&cyc_mod));
}
