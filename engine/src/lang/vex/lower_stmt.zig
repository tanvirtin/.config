const core = @import("lower.zig");
const async_pass = @import("lower_async.zig");
const defer_pass = @import("lower_defer.zig");
const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const Span = core.Span;
const TypeId = core.TypeId;
const LowerError = core.LowerError;
const ErrPair = core.ErrPair;
const VarEntry = core.VarEntry;
const LowerCtx = core.LowerCtx;
const stmtsAlwaysExit = core.stmtsAlwaysExit;

pub fn hasAnyActiveDefer(self: *const LowerCtx) bool {
    const fb = self.cur_fn orelse return false;
    for (fb.scopes.items) |sc| {
        if (sc.defers.items.len > 0 or sc.cancel_pops.items.len > 0) return true;
    }
    return false;
}

pub fn emitScopeDefers(self: *LowerCtx, target_scope_idx: usize, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
    const fb = self.cur_fn orelse return;
    const prev_in_defer = fb.in_defer;
    fb.in_defer = true;
    defer fb.in_defer = prev_in_defer;

    var si: usize = fb.scopes.items.len;
    while (si > target_scope_idx) {
        si -= 1;
        const pops = fb.scopes.items[si].cancel_pops.items;
        var pi: usize = pops.len;
        while (pi > 0) {
            pi -= 1;
            try out.append(self.arena, pops[pi]);
        }
        const defers = fb.scopes.items[si].defers.items;
        var di: usize = defers.len;
        while (di > 0) {
            di -= 1;
            switch (defers[di]) {
                .legacy => |legacy_stmt| try self.lowerStmt(legacy_stmt.*, out),
                .captured => |captured_stmts| {
                    for (captured_stmts) |captured_stmt| try out.append(self.arena, captured_stmt);
                },
            }
        }
    }
}

pub fn lowerDiscardedExpr(self: *LowerCtx, e: *const ast.Expr) LowerError!*const ir.Expr {
    if (try self.checkCallReturnKind(e)) |rk| {
        switch (rk) {
            .fallible => |maybe_v| {
                if (maybe_v == null) {
                    return self.fail(e.span, "fallible call result must be bound (`const err = ...` or `try ...`)");
                }
                return self.fail(e.span, "fallible call result must be bound (`const v, err = ...` or `try ...`)");
            },
            else => {},
        }
    }
    return try self.lowerExpr(e, null);
}

pub fn lowerStmt(self: *LowerCtx, s: ast.Stmt, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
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
        .defer_stmt => |inner| try defer_pass.registerDefer(self, inner, line, out),
        .defer_cancel => |blk| try async_pass.lowerDeferCancel(self, blk, s.span, line, out),
        .return_stmt => |r| {
            if (fb.in_defer) {
                return self.fail(s.span, "'return' is not allowed inside 'defer'");
            }
            if (fb.in_struct_default) {
                return self.fail(s.span, "'return' is not allowed inside a struct default expression");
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
                const te = try self.lowerDiscardedExpr(t);
                try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            if (!stmtsAlwaysExit(body_stmts.items)) {
                try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
            }
            const close_id = self.firstCapturedLocalFrom(fb.scopes.items.len - 1);
            _ = fb.popScope();
            try out.append(self.arena, .{ .line = line, .kind = .{ .while_stmt = .{
                .close_from_local = close_id,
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
                const te = try self.lowerDiscardedExpr(t);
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
            const lowered = try self.lowerDiscardedExpr(e);
            try out.append(self.arena, .{ .line = line, .kind = .{ .expr_stmt = lowered } });
        },
        .invalid => {},
    }
}

fn returnedArgument(self: *LowerCtx, callee: *const ast.Expr, args: []const ast.Arg) ?*const ast.Expr {
    if (callee.kind != .ident) return null;
    const name = callee.kind.ident;
    var scope = self.cur_fn;
    while (scope) |fb| : (scope = fb.parent) {
        if (fb.lookupLocal(name) != null) return null;
    }
    const decl = (self.fn_map.get(name) orelse return null).decl;
    if (decl.is_async or decl.receiver != null) return null;
    const body = decl.body;
    var result = switch (body.stmts.len) {
        0 => body.tail orelse return null,
        1 => blk: {
            if (body.tail != null or body.stmts[0].kind != .return_stmt) return null;
            const ret = body.stmts[0].kind.return_stmt;
            if (ret.second != null) return null;
            break :blk ret.first orelse return null;
        },
        else => return null,
    };
    while (true) switch (result.kind) {
        .field => |field| result = field.object,
        .index => |index| result = index.object,
        .ident => |param| {
            for (decl.params, 0..) |p, i| {
                if (std.mem.eql(u8, p.name, param)) return if (i < args.len) args[i].value else null;
            }
            return null;
        },
        else => return null,
    };
}

fn aliasSource(self: *LowerCtx, expr: *const ast.Expr, include_const: bool) ?[]const u8 {
    var root = expr;
    while (true) switch (root.kind) {
        .field => |field| root = field.object,
        .index => |index| root = index.object,
        .call => |call| root = returnedArgument(self, call.callee, call.args) orelse return null,
        .ident => |name| {
            var scope = self.cur_fn;
            while (scope) |fb| : (scope = fb.parent) {
                if (fb.lookupLocal(name)) |local| {
                    if (include_const and local.is_const) return local.name;
                    return local.alias_source;
                }
            }
            if (include_const and self.const_map.contains(name)) return name;
            return null;
        },
        else => return null,
    };
}

pub fn lowerSingleBinding(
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
            .alias_source = if (self.audit_aliases and !is_const) switch (self.types.get(final_ty)) {
                .struct_ty, .list, .map => aliasSource(self, val_ast, true),
                else => null,
            } else null,
        });
        try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val_ir } } });
    } else {
        try out.append(self.arena, .{ .line = line, .kind = .{ .expr_stmt = val_ir } });
    }
}

pub fn lowerPairBinding(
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

const AliasSnap = struct {
    var_entry: *VarEntry,
    alias_source: ?[]const u8,
    changed: bool = false,
};

fn findLocalEntry(self: *LowerCtx, local_id: u32) ?*VarEntry {
    var scope = self.cur_fn;
    while (scope) |fb| : (scope = fb.parent) {
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            const vars = &fb.scopes.items[si].vars;
            for (vars.items) |*v| {
                if (v.local_id == local_id) return v;
            }
        }
    }
    return null;
}

fn captureAliasSnap(self: *LowerCtx, out: *std.ArrayListUnmanaged(AliasSnap)) !void {
    var scope = self.cur_fn;
    while (scope) |fb| : (scope = fb.parent) {
        var si: usize = fb.scopes.items.len;
        while (si > 0) {
            si -= 1;
            const vars = &fb.scopes.items[si].vars;
            for (vars.items) |*v| {
                try out.append(self.arena, .{ .var_entry = v, .alias_source = v.alias_source });
            }
        }
    }
}

fn aliasChanged(cur: ?[]const u8, snap: ?[]const u8) bool {
    const c = cur orelse return snap != null;
    const o = snap orelse return true;
    return !std.mem.eql(u8, c, o);
}

fn restoreAliasSnap(_: *LowerCtx, snaps: []AliasSnap) void {
    for (snaps) |*s| {
        if (aliasChanged(s.var_entry.alias_source, s.alias_source)) s.changed = true;
        s.var_entry.alias_source = s.alias_source;
    }
}

fn mergeOuterAlias(_: *LowerCtx, snaps: []const AliasSnap) void {
    for (snaps) |s| {
        if (s.changed) s.var_entry.alias_source = null;
    }
}

pub fn lowerAssign(
    self: *LowerCtx,
    target: *ast.Expr,
    op: ast.AssignOp,
    value: *ast.Expr,
    span: Span,
    line: u32,
    out: *std.ArrayListUnmanaged(ir.Stmt),
) LowerError!void {
    if (try checkTarget(self, target, target.kind != .ident)) {
        return self.fail(target.span, "cannot mutate 'const' binding or deeply immutable value");
    }

    const makeCompound = struct {
        pub fn build(ctx: *LowerCtx, lhs_ir: *const ir.Expr, rhs_ir: *const ir.Expr, aop: ast.AssignOp, ln: u32, sp: Span) LowerError!*const ir.Expr {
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
                    if (self.audit_aliases and op == .assign) {
                        if (findLocalEntry(self, loc.id)) |entry| {
                            if (!entry.is_const) entry.alias_source = switch (self.types.get(loc.ty)) {
                                .struct_ty, .list, .map => aliasSource(self, value, true),
                                else => null,
                            };
                        }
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

pub fn findMutatedRoot(self: *LowerCtx, expr: *const ast.Expr) LowerError!MutatedRoot {
    return switch (expr.kind) {
        .ident => |name| blk: {
            if (std.mem.eql(u8, name, "editor") or self.store_map.contains(name)) break :blk .none;
            const res = try self.resolveIdent(name, expr.span);
            break :blk switch (res) {
                .local => |l| blk2: {
                    const entry = findLocalEntry(self, l.id) orelse break :blk2 .none;
                    const root = entry.mutation_root orelse break :blk2 .none;
                    break :blk2 try self.findMutatedRoot(root);
                },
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

pub fn emitRootDirty(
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

pub fn isTargetConst(self: *LowerCtx, expr: *const ast.Expr) LowerError!bool {
    return checkTarget(self, expr, true);
}

fn checkTarget(self: *LowerCtx, expr: *const ast.Expr, mutates_value: bool) LowerError!bool {
    if (self.audit_aliases and mutates_value) {
        if (aliasSource(self, expr, false)) |source| {
            return self.failFmt(expr.span, "cannot mutate immutable alias of '{s}'", .{source});
        }
    }
    return isConstPath(self, expr);
}

fn isConstPath(self: *LowerCtx, expr: *const ast.Expr) LowerError!bool {
    return switch (expr.kind) {
        .ident => |name| blk: {
            if (std.mem.eql(u8, name, "editor")) break :blk true;
            if (self.store_map.contains(name)) break :blk true;
            const res = try self.resolveIdent(name, expr.span);
            break :blk switch (res) {
                .local => |l| l.is_const,
                .upval => |u| u.is_const,
                .store_state => if (self.in_derive) return self.failFmt(expr.span, "cannot mutate store state '{s}' inside 'derive'", .{name}) else false,
                .view_state => !self.allow_view_mutation,
                .store_derive, .view_prop, .module_const, .module_fn => true,
            };
        },
        .field => |f| blk: {
            if (self.inferExprTypeQuick(f.object)) |ty| {
                const t = self.types.get(ty);
                if (t == .struct_ty and self.types.structs.items[t.struct_ty].is_store) break :blk true;
            }
            break :blk try isConstPath(self, f.object);
        },
        .index => |i| try isConstPath(self, i.object),
        else => true,
    };
}

pub fn lowerReturn(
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
pub const ErrCheckMatch = struct {
    kind: ErrCheckKind,
    err_local: u32,
    pair: ?ErrPair,
};

pub fn detectErrNoneCheck(self: *const LowerCtx, cond: *const ast.Expr) ?ErrCheckMatch {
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

pub fn narrowLocalInCurrentOrParent(self: *LowerCtx, local_id: u32, new_ty: TypeId) void {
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

pub fn findLocalType(self: *const LowerCtx, local_id: u32) ?TypeId {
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

pub fn lowerIfStmt(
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
                const te = try self.lowerDiscardedExpr(t);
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

            var alias_snaps: std.ArrayListUnmanaged(AliasSnap) = .empty;
            const audit_join = self.audit_aliases;
            if (audit_join) try captureAliasSnap(self, &alias_snaps);

            try fb.pushScope(self.arena, false);
            var then_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            for (then_blk.stmts) |bs| try self.lowerStmt(bs, &then_stmts);
            if (then_blk.tail) |t| {
                const te = try self.lowerDiscardedExpr(t);
                try then_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            if (!stmtsAlwaysExit(then_stmts.items)) {
                try self.emitScopeDefers(fb.scopes.items.len - 1, &then_stmts);
            }
            _ = fb.popScope();
            if (audit_join) restoreAliasSnap(self, alias_snaps.items);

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
            if (audit_join) restoreAliasSnap(self, alias_snaps.items);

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
            if (audit_join and !stmtsAlwaysExit(then_stmts.items) and !stmtsAlwaysExit(else_stmts.items)) {
                mergeOuterAlias(self, alias_snaps.items);
            }
        },
    }
}

pub fn lowerElseBranch(self: *LowerCtx, eb: ast.ElseBranch, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
    const fb = self.cur_fn.?;
    switch (eb) {
        .block => |blk| {
            try fb.pushScope(self.arena, false);
            for (blk.stmts) |bs| try self.lowerStmt(bs, out);
            if (blk.tail) |t| {
                const te = try self.lowerDiscardedExpr(t);
                try out.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            try self.emitScopeDefers(fb.scopes.items.len - 1, out);
            _ = fb.popScope();
        },
        .else_if => |s| try self.lowerStmt(s.*, out),
    }
}

pub fn lowerForStmt(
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
        try fb.currentScope().vars.append(self.arena, .{
            .name = var_a,
            .local_id = idx_lid,
            .ty = types_mod.ty_number,
            .is_const = true,
        });
        var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
        for (body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
        if (body.tail) |t| {
            const te = try self.lowerDiscardedExpr(t);
            try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
        }
        try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
        const close_id = self.firstCapturedLocalFrom(fb.scopes.items.len - 1);
        _ = fb.popScope();
        try out.append(self.arena, .{ .line = line, .kind = .{ .for_range = .{
            .idx_local = idx_lid,
            .start = start_ir,
            .end_val = end_ir,
            .inclusive = bin.op == .range_incl,
            .close_from_local = close_id,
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
                const te = try self.lowerDiscardedExpr(t);
                try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
            const close_id = self.firstCapturedLocalFrom(fb.scopes.items.len - 1);
            _ = fb.popScope();
            try out.append(self.arena, .{ .line = line, .kind = .{ .for_list = .{
                .idx_local = idx_lid,
                .item_local = item_lid,
                .locals_end = @intCast(fb.locals.items.len),
                .list = iter_ir,
                .close_from_local = close_id,
                .body = try body_stmts.toOwnedSlice(self.arena),
            } } });
        },
        .map => |mt| {
            const vname = var_b orelse return self.fail(iter_ast.span, "Map loop requires `for k, v in map`");
            try fb.pushScope(self.arena, true);
            const k_lid = try fb.allocLocal(self.arena, var_a, true);
            const v_lid = try fb.allocLocal(self.arena, vname, true);
            try fb.currentScope().vars.append(self.arena, .{ .name = var_a, .local_id = k_lid, .ty = mt.key, .is_const = true });
            try fb.currentScope().vars.append(self.arena, .{ .name = vname, .local_id = v_lid, .ty = mt.val, .is_const = true });
            var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            for (body.stmts) |bs| try self.lowerStmt(bs, &body_stmts);
            if (body.tail) |t| {
                const te = try self.lowerDiscardedExpr(t);
                try body_stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
            }
            try self.emitScopeDefers(fb.scopes.items.len - 1, &body_stmts);
            const close_id = self.firstCapturedLocalFrom(fb.scopes.items.len - 1);
            _ = fb.popScope();
            try out.append(self.arena, .{ .line = line, .kind = .{ .for_map = .{
                .key_local = k_lid,
                .val_local = v_lid,
                .map = iter_ir,
                .close_from_local = close_id,
                .body = try body_stmts.toOwnedSlice(self.arena),
            } } });
        },
        else => return self.fail(iter_ast.span, "'for' expects a List, Map, or range (`0..n`)"),
    }
}

pub fn findEnclosingLoopScope(self: *const LowerCtx) ?usize {
    const fb = self.cur_fn orelse return null;
    var si: usize = fb.scopes.items.len;
    while (si > 0) {
        si -= 1;
        if (fb.scopes.items[si].is_loop) return si;
    }
    return null;
}

pub fn firstCapturedLocalFrom(self: *const LowerCtx, scope_idx: usize) ?u32 {
    const fb = self.cur_fn orelse return null;
    const start_id = fb.scopes.items[scope_idx].first_local_id;
    for (fb.locals.items[start_id..]) |loc| {
        if (loc.is_captured) return loc.id;
    }
    return null;
}

pub fn lowerTryCatch(
    self: *LowerCtx,
    try_ast: *ast.Expr,
    err_name: ?[]const u8,
    catch_block: ast.Block,
    expected: ?TypeId,
    sp: Span,
    line: u32,
) LowerError!*const ir.Expr {
    const fb = self.cur_fn orelse return self.fail(sp, "'try ... catch' can only be used inside a function");
    if (fb.in_struct_default) return self.fail(sp, "'try ... catch' is not allowed inside a struct default expression");

    const fid = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);

    var thunk = core.FnBuild{
        .id = fid,
        .name = "$try",
        .line = self.lineOf(try_ast.span),
        .end_line = self.endLineOf(try_ast.span),
        .param_count = 0,
        .ret = .void_ret,
        .is_top_level = false,
        .parent = fb,
    };
    try thunk.pushScope(self.arena, false);
    const prev_fn = self.cur_fn;
    self.cur_fn = &thunk;
    const try_ir = blk: {
        defer self.cur_fn = prev_fn;
        break :blk try self.lowerExpr(try_ast, expected);
    };
    _ = thunk.popScope();

    var thunk_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    const ret_has_value = try_ir.ty != types_mod.ty_void;
    if (ret_has_value) {
        try thunk_stmts.append(self.arena, .{ .line = try_ir.line, .kind = .{ .return_one = try_ir } });
    } else {
        try thunk_stmts.append(self.arena, .{ .line = try_ir.line, .kind = .{ .expr_stmt = try_ir } });
        try thunk_stmts.append(self.arena, .{ .line = try_ir.line, .kind = .return_void });
    }
    self.functions.items[fid] = .{
        .id = fid,
        .name = "$try",
        .line = thunk.line,
        .end_line = thunk.end_line,
        .param_count = 0,
        .locals = try thunk.locals.toOwnedSlice(self.arena),
        .upvalues = try thunk.upvalues.toOwnedSlice(self.arena),
        .uses_module = thunk.uses_module,
        .is_top_level = false,
        .ret_is_fallible = false,
        .ret_has_value = ret_has_value,
        .body = try thunk_stmts.toOwnedSlice(self.arena),
    };
    if (thunk.uses_module) fb.uses_module = true;

    try fb.pushScope(self.arena, false);
    const sc_idx = fb.scopes.items.len - 1;
    var err_lid: ?u32 = null;
    if (err_name) |en| {
        const lid = try fb.allocLocal(self.arena, en, true);
        try fb.currentScope().vars.append(self.arena, .{
            .name = en,
            .local_id = lid,
            .ty = types_mod.ty_error,
            .is_const = true,
        });
        err_lid = lid;
    }

    var catch_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    for (catch_block.stmts) |s| try self.lowerStmt(s, &catch_stmts);

    var catch_val: *const ir.Expr = undefined;
    var result_ty: TypeId = try_ir.ty;
    if (catch_block.tail) |tail| {
        const tail_exp: ?TypeId = if (try_ir.ty == types_mod.ty_void) null else try_ir.ty;
        const tail_ir = try self.lowerExpr(tail, tail_exp);
        if (fb.scopes.items[sc_idx].defers.items.len > 0) {
            const tmp = try fb.allocLocal(self.arena, "$catch", true);
            try catch_stmts.append(self.arena, .{ .line = tail_ir.line, .kind = .{ .let_local = .{ .local_id = tmp, .value = tail_ir } } });
            try self.emitScopeDefers(sc_idx, &catch_stmts);
            catch_val = try self.makeExpr(tail_ir.line, tail_ir.ty, .{ .local = tmp });
        } else {
            catch_val = tail_ir;
        }
        if (try_ir.ty == types_mod.ty_void) {
            if (tail_ir.ty != types_mod.ty_void and tail_ir.ty != types_mod.ty_never) {
                _ = fb.popScope();
                return self.fail(tail.span, "incompatible branch types");
            }
            result_ty = types_mod.ty_void;
        } else {
            result_ty = try self.unifyBranchTypes(try_ir.ty, tail_ir.ty, tail.span);
        }
    } else {
        try self.emitScopeDefers(sc_idx, &catch_stmts);
        const exits = core.stmtsAlwaysExit(catch_stmts.items);
        if (!exits and try_ir.ty != types_mod.ty_void) {
            _ = fb.popScope();
            return self.fail(catch_block.span, "catch block must produce a value matching the try expression");
        }
        catch_val = try self.makeExpr(line, if (exits) types_mod.ty_never else types_mod.ty_void, .none_lit);
    }
    _ = fb.popScope();

    return self.makeExpr(line, result_ty, .{ .try_catch = .{
        .thunk_func_id = fid,
        .err_local = err_lid,
        .catch_stmts = try catch_stmts.toOwnedSlice(self.arena),
        .catch_val = catch_val,
    } });
}
