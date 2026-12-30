const std = @import("std");
const span = @import("span.zig");
const ast = @import("ast.zig");
const types = @import("types.zig");
const ir = @import("ir.zig");
const lower = @import("lower.zig");

const LowerCtx = lower.LowerCtx;
const LowerError = lower.LowerError;
const FnBuild = lower.FnBuild;
const Span = span.Span;
const TypeId = types.TypeId;

pub fn actionReceiver(self: *LowerCtx, object: *ast.Expr, line: u32) LowerError!?*const ir.Expr {
    switch (object.kind) {
        .ident => |name| {
            const store = self.cur_store orelse return null;
            var scope = self.cur_fn;
            while (scope) |fb| : (scope = fb.parent) {
                if (fb.lookupLocal(name) != null) return null;
            }
            return lowerActionStatus(self, store, name, line);
        },
        .field => |field| {
            if (field.object.kind == .ident) {
                if (self.store_map.getPtr(field.object.kind.ident)) |store| {
                    if (store.key != null and store != self.cur_store) return self.fail(object.span, "select a store key before accessing an action");
                    return lowerActionStatus(self, store, field.name, line);
                }
            }
            const ty = self.types.get(self.inferExprTypeQuick(field.object) orelse return null);
            if (ty != .struct_ty) return null;
            const def = self.types.structs.items[ty.struct_ty];
            if (!def.is_store) return null;
            const store = self.store_map.getPtr(def.name) orelse return null;
            const action = store.findAction(field.name) orelse return null;
            const status = action.status orelse return null;
            const instance = try self.lowerExpr(field.object, null);
            return try self.makeExpr(line, status.ty, .{ .field_get = .{ .object = instance, .field = status.field } });
        },
        else => return null,
    }
}

fn lowerActionStatus(self: *LowerCtx, sm: *const lower.StoreMeta, name: []const u8, line: u32) LowerError!?*const ir.Expr {
    const action = sm.findAction(name) orelse return null;
    const status = action.status orelse return null;
    if (self.cur_fn) |fb| fb.uses_module = true;
    try self.recordStoreDep(sm.name, status.field);
    return try self.makeExpr(line, status.ty, .{ .store_get = .{ .store_name = sm.name, .field = status.field } });
}

pub fn lowerAsyncFn(
    self: *LowerCtx,
    func_id: u32,
    name: []const u8,
    params: []const ast.Param,
    param_types: []const TypeId,
    inner_ret: types.ReturnKind,
    body: ast.Block,
) LowerError!ir.Function {
    self.uses_async = true;
    const task_ty = try self.types.makeTask(self.arena, inner_ret);
    const outer_ret: types.ReturnKind = .{ .single = task_ty };

    var outer = FnBuild{
        .id = func_id,
        .name = name,
        .line = self.lineOf(body.span),
        .end_line = self.endLineOf(body.span),
        .param_count = @intCast(params.len),
        .ret = outer_ret,
        .is_top_level = true,
        .uses_module = true,
    };
    try outer.pushScope(self.arena, false);
    for (params, 0..) |p, i| {
        const lid = try outer.allocLocal(self.arena, p.name, true);
        try outer.currentScope().vars.append(self.arena, .{
            .name = p.name,
            .local_id = lid,
            .ty = param_types[i],
            .is_const = true,
        });
    }

    const prev_fn = self.cur_fn;
    self.cur_fn = &outer;
    defer self.cur_fn = prev_fn;

    const thunk_id = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);

    const thunk_name = try std.fmt.allocPrint(self.arena, "$async_{s}", .{name});
    const thunk_fn = try lowerAsyncBody(self, thunk_id, thunk_name, inner_ret, body, &outer);
    self.functions.items[thunk_id] = thunk_fn;

    const clo_ty = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{}, .ret = inner_ret } });
    const clo_e = try self.makeExpr(outer.line, clo_ty, .{ .closure = thunk_id });
    const status = if (self.cur_store) |sm| try lowerActionStatus(self, sm, name, outer.line) else null;
    const spawn_op: ir.AsyncOpKind = if (status != null) .submit_action else if (inner_ret == .fallible) .spawn_pair_task else .spawn_task;
    const args = if (status) |controller|
        try self.arena.dupe(*const ir.Expr, &.{
            controller,
            clo_e,
            try self.makeExpr(outer.line, types.ty_bool, .{ .bool_lit = inner_ret == .fallible and inner_ret.fallible == null }),
        })
    else
        try self.arena.dupe(*const ir.Expr, &.{clo_e});
    const spawn_e = try self.makeExpr(outer.line, task_ty, .{ .async_op = .{
        .op = spawn_op,
        .args = args,
        .ret_count = 1,
    } });
    const ret_stmt = ir.Stmt{ .line = outer.line, .kind = .{ .return_one = spawn_e } };
    _ = outer.popScope();

    return .{
        .id = outer.id,
        .name = outer.name,
        .line = outer.line,
        .end_line = outer.end_line,
        .param_count = outer.param_count,
        .locals = try outer.locals.toOwnedSlice(self.arena),
        .upvalues = try outer.upvalues.toOwnedSlice(self.arena),
        .uses_module = true,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = true,
        .body = try self.arena.dupe(ir.Stmt, &.{ret_stmt}),
    };
}

pub fn lowerAsyncTest(self: *LowerCtx, func_id: u32, name: []const u8, body: ast.Block) LowerError!ir.Function {
    self.uses_async = true;
    const task_ty = try self.types.makeTask(self.arena, .void_ret);
    var outer = FnBuild{
        .id = func_id,
        .name = name,
        .line = self.lineOf(body.span),
        .end_line = self.endLineOf(body.span),
        .param_count = 0,
        .ret = .void_ret,
        .is_top_level = true,
        .uses_module = true,
    };
    try outer.pushScope(self.arena, false);
    const prev_fn = self.cur_fn;
    self.cur_fn = &outer;
    defer self.cur_fn = prev_fn;

    const thunk_id = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);
    const thunk_name = try std.fmt.allocPrint(self.arena, "$atest_{d}", .{func_id});
    self.functions.items[thunk_id] = try lowerAsyncBody(self, thunk_id, thunk_name, .void_ret, body, &outer);

    const clo_ty = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{}, .ret = .void_ret } });
    const clo_e = try self.makeExpr(outer.line, clo_ty, .{ .closure = thunk_id });
    const spawn_e = try self.makeExpr(outer.line, task_ty, .{ .async_op = .{
        .op = .spawn_task,
        .args = try self.arena.dupe(*const ir.Expr, &.{clo_e}),
        .ret_count = 1,
    } });
    const run_e = try self.makeExpr(outer.line, types.ty_void, .{ .async_op = .{
        .op = .run_sync,
        .args = try self.arena.dupe(*const ir.Expr, &.{spawn_e}),
        .ret_count = 0,
    } });
    const stmts = try self.arena.dupe(ir.Stmt, &.{
        .{ .line = outer.line, .kind = .{ .expr_stmt = run_e } },
        .{ .line = outer.end_line, .kind = .return_void },
    });
    _ = outer.popScope();

    return .{
        .id = outer.id,
        .name = outer.name,
        .line = outer.line,
        .end_line = outer.end_line,
        .param_count = 0,
        .locals = try outer.locals.toOwnedSlice(self.arena),
        .upvalues = try outer.upvalues.toOwnedSlice(self.arena),
        .uses_module = true,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = false,
        .body = stmts,
    };
}

fn lowerAsyncBody(
    self: *LowerCtx,
    fid: u32,
    name: []const u8,
    ret: types.ReturnKind,
    body: ast.Block,
    parent: *FnBuild,
) LowerError!ir.Function {
    var fb = FnBuild{
        .id = fid,
        .name = name,
        .line = self.lineOf(body.span),
        .end_line = self.endLineOf(body.span),
        .param_count = 0,
        .ret = ret,
        .is_top_level = false,
        .is_async = true,
        .uses_module = true,
        .parent = parent,
    };
    try fb.pushScope(self.arena, false);
    const prev_fn = self.cur_fn;
    self.cur_fn = &fb;
    defer self.cur_fn = prev_fn;

    var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    for (body.stmts) |s| try self.lowerStmt(s, &stmts);
    if (body.tail) |tail| {
        const expected: ?TypeId = switch (ret) {
            .single => |t| t,
            else => null,
        };
        const te = try self.lowerExpr(tail, expected);
        switch (ret) {
            .void_ret => try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } }),
            .single => |rt| {
                if (!self.types.canAssign(rt, te.ty)) return self.fail(tail.span, "async function return type mismatch");
                try self.emitScopeDefers(0, &stmts);
                try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .return_one = te } });
            },
            .fallible => |maybe_t| {
                if (maybe_t) |rt| {
                    if (!self.types.canAssign(rt, te.ty)) return self.fail(tail.span, "async function return type mismatch");
                    const none_e = try self.makeExpr(te.line, types.ty_none_lit, .none_lit);
                    try self.emitScopeDefers(0, &stmts);
                    try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .return_pair = .{ .first = te, .second = none_e } } });
                } else {
                    try self.emitScopeDefers(0, &stmts);
                    try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .return_one = te } });
                }
            },
        }
    } else if (!lower.stmtsAlwaysExit(stmts.items)) {
        try self.emitScopeDefers(0, &stmts);
        if (ret == .void_ret) {
            try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .return_void });
        } else if (ret == .fallible and ret.fallible == null) {
            const none_e = try self.makeExpr(fb.end_line, types.ty_none_lit, .none_lit);
            try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .{ .return_one = none_e } });
        } else {
            return self.fail(body.span, "async function must return a value");
        }
    }
    _ = fb.popScope();

    return .{
        .id = fb.id,
        .name = fb.name,
        .line = fb.line,
        .end_line = fb.end_line,
        .param_count = 0,
        .locals = try fb.locals.toOwnedSlice(self.arena),
        .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
        .uses_module = fb.uses_module,
        .is_top_level = false,
        .ret_is_fallible = ret == .fallible,
        .ret_has_value = switch (ret) {
            .void_ret => false,
            .single => true,
            .fallible => |m| m != null,
        },
        .body = try stmts.toOwnedSlice(self.arena),
    };
}

pub fn checkAwaitReturnKind(self: *LowerCtx, operand: *const ast.Expr) LowerError!?types.ReturnKind {
    if (try self.checkCallReturnKind(operand)) |rk| {
        if (rk == .single) {
            if (self.types.get(rk.single) == .task) return self.types.get(rk.single).task;
        }
    }
    if (self.inferExprTypeQuick(operand)) |ty| {
        if (self.types.get(ty) == .task) return self.types.get(ty).task;
    }
    return null;
}

pub fn lowerAwait(self: *LowerCtx, operand: *ast.Expr, sp: Span, line: u32, ret_count: u8) LowerError!*const ir.Expr {
    const fb = self.cur_fn orelse return self.fail(sp, "'await' is only allowed inside an async function or async test");
    if (!fb.is_async) return self.fail(sp, "'await' is only allowed inside an async function or async test");
    self.uses_async = true;
    fb.uses_module = true;

    const task_e = try self.lowerExpr(operand, null);
    const task_ret = switch (self.types.get(task_e.ty)) {
        .task => |rk| rk,
        else => return self.fail(operand.span, "'await' expects an async Task value"),
    };
    const args = try self.arena.dupe(*const ir.Expr, &.{task_e});
    return switch (task_ret) {
        .void_ret => try self.makeExpr(line, types.ty_void, .{ .async_op = .{ .op = .await_val, .args = args, .ret_count = 1 } }),
        .single => |t| try self.makeExpr(line, t, .{ .async_op = .{ .op = .await_val, .args = args, .ret_count = 1 } }),
        .fallible => |maybe_t| blk: {
            if (ret_count == 2) {
                const vty = maybe_t orelse types.ty_void;
                break :blk try self.makeExpr(line, vty, .{ .async_op = .{ .op = .await_pair, .args = args, .ret_count = 2 } });
            }
            const res_ty = if (maybe_t) |t| try self.types.makeOptional(self.arena, t) else try self.types.makeOptional(self.arena, types.ty_error);
            const op: ir.AsyncOpKind = if (maybe_t != null) .await_pair else .await_val;
            break :blk try self.makeExpr(line, res_ty, .{ .async_op = .{ .op = op, .args = args, .ret_count = 1 } });
        },
    };
}

pub fn lowerDeferCancel(self: *LowerCtx, blk: ast.Block, sp: Span, line: u32, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
    const fb = self.cur_fn orelse return self.fail(sp, "'defer on_cancel' outside function");
    if (!fb.is_async) return self.fail(sp, "'defer on_cancel' is only allowed inside an async function or async test");
    if (fb.in_defer) return self.fail(sp, "nested 'defer' inside a defer block is not allowed");
    self.uses_async = true;
    fb.uses_module = true;

    const cid = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);
    const cname = try std.fmt.allocPrint(self.arena, "$cancel_{d}", .{cid});
    self.functions.items[cid] = try self.lowerFn(cid, cname, &.{}, &.{}, .void_ret, blk, false, fb);

    const clo_ty = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{}, .ret = .void_ret } });
    const clo_e = try self.makeExpr(line, clo_ty, .{ .closure = cid });
    const push_e = try self.makeExpr(line, types.ty_number, .{ .async_op = .{
        .op = .push_cancel,
        .args = try self.arena.dupe(*const ir.Expr, &.{clo_e}),
        .ret_count = 1,
    } });
    const tok_lid = try fb.allocLocal(self.arena, "$ctok", true);
    try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = tok_lid, .value = push_e } } });

    const tok_ref = try self.makeExpr(line, types.ty_number, .{ .local = tok_lid });
    const pop_e = try self.makeExpr(line, types.ty_void, .{ .async_op = .{
        .op = .pop_cancel,
        .args = try self.arena.dupe(*const ir.Expr, &.{tok_ref}),
        .ret_count = 0,
    } });
    try fb.currentScope().cancel_pops.append(self.arena, .{ .line = line, .kind = .{ .expr_stmt = pop_e } });
}

pub fn lowerInvalidation(self: *LowerCtx, receiver: *const ir.Expr, args: []const ast.Arg, sp: Span, line: u32, ret_count: u8) LowerError!?*const ir.Expr {
    if (receiver.kind != .store_get) return null;
    const field = receiver.kind.store_get;
    const store = self.store_map.getPtr(field.store_name) orelse return null;
    const derive = store.findDerive(field.field) orelse return null;
    if (derive.async_spec == null) return null;
    if (self.in_derive) return self.fail(sp, "cannot invalidate a fetch inside a derive");
    if (args.len > 1) return self.fail(sp, "invalidate expects at most one key");
    const values = try self.arena.alloc(*const ir.Expr, args.len);
    if (args.len == 1) {
        values[0] = try self.lowerExpr(args[0].value, types.ty_text);
        if (values[0].ty != types.ty_text) return self.fail(args[0].span, "invalidate key must be Text");
    }
    return try self.makeExpr(line, types.ty_void, .{ .store_action_call = .{
        .store_name = field.store_name,
        .action = try std.fmt.allocPrint(self.arena, "$invalidate:{s}", .{field.field}),
        .args = values,
        .ret_count = ret_count,
    } });
}

pub fn lowerAsyncBuiltin(self: *LowerCtx, name: []const u8, args: []const ast.Arg, sp: Span, line: u32) LowerError!?*const ir.Expr {
    if (std.mem.eql(u8, name, "yield_now")) {
        if (args.len != 0) return self.fail(sp, "yield_now() takes no arguments");
        self.uses_async = true;
        if (self.cur_fn) |fb| fb.uses_module = true;
        const task_ty = try self.types.makeTask(self.arena, .void_ret);
        return try self.makeExpr(line, task_ty, .{ .async_op = .{ .op = .yield_now, .args = &.{}, .ret_count = 1 } });
    }
    if (std.mem.eql(u8, name, "from_callback")) {
        if (args.len != 1) return self.fail(sp, "from_callback(start) expects one function");
        const done = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{types.ty_text}, .ret = .void_ret } });
        const stop = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{}, .ret = .void_ret } });
        const start_ty = try self.types.intern(self.arena, .{ .fn_ty = .{
            .params = try self.arena.dupe(TypeId, &.{done}),
            .ret = .{ .single = stop },
        } });
        const start = try self.lowerExpr(args[0].value, start_ty);
        if (start.ty != start_ty) return self.fail(args[0].span, "from_callback expects fn(fn(Text)) -> fn()");
        self.uses_async = true;
        if (self.cur_fn) |fb| fb.uses_module = true;
        const task_ty = try self.types.makeTask(self.arena, .{ .single = types.ty_text });
        return try self.makeExpr(line, task_ty, .{ .async_op = .{
            .op = .from_callback,
            .args = try self.arena.dupe(*const ir.Expr, &.{start}),
            .ret_count = 1,
        } });
    }
    if (std.mem.eql(u8, name, "sleep_ms")) {
        if (args.len != 1) return self.fail(sp, "sleep_ms(ms) expects 1 Number argument");
        const ms = try self.lowerExpr(args[0].value, types.ty_number);
        if (ms.ty != types.ty_number) return self.fail(args[0].span, "sleep_ms() requires Number");
        self.uses_async = true;
        if (self.cur_fn) |fb| fb.uses_module = true;
        const task_ty = try self.types.makeTask(self.arena, .void_ret);
        return try self.makeExpr(line, task_ty, .{ .async_op = .{
            .op = .sleep_ms,
            .args = try self.arena.dupe(*const ir.Expr, &.{ms}),
            .ret_count = 1,
        } });
    }
    if (std.mem.eql(u8, name, "cancel")) {
        if (args.len != 1) return self.fail(sp, "cancel(task) expects 1 Task argument");
        const t = try self.lowerExpr(args[0].value, null);
        if (self.types.get(t.ty) != .task) return self.fail(args[0].span, "cancel() expects an async Task value");
        self.uses_async = true;
        if (self.cur_fn) |fb| fb.uses_module = true;
        return try self.makeExpr(line, types.ty_void, .{ .async_op = .{
            .op = .cancel_task,
            .args = try self.arena.dupe(*const ir.Expr, &.{t}),
            .ret_count = 0,
        } });
    }
    return null;
}
