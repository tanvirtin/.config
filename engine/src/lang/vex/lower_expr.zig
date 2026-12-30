const ErrCheckMatch = @import("lower_stmt.zig").ErrCheckMatch;
const core = @import("lower.zig");
const test_pass = @import("lower_test.zig");
const async_pass = @import("lower_async.zig");
const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const Span = core.Span;
const TypeId = core.TypeId;
const LowerError = core.LowerError;

const StoreActionMeta = core.StoreActionMeta;
const FnBuild = core.FnBuild;
const ResolvedIdent = core.ResolvedIdent;
const LowerCtx = core.LowerCtx;

pub fn checkCallReturnKind(self: *LowerCtx, expr: *const ast.Expr) LowerError!?types_mod.ReturnKind {
    if (expr.kind == .unary and expr.kind.unary.op == .await_op) return async_pass.checkAwaitReturnKind(self, expr.kind.unary.operand);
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
    } else if (call.callee.kind == .field) {
        const fld = call.callee.kind.field;
        if (fld.object.kind == .ident) {
            const qname = fld.object.kind.ident;
            if (self.store_map.getPtr(qname)) |sm| {
                if (sm.findAction(fld.name)) |ac| return ac.ret;
            }
            if (self.resolveReceiverType(qname)) |rty| {
                if (self.lookupMethodReturnKind(rty, fld.name)) |rk| return rk;
            }
        }
        if (self.inferExprTypeQuick(fld.object)) |rty| {
            if (self.lookupMethodReturnKind(rty, fld.name)) |rk| return rk;
        }
    }
    return null;
}

pub fn lowerCallRaw(self: *LowerCtx, expr: *const ast.Expr, ret_count: u8) LowerError!*const ir.Expr {
    const line = self.lineOf(expr.span);
    if (expr.kind == .unary and expr.kind.unary.op == .await_op) return async_pass.lowerAwait(self, expr.kind.unary.operand, expr.span, line, ret_count);
    const call = switch (expr.kind) {
        .call => |c| c,
        else => return self.fail(expr.span, "expected function call"),
    };

    // Direct extern function call
    if (call.callee.kind == .ident) {
        const name = call.callee.kind.ident;
        if (self.extern_fn_map.getPtr(name)) |efm| {
            if (efm.direct) |binding| {
                if (efm.binding == null) {
                    for (self.bindings.items, 0..) |prev, bi| {
                        if (std.mem.eql(u8, prev.target, binding.target) and std.mem.eql(u8, prev.symbol, binding.symbol)) {
                            efm.binding = @intCast(bi);
                            break;
                        }
                    }
                    if (efm.binding == null) {
                        if (self.bindings.items.len >= 60) return self.fail(expr.span, "too many direct Neovim bindings in one module");
                        efm.binding = @intCast(self.bindings.items.len);
                        try self.bindings.append(self.arena, binding);
                    }
                }
            } else if (self.cur_fn) |fb| fb.uses_module = true;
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
                .binding = efm.binding,
                .check_boundary = efm.direct == null and efm.checked,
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

    // Qualified store action, type-qualified method, or receiver method call
    if (call.callee.kind == .field) {
        const fld = call.callee.kind.field;
        if (fld.object.kind == .ident) {
            const qname = fld.object.kind.ident;
            if (self.store_map.getPtr(qname)) |sm| {
                const aname = fld.name;
                const ac = sm.findAction(aname) orelse return self.failFmt(call.callee.span, "unknown action '{s}' on store '{s}'", .{ aname, qname });
                if (self.in_derive) return self.failFmt(expr.span, "cannot call store action '{s}.{s}' inside 'derive'", .{ qname, aname });
                return self.lowerStoreActionCall(sm.name, ac, call.args, ret_count, expr.span, line);
            }
            if (self.resolveReceiverType(qname)) |rty| {
                return self.lowerTypeMethodCall(rty, qname, fld.name, call.args, ret_count, expr.span, line);
            }
        }
        const recv_ir = try self.lowerExpr(fld.object, null);
        if (try self.lowerMethodOnReceiver(recv_ir, fld.name, call.args, ret_count, expr.span, line)) |mc| {
            return mc;
        }
        const callee_ir = try lowerFieldOnObj(self, recv_ir, fld.name, call.callee.span, line);
        return lowerCalleeCall(self, callee_ir, call.callee.span, call.args, ret_count, expr.span, line);
    }

    const callee_ir = try self.lowerExpr(call.callee, null);
    return lowerCalleeCall(self, callee_ir, call.callee.span, call.args, ret_count, expr.span, line);
}

fn lowerCalleeCall(
    self: *LowerCtx,
    callee_ir: *const ir.Expr,
    callee_span: Span,
    args: []const ast.Arg,
    ret_count: u8,
    sp: Span,
    line: u32,
) LowerError!*const ir.Expr {
    const fty = switch (self.types.get(callee_ir.ty)) {
        .fn_ty => |ft| ft,
        else => return self.fail(callee_span, "value is not callable"),
    };
    if (args.len != fty.params.len) {
        return self.failFmt(sp, "expected {d} argument(s), got {d}", .{ fty.params.len, args.len });
    }
    var args_ir: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
    for (args, fty.params) |arg, pty| {
        const ae = try self.lowerExpr(arg.value, pty);
        if (!self.types.canAssign(pty, ae.ty)) {
            return self.fail(arg.span, "argument type mismatch");
        }
        try args_ir.append(self.arena, ae);
    }
    const out_ty = try self.returnOutputType(fty.ret);
    return self.makeExpr(line, out_ty, .{ .call = .{
        .callee = callee_ir,
        .args = try args_ir.toOwnedSlice(self.arena),
        .ret_count = ret_count,
    } });
}

pub fn lowerStoreActionCall(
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

pub fn resolveIdent(self: *LowerCtx, name: []const u8, sp: Span) LowerError!ResolvedIdent {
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

pub fn resolveUpvalue(self: *LowerCtx, fb: *FnBuild, name: []const u8) LowerError!?ResolvedUpval {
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

pub fn makeExpr(self: *LowerCtx, line: u32, ty: TypeId, kind: ir.Expr.Kind) LowerError!*const ir.Expr {
    const node = try self.arena.create(ir.Expr);
    node.* = .{ .line = line, .ty = ty, .kind = kind };
    return node;
}

pub fn lowerExpr(self: *LowerCtx, expr: *const ast.Expr, expected: ?TypeId) LowerError!*const ir.Expr {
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
        .try_catch => |tc| return self.lowerTryCatch(tc.try_expr, tc.err_name, tc.catch_block, expected, expr.span, line),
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
        .invalid => return self.makeExpr(line, types_mod.ty_invalid, .none_lit),
    }
}

pub fn lowerEnumShorthand(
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

pub fn buildEnumVariant(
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

pub fn lowerUnary(self: *LowerCtx, op: ast.UnaryOp, operand: *ast.Expr, sp: Span, line: u32) LowerError!*const ir.Expr {
    switch (op) {
        .neg => {
            const e = try self.lowerExpr(operand, types_mod.ty_number);
            if (e.ty == types_mod.ty_invalid) return e;
            if (e.ty != types_mod.ty_number) return self.fail(operand.span, "unary '-' requires Number");
            return self.makeExpr(line, types_mod.ty_number, .{ .unary = .{ .op = .neg, .operand = e } });
        },
        .not => {
            const e = try self.lowerExpr(operand, types_mod.ty_bool);
            if (e.ty == types_mod.ty_invalid) return e;
            if (e.ty != types_mod.ty_bool) return self.fail(operand.span, "unary '!' / 'not' requires Bool");
            return self.makeExpr(line, types_mod.ty_bool, .{ .unary = .{ .op = .not, .operand = e } });
        },
        .try_op => {
            const fb = self.cur_fn orelse return self.fail(sp, "'try' can only be used inside a function");
            if (fb.in_defer) return self.fail(sp, "'try' is not allowed inside 'defer'");
            if (fb.in_struct_default) return self.fail(sp, "'try' is not allowed inside a struct default expression");
            const ret_has_value: bool = switch (fb.ret) {
                .fallible => |v| v != null,
                else => return self.fail(sp, "'try' requires the enclosing function to return `..., Error?`"),
            };
            const rk = (try self.checkCallReturnKind(operand)) orelse return self.fail(operand.span, "'try' requires a fallible function call");
            const out_ty: TypeId = switch (rk) {
                .fallible => |v| v orelse types_mod.ty_void,
                else => return self.fail(operand.span, "'try' target does not return `Error?`"),
            };
            const ret_count: u8 = if (out_ty == types_mod.ty_void) 1 else 2;
            const call_ir = try self.lowerCallRaw(operand, ret_count);
            var defer_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            try self.emitScopeDefers(0, &defer_stmts);
            return self.makeExpr(line, out_ty, .{ .try_expr = .{ .call = call_ir, .defers = try defer_stmts.toOwnedSlice(self.arena), .ret_has_value = ret_has_value } });
        },
        .await_op => return async_pass.lowerAwait(self, operand, sp, line, 1),
    }
}

pub fn lowerBinary(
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

pub fn lowerCall(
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
        if (self.store_map.contains(type_name) or self.resolveReceiverType(type_name) != null) {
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
        const obj_ir = try async_pass.actionReceiver(self, fld.object, line) orelse try self.lowerExpr(fld.object, null);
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
            else => {
                if (try self.lowerMethodOnReceiver(obj_ir, fld.name, args, 1, call_expr.span, line)) |mc| {
                    return mc;
                }
                const callee_ir = try lowerFieldOnObj(self, obj_ir, fld.name, callee.span, line);
                return lowerCalleeCall(self, callee_ir, callee.span, args, 1, call_expr.span, line);
            },
        }
    }

    // Builtin functions
    if (callee.kind == .ident) {
        const name = callee.kind.ident;
        if (try test_pass.lowerTestCall(self, name, args, call_expr.span, line)) |tc| return tc;
        if (try async_pass.lowerAsyncBuiltin(self, name, args, call_expr.span, line)) |ab| return ab;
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
        if (std.mem.eql(u8, name, "concat")) {
            if (args.len < 2) return self.fail(call_expr.span, "concat(a, b, ...) expects at least 2 Text arguments");
            var lowered_args: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
            for (args) |arg| {
                const ae = try self.lowerExpr(arg.value, types_mod.ty_text);
                if (ae.ty != types_mod.ty_text) return self.fail(arg.span, "concat arguments must be Text");
                try lowered_args.append(self.arena, ae);
            }
            return self.makeExpr(line, types_mod.ty_text, .{ .builtin_call = .{
                .builtin = .concat,
                .args = try lowered_args.toOwnedSlice(self.arena),
            } });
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

pub fn lowerField(self: *LowerCtx, obj_ast: *ast.Expr, field: []const u8, sp: Span, line: u32) LowerError!*const ir.Expr {
    if (try async_pass.actionReceiver(self, obj_ast, line)) |status| return lowerFieldOnObj(self, status, field, sp, line);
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
    return lowerFieldOnObj(self, obj_ir, field, sp, line);
}

fn lowerFieldOnObj(self: *LowerCtx, obj_ir: *const ir.Expr, field: []const u8, sp: Span, line: u32) LowerError!*const ir.Expr {
    if (obj_ir.ty == types_mod.ty_invalid) return self.makeExpr(line, types_mod.ty_invalid, .none_lit);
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

pub fn lowerIndex(self: *LowerCtx, obj_ast: *ast.Expr, idx_ast: *ast.Expr, sp: Span, line: u32) LowerError!*const ir.Expr {
    const obj_ir = try self.lowerExpr(obj_ast, null);
    if (obj_ir.ty == types_mod.ty_invalid) return self.makeExpr(line, types_mod.ty_invalid, .none_lit);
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

pub fn lowerListLit(self: *LowerCtx, items: []const *ast.Expr, expected: ?TypeId, sp: Span, line: u32) LowerError!*const ir.Expr {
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

pub fn lowerMapLit(self: *LowerCtx, entries: []const ast.MapEntry, expected: ?TypeId, sp: Span, line: u32) LowerError!*const ir.Expr {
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

pub fn validateStructDefaults(self: *LowerCtx) LowerError!void {
    for (self.struct_order.items) |sname| {
        const sm = self.struct_map.get(sname) orelse continue;
        const sdef = &self.types.structs.items[sm.idx];
        for (sm.decl.fields, 0..) |f, fi_idx| {
            const def_ast = f.default orelse continue;
            const saved_fn_len = self.functions.items.len;
            const saved_next_func_id = self.next_func_id;
            defer {
                self.functions.items.len = saved_fn_len;
                self.next_func_id = saved_next_func_id;
            }
            var scratch_fn = FnBuild{
                .id = 0,
                .name = "$struct_default_check",
                .line = self.lineOf(f.span),
                .end_line = self.endLineOf(f.span),
                .param_count = 0,
                .ret = .{ .single = sdef.fields[fi_idx].ty },
                .is_top_level = false,
            };
            const prev_fn = self.cur_fn;
            self.cur_fn = &scratch_fn;
            defer self.cur_fn = prev_fn;

            _ = try self.lowerStructDefault(sm.idx, @intCast(fi_idx), sname, f.name, def_ast, sdef.fields[fi_idx].ty);
        }
    }
}

pub fn lowerStructDefault(
    self: *LowerCtx,
    struct_idx: u32,
    field_idx: u32,
    struct_name: []const u8,
    field_name: []const u8,
    def_ast: *const ast.Expr,
    expected_ty: TypeId,
) LowerError!*const ir.Expr {
    const max_default_depth: usize = 32;
    for (self.default_field_stack.items) |active| {
        if (active.struct_idx == struct_idx and active.field_idx == field_idx) {
            return self.failFmt(def_ast.span, "cyclic default value in struct '{s}'", .{struct_name});
        }
    }
    if (self.default_field_stack.items.len >= max_default_depth) {
        return self.failFmt(def_ast.span, "struct default nesting depth exceeded in '{s}'", .{struct_name});
    }
    try self.default_field_stack.append(self.arena, .{ .struct_idx = struct_idx, .field_idx = field_idx });
    defer _ = self.default_field_stack.pop();

    const saved_store = self.cur_store;
    const saved_view = self.cur_view;
    self.cur_store = null;
    self.cur_view = null;
    defer {
        self.cur_store = saved_store;
        self.cur_view = saved_view;
    }

    if (self.cur_fn) |fb| {
        const saved_scopes = fb.scopes;
        const saved_parent = fb.parent;
        const saved_in_default = fb.in_struct_default;
        fb.scopes = .empty;
        fb.parent = null;
        fb.in_struct_default = true;
        defer {
            fb.scopes = saved_scopes;
            fb.parent = saved_parent;
            fb.in_struct_default = saved_in_default;
        }
        const val_ir = try self.lowerExpr(def_ast, expected_ty);
        if (!self.types.canAssign(expected_ty, val_ir.ty)) {
            return self.failFmt(def_ast.span, "default value for field '{s}' in struct '{s}' has wrong type", .{ field_name, struct_name });
        }
        return val_ir;
    }

    const val_ir = try self.lowerExpr(def_ast, expected_ty);
    if (!self.types.canAssign(expected_ty, val_ir.ty)) {
        return self.failFmt(def_ast.span, "default value for field '{s}' in struct '{s}' has wrong type", .{ field_name, struct_name });
    }
    return val_ir;
}

pub fn lowerStructLit(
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
                if (msg_expr != null) return self.fail(fi.span, "duplicate field 'message' in struct 'Error'");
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

    const supplied = try self.arena.alloc(bool, sdef.fields.len);
    @memset(supplied, false);

    var fvals: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
    for (inits) |fi| {
        const fi_idx = sdef.findField(fi.name) orelse {
            return self.failFmt(fi.span, "unknown field '{s}' on struct '{s}'", .{ fi.name, type_name });
        };
        if (supplied[fi_idx]) {
            return self.failFmt(fi.span, "duplicate field '{s}' in struct '{s}'", .{ fi.name, type_name });
        }
        supplied[fi_idx] = true;
        const f = sdef.fields[fi_idx];
        const val_ir = try self.lowerExpr(fi.value, f.ty);
        if (!self.types.canAssign(f.ty, val_ir.ty)) {
            return self.failFmt(fi.value.span, "field '{s}' type mismatch in struct '{s}'", .{ f.name, type_name });
        }
        if (val_ir.kind != .none_lit) {
            try fvals.append(self.arena, .{ .name = f.name, .value = val_ir });
        }
    }

    for (sdef.fields, 0..) |f, fi_idx| {
        if (supplied[fi_idx]) continue;
        const def_ast = sm.decl.fields[fi_idx].default orelse {
            return self.failFmt(sp, "missing required field '{s}' in struct '{s}'", .{ f.name, type_name });
        };
        const val_ir = try self.lowerStructDefault(sm.idx, @intCast(fi_idx), type_name, f.name, def_ast, f.ty);
        if (val_ir.kind != .none_lit) {
            try fvals.append(self.arena, .{ .name = f.name, .value = val_ir });
        }
    }
    return self.makeExpr(line, sm.type_id, .{ .struct_lit = try fvals.toOwnedSlice(self.arena) });
}

pub fn lowerBlockExpr(self: *LowerCtx, blk: ast.Block, expected: ?TypeId, line: u32) LowerError!*const ir.Expr {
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

pub fn lowerIfExpr(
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

pub fn lowerMatchExpr(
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

pub fn lowerClosure(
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

pub fn unifyBranchTypes(self: *LowerCtx, a: TypeId, b: TypeId, sp: Span) LowerError!TypeId {
    if (a == types_mod.ty_never) return b;
    if (b == types_mod.ty_never) return a;
    if (a == b) return a;
    if (self.types.canAssign(a, b)) return a;
    if (self.types.canAssign(b, a)) return b;
    if (a == types_mod.ty_none_lit) return self.types.makeOptional(self.arena, b);
    if (b == types_mod.ty_none_lit) return self.types.makeOptional(self.arena, a);
    return self.fail(sp, "incompatible branch types");
}
