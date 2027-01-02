const core = @import("lower.zig");
const std = @import("std");
const ast = @import("ast.zig");
const ir = @import("ir.zig");
const types_mod = @import("types.zig");
const LowerError = core.LowerError;
const LowerCtx = core.LowerCtx;
const TypeId = core.TypeId;

pub const DeferEntry = union(enum) {
    legacy: *const ast.Stmt,
    captured: []const ir.Stmt,
};

const CaptureOptions = struct {
    is_const: bool,
    mutation_root: ?*const ast.Expr = null,
};

fn isStaticCalleeIdent(self: *LowerCtx, name: []const u8) bool {
    return lookupVarEntry(self, name) == null;
}

fn isStaticReceiver(self: *LowerCtx, obj: *const ast.Expr) bool {
    if (obj.kind != .ident) return false;
    const name = obj.kind.ident;
    if (lookupVarEntry(self, name) != null) return false;
    if (std.mem.eql(u8, name, "editor")) return true;
    if (self.enum_map.contains(name)) return true;
    if (self.store_map.contains(name)) return true;
    if (self.resolveReceiverType(name) != null) return true;
    return false;
}

fn isRegisteredMethod(self: *LowerCtx, recv_ty: TypeId, name: []const u8) bool {
    if (self.types.get(recv_ty) == .list) {
        return std.mem.eql(u8, name, "push") or std.mem.eql(u8, name, "get") or
            std.mem.eql(u8, name, "slice") or std.mem.eql(u8, name, "pop");
    }
    const key = core.MethodKey{ .receiver_ty = recv_ty, .name = name };
    return self.method_map.contains(key) or self.extern_method_map.contains(key);
}

fn isStructFnField(self: *LowerCtx, recv_ty: TypeId, name: []const u8) bool {
    switch (self.types.get(recv_ty)) {
        .struct_ty => |sidx| {
            const sdef = &self.types.structs.items[sidx];
            const fidx = sdef.findField(name) orelse return false;
            return self.types.get(sdef.fields[fidx].ty) == .fn_ty;
        },
        else => return false,
    }
}

fn paramType(self: *LowerCtx, ty: TypeId, index: usize) ?TypeId {
    return switch (self.types.get(ty)) {
        .fn_ty => |ft| if (index < ft.params.len) ft.params[index] else null,
        else => null,
    };
}

fn sliceParam(params: []const TypeId, index: usize) ?TypeId {
    return if (index < params.len) params[index] else null;
}

fn methodParam(self: *LowerCtx, recv_ty: TypeId, method_name: []const u8, index: usize, has_receiver_arg: bool) ?TypeId {
    switch (self.types.get(recv_ty)) {
        .list => |elem_ty| {
            if (std.mem.eql(u8, method_name, "push")) return if (index == 0) elem_ty else null;
            if (std.mem.eql(u8, method_name, "get")) return if (index == 0) types_mod.ty_number else null;
            if (std.mem.eql(u8, method_name, "slice")) return if (index < 2) types_mod.ty_number else null;
            return null;
        },
        else => {},
    }
    const offset: usize = if (has_receiver_arg) 1 else 0;
    var mit = self.method_map.iterator();
    while (mit.next()) |entry| {
        if (entry.key_ptr.receiver_ty == recv_ty and std.mem.eql(u8, entry.key_ptr.name, method_name)) {
            const fm = self.fn_map.get(entry.value_ptr.*) orelse return null;
            return sliceParam(fm.params, offset + index);
        }
    }
    var eit = self.extern_method_map.iterator();
    while (eit.next()) |entry| {
        if (entry.key_ptr.receiver_ty == recv_ty and std.mem.eql(u8, entry.key_ptr.name, method_name)) {
            return sliceParam(entry.value_ptr.params, offset + index);
        }
    }
    return null;
}

fn expectedArgumentType(
    self: *LowerCtx,
    callee: *const ast.Expr,
    recv_ty: ?TypeId,
    index: usize,
    label: ?[]const u8,
) ?TypeId {
    switch (callee.kind) {
        .ident => |name| {
            if (lookupVarEntry(self, name)) |v| return paramType(self, v.ty, index);
            if (self.cur_store) |sm| {
                if (sm.findAction(name)) |ac| return sliceParam(ac.params, index);
            }
            if (self.extern_fn_map.get(name)) |em| return sliceParam(em.params, index);
            if (self.fn_map.get(name)) |fm| return sliceParam(fm.params, index);
            if (self.const_map.get(name)) |cm| return paramType(self, cm.ty, index);
            return null;
        },
        .field => |fld| {
            const mname = fld.name;
            if (fld.object.kind == .ident and lookupVarEntry(self, fld.object.kind.ident) == null) {
                const qname = fld.object.kind.ident;
                if (self.enum_map.getPtr(qname)) |em| {
                    const edef = &self.types.enums.items[em.idx];
                    const vidx = edef.findVariant(mname) orelse return null;
                    const v = &edef.variants[vidx];
                    if (label) |lbl| {
                        for (v.fields) |field| {
                            if (std.mem.eql(u8, field.name, lbl)) return field.ty;
                        }
                        return null;
                    }
                    return if (index < v.fields.len) v.fields[index].ty else null;
                }
                if (self.store_map.getPtr(qname)) |sm| {
                    if (sm.findAction(mname)) |ac| return sliceParam(ac.params, index);
                    return null;
                }
                if (self.resolveReceiverType(qname)) |rty| return methodParam(self, rty, mname, index, false);
                return null;
            }
            const rty = recv_ty orelse self.inferExprTypeQuick(fld.object) orelse return null;
            return methodParam(self, rty, mname, index, true);
        },
        else => return null,
    }
}

fn lookupVarEntry(self: *LowerCtx, name: []const u8) ?core.VarEntry {
    if (self.cur_fn) |fb0| {
        var cur: ?*core.FnBuild = fb0;
        while (cur) |fb| : (cur = fb.parent) {
            if (fb.lookupLocal(name)) |v| return v;
        }
    }
    return null;
}

fn captureExpr(
    self: *LowerCtx,
    expr: *const ast.Expr,
    line: u32,
    out: *std.ArrayListUnmanaged(ir.Stmt),
    options: CaptureOptions,
    expected: ?TypeId,
) LowerError!*ast.Expr {
    const fb = self.cur_fn orelse return self.fail(expr.span, "'defer' outside function");
    const val = try self.lowerExpr(expr, expected);
    const lid = try fb.allocLocal(self.arena, "$defer", true);
    const name = try std.fmt.allocPrint(self.arena, "$defer{d}", .{lid});
    var alias: ?[]const u8 = null;
    if (expr.kind == .ident) {
        if (lookupVarEntry(self, expr.kind.ident)) |entry| alias = entry.alias_source;
    }
    try fb.currentScope().vars.append(self.arena, .{
        .name = name,
        .local_id = lid,
        .ty = val.ty,
        .is_const = options.is_const,
        .alias_source = alias,
        .mutation_root = options.mutation_root,
    });
    try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val } } });
    const node = try self.arena.create(ast.Expr);
    node.* = .{ .span = expr.span, .kind = .{ .ident = name } };
    return node;
}

fn captureReceiver(self: *LowerCtx, expr: *const ast.Expr, line: u32, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!*ast.Expr {
    const is_const = try self.isTargetConst(expr);
    return captureExpr(self, expr, line, out, .{ .is_const = is_const, .mutation_root = expr }, null);
}

fn captureArgument(self: *LowerCtx, expr: *const ast.Expr, line: u32, out: *std.ArrayListUnmanaged(ir.Stmt), expected: ?TypeId) LowerError!*ast.Expr {
    return captureExpr(self, expr, line, out, .{ .is_const = true }, expected);
}

pub fn registerDefer(
    self: *LowerCtx,
    inner: *const ast.Stmt,
    line: u32,
    out: *std.ArrayListUnmanaged(ir.Stmt),
) LowerError!void {
    const fb = self.cur_fn orelse return self.fail(inner.span, "'defer' outside function");
    if (fb.in_defer) return self.fail(inner.span, "nested 'defer' inside a defer block is not allowed");

    const call_expr = switch (inner.kind) {
        .expr_stmt => |e| switch (e.kind) {
            .call => e,
            else => return self.fail(inner.span, "use defer followed by a call"),
        },
        .block_stmt, .return_stmt, .break_stmt, .continue_stmt, .defer_stmt, .defer_cancel => {
            try fb.currentScope().defers.append(self.arena, .{ .legacy = inner });
            return;
        },
        else => return self.fail(inner.span, "use defer followed by a call"),
    };
    const call = call_expr.kind.call;

    const prev_in_defer = fb.in_defer;
    fb.in_defer = true;
    defer fb.in_defer = prev_in_defer;

    var rewritten_callee: *ast.Expr = call.callee;
    var recv_ty: ?TypeId = null;
    if (call.callee.kind == .field) {
        const fld = call.callee.kind.field;
        if (!isStaticReceiver(self, fld.object)) {
            const recv = try captureReceiver(self, fld.object, line, out);
            if (recv.kind == .ident) {
                if (lookupVarEntry(self, recv.kind.ident)) |entry| recv_ty = entry.ty;
            }
            var capture_field = false;
            if (recv_ty) |rty| {
                capture_field = !isRegisteredMethod(self, rty, fld.name) and isStructFnField(self, rty, fld.name);
            }
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = call.callee.span, .kind = .{ .field = .{ .object = recv, .name = fld.name } } };
            rewritten_callee = if (capture_field)
                try captureExpr(self, node, line, out, .{ .is_const = true }, null)
            else
                node;
        }
    } else if (call.callee.kind == .ident) {
        if (!isStaticCalleeIdent(self, call.callee.kind.ident)) {
            rewritten_callee = try captureExpr(self, call.callee, line, out, .{ .is_const = true }, null);
        }
    } else {
        rewritten_callee = try captureExpr(self, call.callee, line, out, .{ .is_const = true }, null);
    }

    const rewritten_args = try self.arena.alloc(ast.Arg, call.args.len);
    for (call.args, 0..) |arg, i| {
        const expected = expectedArgumentType(self, rewritten_callee, recv_ty, i, arg.label);
        const val = try captureArgument(self, arg.value, line, out, expected);
        rewritten_args[i] = .{ .span = arg.span, .label = arg.label, .value = val };
    }

    const rewritten = try self.arena.create(ast.Expr);
    rewritten.* = .{ .span = call_expr.span, .kind = .{ .call = .{
        .callee = rewritten_callee,
        .args = rewritten_args,
    } } };

    var exit_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    const stmt_ast = ast.Stmt{ .span = inner.span, .kind = .{ .expr_stmt = rewritten } };
    try self.lowerStmt(stmt_ast, &exit_stmts);
    try fb.currentScope().defers.append(self.arena, .{ .captured = try exit_stmts.toOwnedSlice(self.arena) });
}
