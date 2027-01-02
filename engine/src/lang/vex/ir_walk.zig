const std = @import("std");
const ir = @import("ir.zig");

const ExprPtr = *const ir.Expr;

fn ReturnError(comptime Ret: type) type {
    return switch (@typeInfo(Ret)) {
        .error_union => |eu| eu.error_set,
        else => error{},
    };
}

fn WalkError(comptime CtxPtr: type) type {
    const Ctx = @typeInfo(CtxPtr).pointer.child;
    const S = if (@hasDecl(Ctx, "onStmt")) ReturnError(@typeInfo(@TypeOf(Ctx.onStmt)).@"fn".return_type.?) else error{};
    const E = if (@hasDecl(Ctx, "onExpr")) ReturnError(@typeInfo(@TypeOf(Ctx.onExpr)).@"fn".return_type.?) else error{};
    return S || E;
}

fn isInfallible(comptime E: type) bool {
    return E == error{};
}

fn WalkResult(comptime CtxPtr: type) type {
    const E = WalkError(CtxPtr);
    return if (isInfallible(E)) void else E!void;
}

fn invokeWalkHook(comptime hook: anytype, ctx: anytype, item: anytype) WalkError(@TypeOf(ctx))!bool {
    const raw = hook(ctx, item);
    const R = @TypeOf(raw);
    return switch (@typeInfo(R)) {
        .void => true,
        .bool => raw,
        .error_union => |eu| switch (@typeInfo(eu.payload)) {
            .void => {
                try raw;
                return true;
            },
            .bool => try raw,
            else => @compileError("ir_walk hook must return void, bool, !void, or !bool"),
        },
        else => @compileError("ir_walk hook must return void, bool, !void, or !bool"),
    };
}

pub fn walkStmts(ctx: anytype, stmts: []const ir.Stmt) WalkResult(@TypeOf(ctx)) {
    if (comptime isInfallible(WalkError(@TypeOf(ctx)))) {
        walkStmtsInner(ctx, stmts) catch |err| switch (err) {};
    } else {
        return walkStmtsInner(ctx, stmts);
    }
}

pub fn walkStmt(ctx: anytype, stmt: ir.Stmt) WalkResult(@TypeOf(ctx)) {
    if (comptime isInfallible(WalkError(@TypeOf(ctx)))) {
        walkStmtInner(ctx, stmt) catch |err| switch (err) {};
    } else {
        return walkStmtInner(ctx, stmt);
    }
}

pub fn walkExpr(ctx: anytype, expr: ExprPtr) WalkResult(@TypeOf(ctx)) {
    if (comptime isInfallible(WalkError(@TypeOf(ctx)))) {
        walkExprInner(ctx, expr) catch |err| switch (err) {};
    } else {
        return walkExprInner(ctx, expr);
    }
}

fn walkStmtsInner(ctx: anytype, stmts: []const ir.Stmt) WalkError(@TypeOf(ctx))!void {
    for (stmts) |stmt| {
        try walkStmtInner(ctx, stmt);
    }
}

fn walkStmtInner(ctx: anytype, stmt: ir.Stmt) WalkError(@TypeOf(ctx))!void {
    const Ctx = @typeInfo(@TypeOf(ctx)).pointer.child;
    if (@hasDecl(Ctx, "onStmt")) {
        if (!try invokeWalkHook(Ctx.onStmt, ctx, stmt)) return;
    }
    switch (stmt.kind) {
        .let_local => |ll| try walkExprInner(ctx, ll.value),
        .let_pair => |lp| try walkExprInner(ctx, lp.call),
        .set_local => |sl| try walkExprInner(ctx, sl.value),
        .set_upval => |su| try walkExprInner(ctx, su.value),
        .set_field => |sf| {
            try walkExprInner(ctx, sf.object);
            try walkExprInner(ctx, sf.value);
        },
        .set_list_idx => |sli| {
            try walkExprInner(ctx, sli.list);
            try walkExprInner(ctx, sli.index);
            try walkExprInner(ctx, sli.value);
        },
        .set_map_idx => |smi| {
            try walkExprInner(ctx, smi.map);
            try walkExprInner(ctx, smi.key);
            try walkExprInner(ctx, smi.value);
        },
        .list_push => |lp| {
            try walkExprInner(ctx, lp.list);
            try walkExprInner(ctx, lp.value);
        },
        .store_set => |ss| try walkExprInner(ctx, ss.value),
        .view_state_set => |vs| {
            try walkExprInner(ctx, vs.state_obj);
            try walkExprInner(ctx, vs.value);
        },
        .expr_stmt => |e| try walkExprInner(ctx, e),
        .return_void, .break_stmt, .continue_stmt => {},
        .return_one => |e| try walkExprInner(ctx, e),
        .return_pair => |rp| {
            try walkExprInner(ctx, rp.first);
            try walkExprInner(ctx, rp.second);
        },
        .if_stmt => |ifs| {
            try walkExprInner(ctx, ifs.cond);
            try walkStmtsInner(ctx, ifs.then_stmts);
            try walkStmtsInner(ctx, ifs.else_stmts);
        },
        .while_stmt => |ws| {
            try walkExprInner(ctx, ws.cond);
            try walkStmtsInner(ctx, ws.body);
        },
        .for_range => |fr| {
            try walkExprInner(ctx, fr.start);
            try walkExprInner(ctx, fr.end_val);
            try walkStmtsInner(ctx, fr.body);
        },
        .for_list => |fl| {
            try walkExprInner(ctx, fl.list);
            try walkStmtsInner(ctx, fl.body);
        },
        .for_map => |fm| {
            try walkExprInner(ctx, fm.map);
            try walkStmtsInner(ctx, fm.body);
        },
        .block => |b| try walkStmtsInner(ctx, b.stmts),
    }
}

fn walkExprInner(ctx: anytype, expr: ExprPtr) WalkError(@TypeOf(ctx))!void {
    const Ctx = @typeInfo(@TypeOf(ctx)).pointer.child;
    if (@hasDecl(Ctx, "onExpr")) {
        if (!try invokeWalkHook(Ctx.onExpr, ctx, expr)) return;
    }
    switch (expr.kind) {
        .number, .string, .bool_lit, .none_lit, .local, .upval, .module_get, .store_get, .editor_read, .closure => {},
        .unary => |u| try walkExprInner(ctx, u.operand),
        .binary => |b| {
            try walkExprInner(ctx, b.lhs);
            try walkExprInner(ctx, b.rhs);
        },
        .struct_eq => |se| {
            try walkExprInner(ctx, se.lhs);
            try walkExprInner(ctx, se.rhs);
        },
        .enum_eq => |ee| {
            try walkExprInner(ctx, ee.lhs);
            try walkExprInner(ctx, ee.rhs);
        },
        .coalesce => |c| {
            try walkExprInner(ctx, c.lhs);
            try walkExprInner(ctx, c.rhs);
        },
        .try_expr => |te| {
            try walkExprInner(ctx, te.call);
            try walkStmtsInner(ctx, te.defers);
        },
        .try_catch => |tc| {
            try walkStmtsInner(ctx, tc.catch_stmts);
            try walkExprInner(ctx, tc.catch_val);
        },
        .call => |c| {
            try walkExprInner(ctx, c.callee);
            for (c.args) |arg| try walkExprInner(ctx, arg);
        },
        .extern_call => |ec| {
            for (ec.args) |arg| try walkExprInner(ctx, arg);
        },
        .extern_method_call => |em| {
            try walkExprInner(ctx, em.receiver);
            for (em.args) |arg| try walkExprInner(ctx, arg);
        },
        .store_action_call => |sc| {
            for (sc.args) |arg| try walkExprInner(ctx, arg);
        },
        .editor_action => |ea| {
            for (ea.args) |arg| try walkExprInner(ctx, arg);
        },
        .async_op => |ao| {
            for (ao.args) |arg| try walkExprInner(ctx, arg);
        },
        .view_call => |vc| {
            for (vc.props) |p| try walkExprInner(ctx, p.value);
        },
        .builtin_call => |bc| {
            for (bc.args) |arg| try walkExprInner(ctx, arg);
        },
        .field_get => |fg| try walkExprInner(ctx, fg.object),
        .list_get_checked => |lg| {
            try walkExprInner(ctx, lg.list);
            try walkExprInner(ctx, lg.index);
        },
        .list_get_opt => |lg| {
            try walkExprInner(ctx, lg.list);
            try walkExprInner(ctx, lg.index);
        },
        .list_len => |l| try walkExprInner(ctx, l),
        .map_get => |mg| {
            try walkExprInner(ctx, mg.map);
            try walkExprInner(ctx, mg.key);
        },
        .list_lit => |items| {
            for (items) |it| try walkExprInner(ctx, it);
        },
        .map_lit => |ml| {
            for (ml.keys) |k| try walkExprInner(ctx, k);
            for (ml.vals) |v| try walkExprInner(ctx, v);
        },
        .struct_lit => |fields| {
            for (fields) |f| try walkExprInner(ctx, f.value);
        },
        .tagged_variant => |tv| {
            for (tv.fields) |f| try walkExprInner(ctx, f.value);
        },
        .tagged_is => |ti| try walkExprInner(ctx, ti.value),
        .block_expr => |be| {
            try walkStmtsInner(ctx, be.stmts);
            try walkExprInner(ctx, be.result);
        },
        .if_expr => |ie| {
            try walkExprInner(ctx, ie.cond);
            try walkStmtsInner(ctx, ie.then_stmts);
            try walkExprInner(ctx, ie.then_val);
            try walkStmtsInner(ctx, ie.else_stmts);
            try walkExprInner(ctx, ie.else_val);
        },
        .match_expr => |me| {
            try walkExprInner(ctx, me.scrutinee);
            for (me.arms) |arm| {
                if (arm.cond) |c| try walkExprInner(ctx, c);
                try walkStmtsInner(ctx, arm.binds);
                if (arm.guard) |g| try walkExprInner(ctx, g);
                try walkExprInner(ctx, arm.body);
            }
        },
    }
}

fn RewriteError(comptime CtxPtr: type) type {
    const Ctx = @typeInfo(CtxPtr).pointer.child;
    const PreS = if (@hasDecl(Ctx, "preStmt")) ReturnError(@typeInfo(@TypeOf(Ctx.preStmt)).@"fn".return_type.?) else error{};
    const PreE = if (@hasDecl(Ctx, "preExpr")) ReturnError(@typeInfo(@TypeOf(Ctx.preExpr)).@"fn".return_type.?) else error{};
    const PostS = if (@hasDecl(Ctx, "mapStmt")) ReturnError(@typeInfo(@TypeOf(Ctx.mapStmt)).@"fn".return_type.?) else error{};
    const PostE = if (@hasDecl(Ctx, "mapExpr")) ReturnError(@typeInfo(@TypeOf(Ctx.mapExpr)).@"fn".return_type.?) else error{};
    return error{OutOfMemory} || PreS || PreE || PostS || PostE;
}

fn rewriteExprSlice(a: std.mem.Allocator, ctx: anytype, items: []const ExprPtr) RewriteError(@TypeOf(ctx))![]const ExprPtr {
    var out = try a.alloc(ExprPtr, items.len);
    var changed = false;
    for (items, 0..) |it, i| {
        const next = try rewriteExpr(a, ctx, it);
        if (next != it) changed = true;
        out[i] = next;
    }
    if (!changed) {
        a.free(out);
        return items;
    }
    return out;
}

fn rewriteFieldSlice(a: std.mem.Allocator, ctx: anytype, fields: []const ir.FieldVal) RewriteError(@TypeOf(ctx))![]const ir.FieldVal {
    var out = try a.alloc(ir.FieldVal, fields.len);
    var changed = false;
    for (fields, 0..) |f, i| {
        const next = try rewriteExpr(a, ctx, f.value);
        if (next != f.value) changed = true;
        out[i] = .{ .name = f.name, .value = next };
    }
    if (!changed) {
        a.free(out);
        return fields;
    }
    return out;
}

pub fn rewriteStmts(a: std.mem.Allocator, ctx: anytype, stmts: []const ir.Stmt) RewriteError(@TypeOf(ctx))![]const ir.Stmt {
    var out = try a.alloc(ir.Stmt, stmts.len);
    for (stmts, 0..) |s, i| {
        out[i] = try rewriteStmt(a, ctx, s);
    }
    return out;
}

pub fn rewriteStmt(a: std.mem.Allocator, ctx: anytype, stmt: ir.Stmt) RewriteError(@TypeOf(ctx))!ir.Stmt {
    const Ctx = @typeInfo(@TypeOf(ctx)).pointer.child;
    if (@hasDecl(Ctx, "preStmt")) {
        try ctx.preStmt(stmt);
    }
    var ns = stmt;
    switch (stmt.kind) {
        .let_local => |ll| ns.kind.let_local.value = try rewriteExpr(a, ctx, ll.value),
        .let_pair => |lp| ns.kind.let_pair.call = try rewriteExpr(a, ctx, lp.call),
        .set_local => |sl| ns.kind.set_local.value = try rewriteExpr(a, ctx, sl.value),
        .set_upval => |su| ns.kind.set_upval.value = try rewriteExpr(a, ctx, su.value),
        .set_field => |sf| {
            ns.kind.set_field.object = try rewriteExpr(a, ctx, sf.object);
            ns.kind.set_field.value = try rewriteExpr(a, ctx, sf.value);
        },
        .set_list_idx => |sli| {
            ns.kind.set_list_idx.list = try rewriteExpr(a, ctx, sli.list);
            ns.kind.set_list_idx.index = try rewriteExpr(a, ctx, sli.index);
            ns.kind.set_list_idx.value = try rewriteExpr(a, ctx, sli.value);
        },
        .set_map_idx => |smi| {
            ns.kind.set_map_idx.map = try rewriteExpr(a, ctx, smi.map);
            ns.kind.set_map_idx.key = try rewriteExpr(a, ctx, smi.key);
            ns.kind.set_map_idx.value = try rewriteExpr(a, ctx, smi.value);
        },
        .list_push => |lp| {
            ns.kind.list_push.list = try rewriteExpr(a, ctx, lp.list);
            ns.kind.list_push.value = try rewriteExpr(a, ctx, lp.value);
        },
        .store_set => |ss| ns.kind.store_set.value = try rewriteExpr(a, ctx, ss.value),
        .view_state_set => |vs| {
            ns.kind.view_state_set.state_obj = try rewriteExpr(a, ctx, vs.state_obj);
            ns.kind.view_state_set.value = try rewriteExpr(a, ctx, vs.value);
        },
        .expr_stmt => |e| ns.kind.expr_stmt = try rewriteExpr(a, ctx, e),
        .return_void, .break_stmt, .continue_stmt => {},
        .return_one => |e| ns.kind.return_one = try rewriteExpr(a, ctx, e),
        .return_pair => |rp| {
            ns.kind.return_pair.first = try rewriteExpr(a, ctx, rp.first);
            ns.kind.return_pair.second = try rewriteExpr(a, ctx, rp.second);
        },
        .if_stmt => |ifs| {
            ns.kind.if_stmt.cond = try rewriteExpr(a, ctx, ifs.cond);
            ns.kind.if_stmt.then_stmts = try rewriteStmts(a, ctx, ifs.then_stmts);
            ns.kind.if_stmt.else_stmts = try rewriteStmts(a, ctx, ifs.else_stmts);
        },
        .while_stmt => |ws| {
            ns.kind.while_stmt.cond = try rewriteExpr(a, ctx, ws.cond);
            ns.kind.while_stmt.body = try rewriteStmts(a, ctx, ws.body);
        },
        .for_range => |fr| {
            ns.kind.for_range.start = try rewriteExpr(a, ctx, fr.start);
            ns.kind.for_range.end_val = try rewriteExpr(a, ctx, fr.end_val);
            ns.kind.for_range.body = try rewriteStmts(a, ctx, fr.body);
        },
        .for_list => |fl| {
            ns.kind.for_list.list = try rewriteExpr(a, ctx, fl.list);
            ns.kind.for_list.body = try rewriteStmts(a, ctx, fl.body);
        },
        .for_map => |fm| {
            ns.kind.for_map.map = try rewriteExpr(a, ctx, fm.map);
            ns.kind.for_map.body = try rewriteStmts(a, ctx, fm.body);
        },
        .block => |b| ns.kind.block.stmts = try rewriteStmts(a, ctx, b.stmts),
    }
    if (@hasDecl(Ctx, "mapStmt")) {
        return ctx.mapStmt(a, ns);
    }
    return ns;
}

pub fn rewriteExpr(a: std.mem.Allocator, ctx: anytype, expr: ExprPtr) RewriteError(@TypeOf(ctx))!ExprPtr {
    const Ctx = @typeInfo(@TypeOf(ctx)).pointer.child;
    if (@hasDecl(Ctx, "preExpr")) {
        try ctx.preExpr(expr);
    }
    var rebuilt: ExprPtr = expr;
    switch (expr.kind) {
        .number, .string, .bool_lit, .none_lit, .local, .upval, .module_get, .store_get, .editor_read, .closure => {},
        .unary => |u| {
            const op = try rewriteExpr(a, ctx, u.operand);
            if (op != u.operand) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .unary = .{ .op = u.op, .operand = op } } };
                rebuilt = ne;
            }
        },
        .binary => |b| {
            const l = try rewriteExpr(a, ctx, b.lhs);
            const r = try rewriteExpr(a, ctx, b.rhs);
            if (l != b.lhs or r != b.rhs) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .binary = .{ .op = b.op, .lhs = l, .rhs = r } } };
                rebuilt = ne;
            }
        },
        .struct_eq => |se| {
            const l = try rewriteExpr(a, ctx, se.lhs);
            const r = try rewriteExpr(a, ctx, se.rhs);
            if (l != se.lhs or r != se.rhs) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .struct_eq = .{ .lhs = l, .rhs = r, .struct_idx = se.struct_idx, .negate = se.negate } } };
                rebuilt = ne;
            }
        },
        .enum_eq => |ee| {
            const l = try rewriteExpr(a, ctx, ee.lhs);
            const r = try rewriteExpr(a, ctx, ee.rhs);
            if (l != ee.lhs or r != ee.rhs) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .enum_eq = .{ .lhs = l, .rhs = r, .enum_idx = ee.enum_idx, .negate = ee.negate } } };
                rebuilt = ne;
            }
        },
        .coalesce => |c| {
            const l = try rewriteExpr(a, ctx, c.lhs);
            const r = try rewriteExpr(a, ctx, c.rhs);
            if (l != c.lhs or r != c.rhs) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .coalesce = .{ .lhs = l, .rhs = r } } };
                rebuilt = ne;
            }
        },
        .try_expr => |te| {
            const call = try rewriteExpr(a, ctx, te.call);
            const defers = try rewriteStmts(a, ctx, te.defers);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .try_expr = .{ .call = call, .defers = defers, .ret_has_value = te.ret_has_value } } };
            rebuilt = ne;
        },
        .try_catch => |tc| {
            const cstmts = try rewriteStmts(a, ctx, tc.catch_stmts);
            const cval = try rewriteExpr(a, ctx, tc.catch_val);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .try_catch = .{
                .thunk_func_id = tc.thunk_func_id,
                .err_local = tc.err_local,
                .catch_stmts = cstmts,
                .catch_val = cval,
            } } };
            rebuilt = ne;
        },
        .call => |c| {
            const callee = try rewriteExpr(a, ctx, c.callee);
            const args = try rewriteExprSlice(a, ctx, c.args);
            if (callee != c.callee or args.ptr != c.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .call = .{ .callee = callee, .args = args, .ret_count = c.ret_count } } };
                rebuilt = ne;
            }
        },
        .extern_call => |ec| {
            const args = try rewriteExprSlice(a, ctx, ec.args);
            if (args.ptr != ec.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .extern_call = .{
                    .extern_id = ec.extern_id,
                    .fn_idx = ec.fn_idx,
                    .args = args,
                    .ret_count = ec.ret_count,
                    .check_boundary = ec.check_boundary,
                    .binding = ec.binding,
                } } };
                rebuilt = ne;
            }
        },
        .extern_method_call => |em| {
            const recv = try rewriteExpr(a, ctx, em.receiver);
            const args = try rewriteExprSlice(a, ctx, em.args);
            if (recv != em.receiver or args.ptr != em.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .extern_method_call = .{
                    .receiver = recv,
                    .symbol = em.symbol,
                    .args = args,
                    .ret_count = em.ret_count,
                } } };
                rebuilt = ne;
            }
        },
        .store_action_call => |sc| {
            const args = try rewriteExprSlice(a, ctx, sc.args);
            if (args.ptr != sc.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .store_action_call = .{
                    .store_name = sc.store_name,
                    .action = sc.action,
                    .args = args,
                    .ret_count = sc.ret_count,
                } } };
                rebuilt = ne;
            }
        },
        .editor_action => |ea| {
            const args = try rewriteExprSlice(a, ctx, ea.args);
            if (args.ptr != ea.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .editor_action = .{ .kind = ea.kind, .args = args } } };
                rebuilt = ne;
            }
        },
        .async_op => |ao| {
            const args = try rewriteExprSlice(a, ctx, ao.args);
            if (args.ptr != ao.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .async_op = .{ .op = ao.op, .args = args, .ret_count = ao.ret_count } } };
                rebuilt = ne;
            }
        },
        .view_call => |vc| {
            const props = try rewriteFieldSlice(a, ctx, vc.props);
            if (props.ptr != vc.props.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .view_call = .{ .view_name = vc.view_name, .props = props } } };
                rebuilt = ne;
            }
        },
        .builtin_call => |bc| {
            const args = try rewriteExprSlice(a, ctx, bc.args);
            if (args.ptr != bc.args.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .builtin_call = .{ .builtin = bc.builtin, .args = args } } };
                rebuilt = ne;
            }
        },
        .field_get => |fg| {
            const obj = try rewriteExpr(a, ctx, fg.object);
            if (obj != fg.object) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .field_get = .{ .object = obj, .field = fg.field } } };
                rebuilt = ne;
            }
        },
        .list_get_checked => |lg| {
            const l = try rewriteExpr(a, ctx, lg.list);
            const idx = try rewriteExpr(a, ctx, lg.index);
            if (l != lg.list or idx != lg.index) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .list_get_checked = .{ .list = l, .index = idx } } };
                rebuilt = ne;
            }
        },
        .list_get_opt => |lg| {
            const l = try rewriteExpr(a, ctx, lg.list);
            const idx = try rewriteExpr(a, ctx, lg.index);
            if (l != lg.list or idx != lg.index) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .list_get_opt = .{ .list = l, .index = idx } } };
                rebuilt = ne;
            }
        },
        .list_len => |l| {
            const nl = try rewriteExpr(a, ctx, l);
            if (nl != l) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .list_len = nl } };
                rebuilt = ne;
            }
        },
        .map_get => |mg| {
            const m = try rewriteExpr(a, ctx, mg.map);
            const k = try rewriteExpr(a, ctx, mg.key);
            if (m != mg.map or k != mg.key) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .map_get = .{ .map = m, .key = k } } };
                rebuilt = ne;
            }
        },
        .list_lit => |items| {
            const next = try rewriteExprSlice(a, ctx, items);
            if (next.ptr != items.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .list_lit = next } };
                rebuilt = ne;
            }
        },
        .map_lit => |ml| {
            const keys = try rewriteExprSlice(a, ctx, ml.keys);
            const vals = try rewriteExprSlice(a, ctx, ml.vals);
            if (keys.ptr != ml.keys.ptr or vals.ptr != ml.vals.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .map_lit = .{ .keys = keys, .vals = vals, .key_is_number = ml.key_is_number } } };
                rebuilt = ne;
            }
        },
        .struct_lit => |fields| {
            const next = try rewriteFieldSlice(a, ctx, fields);
            if (next.ptr != fields.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .struct_lit = next } };
                rebuilt = ne;
            }
        },
        .tagged_variant => |tv| {
            const fields = try rewriteFieldSlice(a, ctx, tv.fields);
            if (fields.ptr != tv.fields.ptr) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .tagged_variant = .{ .tag = tv.tag, .fields = fields } } };
                rebuilt = ne;
            }
        },
        .tagged_is => |ti| {
            const v = try rewriteExpr(a, ctx, ti.value);
            if (v != ti.value) {
                const ne = try a.create(ir.Expr);
                ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .tagged_is = .{ .value = v, .tag = ti.tag } } };
                rebuilt = ne;
            }
        },
        .block_expr => |be| {
            const stmts = try rewriteStmts(a, ctx, be.stmts);
            const res = try rewriteExpr(a, ctx, be.result);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .block_expr = .{ .stmts = stmts, .result = res } } };
            rebuilt = ne;
        },
        .if_expr => |ie| {
            const cond = try rewriteExpr(a, ctx, ie.cond);
            const ts = try rewriteStmts(a, ctx, ie.then_stmts);
            const tv = try rewriteExpr(a, ctx, ie.then_val);
            const es = try rewriteStmts(a, ctx, ie.else_stmts);
            const ev = try rewriteExpr(a, ctx, ie.else_val);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .if_expr = .{
                .cond = cond,
                .then_stmts = ts,
                .then_val = tv,
                .else_stmts = es,
                .else_val = ev,
            } } };
            rebuilt = ne;
        },
        .match_expr => |me| {
            const scr = try rewriteExpr(a, ctx, me.scrutinee);
            var arms = try a.alloc(ir.MatchArm, me.arms.len);
            for (me.arms, 0..) |arm, i| {
                arms[i] = .{
                    .cond = if (arm.cond) |c| try rewriteExpr(a, ctx, c) else null,
                    .binds = try rewriteStmts(a, ctx, arm.binds),
                    .guard = if (arm.guard) |g| try rewriteExpr(a, ctx, g) else null,
                    .body = try rewriteExpr(a, ctx, arm.body),
                };
            }
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = expr.line, .ty = expr.ty, .kind = .{ .match_expr = .{
                .scrutinee_local = me.scrutinee_local,
                .scrutinee = scr,
                .arms = arms,
            } } };
            rebuilt = ne;
        },
    }
    if (@hasDecl(Ctx, "mapExpr")) {
        return ctx.mapExpr(a, rebuilt);
    }
    return rebuilt;
}

test "walkStmts visits nested expressions and short-circuits on false" {
    const types = @import("types.zig");
    const leaf_a = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .number = 1 } };
    const leaf_b = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .editor_read = .buffer } };
    const sum = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .binary = .{ .op = .add, .lhs = &leaf_a, .rhs = &leaf_b } } };
    const stmts = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &sum } }};

    const Counter = struct {
        exprs: usize = 0,
        found_editor: bool = false,
        pub fn onExpr(self: *@This(), e: ExprPtr) bool {
            self.exprs += 1;
            if (e.kind == .editor_read) {
                self.found_editor = true;
                return false;
            }
            return true;
        }
    };
    var c = Counter{};
    walkStmts(&c, &stmts);
    try std.testing.expectEqual(@as(usize, 3), c.exprs);
    try std.testing.expect(c.found_editor);
}

test "rewriteStmts maps matching leaf expressions without leaking" {
    const types = @import("types.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const one = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .number = 1 } };
    const two = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .number = 2 } };
    const sum = ir.Expr{ .line = 1, .ty = types.ty_number, .kind = .{ .binary = .{ .op = .add, .lhs = &one, .rhs = &two } } };
    const stmts = [_]ir.Stmt{.{ .line = 1, .kind = .{ .return_one = &sum } }};

    const Doubler = struct {
        pub fn mapExpr(_: *@This(), alloc: std.mem.Allocator, e: ExprPtr) error{OutOfMemory}!ExprPtr {
            if (e.kind == .number) {
                const ne = try alloc.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .number = e.kind.number * 2 } };
                return ne;
            }
            return e;
        }
    };
    var d = Doubler{};
    const out = try rewriteStmts(a, &d, &stmts);
    const bin = out[0].kind.return_one.kind.binary;
    try std.testing.expectEqual(@as(f64, 2), bin.lhs.kind.number);
    try std.testing.expectEqual(@as(f64, 4), bin.rhs.kind.number);
}
