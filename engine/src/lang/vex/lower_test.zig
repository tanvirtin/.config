const std = @import("std");
const span = @import("span.zig");
const ast = @import("ast.zig");
const types = @import("types.zig");
const ir = @import("ir.zig");
const lower = @import("lower.zig");
const async_pass = @import("lower_async.zig");

const LowerCtx = lower.LowerCtx;
const LowerError = lower.LowerError;
const Span = span.Span;

pub fn lowerTests(self: *LowerCtx, decls: []const ast.Decl) LowerError![]const ir.TestEntry {
    if (!self.include_tests) return &.{};
    var out: std.ArrayListUnmanaged(ir.TestEntry) = .empty;
    var idx: usize = 0;
    for (decls) |d| {
        if (d.kind != .test_decl) continue;
        const td = d.kind.test_decl;
        const fid = self.next_func_id;
        self.next_func_id += 1;
        const fname = try std.fmt.allocPrint(self.arena, "$test_{d}", .{idx});
        idx += 1;
        try self.functions.resize(self.arena, self.next_func_id);
        const ir_fn = if (td.is_async)
            try async_pass.lowerAsyncTest(self, fid, fname, td.body)
        else
            try self.lowerFn(fid, fname, &.{}, &.{}, .void_ret, td.body, true, null);
        self.functions.items[fid] = ir_fn;
        try out.append(self.arena, .{
            .name = td.name,
            .is_async = td.is_async,
            .line = self.lineOf(d.span),
            .func_id = fid,
        });
    }
    return try out.toOwnedSlice(self.arena);
}

pub fn lowerTestCall(
    self: *LowerCtx,
    name: []const u8,
    args: []const ast.Arg,
    call_span: Span,
    line: u32,
) LowerError!?*const ir.Expr {
    if (std.mem.eql(u8, name, "callsite")) {
        if (args.len != 0) return self.fail(call_span, "callsite() takes no arguments");
        const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, line });
        return try self.makeExpr(line, types.ty_text, .{ .string = loc });
    }

    if (std.mem.eql(u8, name, "eq") or std.mem.eql(u8, name, "ne")) {
        const target = if (std.mem.eql(u8, name, "eq")) "eq_at" else "ne_at";
        if (!self.fn_map.contains(target)) return null;
        if (args.len != 2) return self.failFmt(call_span, "{s}(expected, actual) expects 2 arguments", .{name});
        const a0 = try self.lowerExpr(args[0].value, null);
        const exp1: ?types.TypeId = if (a0.ty == types.ty_none_lit) null else a0.ty;
        const a1 = try self.lowerExpr(args[1].value, exp1);
        if (!self.types.canAssign(a0.ty, a1.ty) and !self.types.canAssign(a1.ty, a0.ty)) {
            return self.failFmt(call_span, "{s}() arguments must have compatible types", .{name});
        }
        const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, line });
        const loc_e = try self.makeExpr(line, types.ty_text, .{ .string = loc });
        const callee = try self.makeExpr(line, types.ty_void, .{ .module_get = target });
        const call_args = try self.arena.dupe(*const ir.Expr, &.{ a0, a1, loc_e });
        if (self.cur_fn) |fb| fb.uses_module = true;
        return try self.makeExpr(line, types.ty_void, .{ .call = .{
            .callee = callee,
            .args = call_args,
            .ret_count = 0,
        } });
    }

    if (std.mem.eql(u8, name, "ok") and self.fn_map.contains("ok_at")) {
        if (args.len < 1 or args.len > 2) return self.fail(call_span, "ok(cond, msg?) expects 1 or 2 arguments");
        const cond = try self.lowerExpr(args[0].value, types.ty_bool);
        if (cond.ty != types.ty_bool) return self.fail(args[0].span, "ok() condition must be Bool");
        const msg_e: *const ir.Expr = if (args.len == 2) blk: {
            const m = try self.lowerExpr(args[1].value, types.ty_text);
            if (m.ty != types.ty_text) return self.fail(args[1].span, "ok() message must be Text");
            break :blk m;
        } else try self.makeExpr(line, types.ty_none_lit, .none_lit);
        const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, line });
        const loc_e = try self.makeExpr(line, types.ty_text, .{ .string = loc });
        const callee = try self.makeExpr(line, types.ty_void, .{ .module_get = "ok_at" });
        const call_args = try self.arena.dupe(*const ir.Expr, &.{ cond, msg_e, loc_e });
        if (self.cur_fn) |fb| fb.uses_module = true;
        return try self.makeExpr(line, types.ty_void, .{ .call = .{
            .callee = callee,
            .args = call_args,
            .ret_count = 0,
        } });
    }

    if (std.mem.eql(u8, name, "err") and self.fn_map.contains("err_at")) {
        if (args.len < 1 or args.len > 2) return self.fail(call_span, "err(e, msg?) expects 1 or 2 arguments");
        const err_val = try self.lowerExpr(args[0].value, null);
        const is_err_ty = err_val.ty == types.ty_error or err_val.ty == types.ty_none_lit or
            (self.types.unwrapOptional(err_val.ty) == types.ty_error);
        if (!is_err_ty) return self.fail(args[0].span, "err() expects Error or Error?");
        const msg_e: *const ir.Expr = if (args.len == 2) blk: {
            const m = try self.lowerExpr(args[1].value, types.ty_text);
            if (m.ty != types.ty_text) return self.fail(args[1].span, "err() message must be Text");
            break :blk m;
        } else try self.makeExpr(line, types.ty_none_lit, .none_lit);
        const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, line });
        const loc_e = try self.makeExpr(line, types.ty_text, .{ .string = loc });
        const callee = try self.makeExpr(line, types.ty_void, .{ .module_get = "err_at" });
        const call_args = try self.arena.dupe(*const ir.Expr, &.{ err_val, msg_e, loc_e });
        if (self.cur_fn) |fb| fb.uses_module = true;
        return try self.makeExpr(line, types.ty_void, .{ .call = .{
            .callee = callee,
            .args = call_args,
            .ret_count = 0,
        } });
    }

    if (std.mem.eql(u8, name, "fail") and self.fn_map.contains("fail_at")) {
        if (args.len != 1) return self.fail(call_span, "fail(msg) expects 1 Text argument");
        const msg = try self.lowerExpr(args[0].value, types.ty_text);
        if (msg.ty != types.ty_text) return self.fail(args[0].span, "fail() message must be Text");
        const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, line });
        const loc_e = try self.makeExpr(line, types.ty_text, .{ .string = loc });
        const callee = try self.makeExpr(line, types.ty_void, .{ .module_get = "fail_at" });
        const call_args = try self.arena.dupe(*const ir.Expr, &.{ msg, loc_e });
        if (self.cur_fn) |fb| fb.uses_module = true;
        return try self.makeExpr(line, types.ty_never, .{ .call = .{
            .callee = callee,
            .args = call_args,
            .ret_count = 0,
        } });
    }

    return null;
}
