const std = @import("std");
const ir = @import("../ir.zig");
const fmt = @import("ljbc_format.zig");
const ljbc_slots = @import("ljbc_slots.zig");
const core = @import("ljbc.zig");

const Op = fmt.Op;
const Proto = fmt.Proto;
const SlotPool = ljbc_slots.SlotPool;
const EmitError = core.EmitError;
const FnEmitter = core.FnEmitter;

pub fn emitExprInto(self: *FnEmitter, e: *const ir.Expr, dst: u8) EmitError!void {
    const line = e.line;
    switch (e.kind) {
        .number => |n| try emitNumber(self, dst, n, line),
        .string => |s| {
            const k = try self.proto.addStrConst(self.a, s);
            _ = try self.proto.emitAd(self.a, .kstr, dst, k, line);
        },
        .bool_lit => |b| {
            _ = try self.proto.emitAd(self.a, .kpri, dst, if (b) fmt.pri_true else fmt.pri_false, line);
        },
        .none_lit => {
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
        },
        .local => |lid| {
            const src = self.local_slots[lid];
            if (src != dst) _ = try self.proto.emitAd(self.a, .mov, dst, src, line);
        },
        .upval => |uv| {
            _ = try self.proto.emitAd(self.a, .uget, dst, @as(u16, @intCast(uv)) + self.uv_offset, line);
        },
        .module_get => |name| {
            const mark = self.slots.mark();
            const mreg = try self.slots.alloc();
            if (self.mod_slot) |ms| {
                _ = try self.proto.emitAd(self.a, .mov, mreg, ms, line);
            } else {
                _ = try self.proto.emitAd(self.a, .uget, mreg, self.mod_uv.?, line);
            }
            const k = try self.proto.addStrConst(self.a, name);
            _ = try self.proto.emitAbc(self.a, .tgets, dst, mreg, @intCast(k), line);
            self.slots.restore(mark);
        },
        .unary => |u| {
            const mark = self.slots.mark();
            const r = try self.slots.alloc();
            try emitExprInto(self, u.operand, r);
            _ = try self.proto.emitAd(self.a, if (u.op == .neg) .unm else .not, dst, r, line);
            self.slots.restore(mark);
        },
        .binary => |b| try emitBinary(self, b.op, b.lhs, b.rhs, dst, line),
        .struct_eq => |se| try emitStructEq(self, se.lhs, se.rhs, se.struct_idx, se.negate, dst, line),
        .enum_eq => |ee| try emitEnumEq(self, ee.lhs, ee.rhs, ee.enum_idx, ee.negate, dst, line),
        .coalesce => |c| {
            try emitExprInto(self, c.lhs, dst);
            _ = try self.proto.emitAd(self.a, .isnep, dst, fmt.pri_nil, line);
            const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            try emitExprInto(self, c.rhs, dst);
            self.proto.patchJumpHere(jmp_done);
        },
        .try_expr => |te| {
            const mark = self.slots.mark();
            const ret_c: u8 = switch (te.call.kind) {
                .call => |c| c.ret_count,
                .extern_call => |ec| ec.ret_count,
                .extern_method_call => |em| em.ret_count,
                .store_action_call => |sc| sc.ret_count,
                else => 2,
            };
            const base = try emitCallExpr(self, te.call, ret_c, line);
            const err_slot = if (ret_c == 2) base + 1 else base;
            _ = try self.proto.emitAd(self.a, .iseqp, err_slot, fmt.pri_nil, line);
            const jmp_ok = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            // Error path: save error, run defers in LIFO order, then early return!
            const saved_err = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .mov, saved_err, err_slot, line);
            for (te.defers) |ds| try self.emitStmt(ds);
            try self.emitCloseAllUpvals(line);
            if (te.ret_has_value) {
                const rbase = try self.slots.allocN(2);
                _ = try self.proto.emitAd(self.a, .kpri, rbase, fmt.pri_nil, line);
                _ = try self.proto.emitAd(self.a, .mov, rbase + 1, saved_err, line);
                _ = try self.proto.emitAd(self.a, .ret, rbase, 3, line);
            } else {
                _ = try self.proto.emitAd(self.a, .ret1, saved_err, 2, line);
            }

            self.proto.patchJumpHere(jmp_ok);
            if (ret_c == 2) {
                _ = try self.proto.emitAd(self.a, .mov, dst, base, line);
            } else {
                _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
            }
            self.slots.restore(mark);
        },
        .try_catch => |tc| {
            const mark = self.slots.mark();
            const cb = try self.slots.allocCallFrame(1, 2);
            const pk = try self.proto.addStrConst(self.a, "pcall");
            _ = try self.proto.emitAd(self.a, .gget, cb, pk, line);
            const thunk_fn = &self.mod.functions[tc.thunk_func_id];
            const child = try core.compileFunction(self.a, self.mod, thunk_fn, self);
            const pidx = try self.proto.addChildConst(self.a, child);
            _ = try self.proto.emitAd(self.a, .fnew, cb + SlotPool.fr2_call_header, pidx, line);
            _ = try self.proto.emitAbc(self.a, .call, cb, 3, 2, line);
            _ = try self.proto.emitAd(self.a, .isf, 0, cb, line);
            const jmp_catch = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, cb + 1, line);
            const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            self.proto.patchJumpHere(jmp_catch);
            if (tc.err_local) |el| {
                const raw_err = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .mov, raw_err, cb + 1, line);
                const tcb = try self.slots.allocCallFrame(1, 1);
                const tk = try self.proto.addStrConst(self.a, "tostring");
                _ = try self.proto.emitAd(self.a, .gget, tcb, tk, line);
                _ = try self.proto.emitAd(self.a, .mov, tcb + SlotPool.fr2_call_header, raw_err, line);
                _ = try self.proto.emitAbc(self.a, .call, tcb, 2, 2, line);
                const tbl = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, 1), line);
                const mk = try self.proto.addStrConst(self.a, "message");
                _ = try self.proto.emitAbc(self.a, .tsets, tcb, tbl, @intCast(mk), line);
                _ = try self.proto.emitAd(self.a, .mov, self.local_slots[el], tbl, line);
            }
            self.slots.restore(mark);
            for (tc.catch_stmts) |cs| try self.emitStmt(cs);
            if (self.mod.types[tc.catch_val.ty] != .never) {
                try emitExprInto(self, tc.catch_val, dst);
            }
            self.proto.patchJumpHere(jmp_done);
        },
        .call, .extern_call, .extern_method_call, .store_action_call => {
            const mark = self.slots.mark();
            const base = try emitCallExpr(self, e, 1, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, base, line);
            self.slots.restore(mark);
        },
        .store_get => |sg| {
            const mark = self.slots.mark();
            const st_r = try self.slots.alloc();
            try emitGetModuleField(self, sg.store_name, st_r, line);
            const fk = try self.proto.addStrConst(self.a, sg.field);
            _ = try self.proto.emitAbc(self.a, .tgets, dst, st_r, @intCast(fk), line);
            self.slots.restore(mark);
        },
        .editor_read => |ek| {
            const mark = self.slots.mark();
            const cb = try self.slots.allocCallFrame(1, 1);
            const rt_r = try self.slots.alloc();
            try emitGetModuleField(self, "__rt", rt_r, line);
            const fk = try self.proto.addStrConst(self.a, "editor_read");
            _ = try self.proto.emitAbc(self.a, .tgets, cb, rt_r, @intCast(fk), line);
            const kk = try self.proto.addStrConst(self.a, @tagName(ek));
            _ = try self.proto.emitAd(self.a, .kstr, cb + 2, kk, line);
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, 2, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
            self.slots.restore(mark);
        },
        .editor_action => |ea| {
            const mark = self.slots.mark();
            const cb = try self.slots.allocCallFrame(@intCast(ea.args.len + 1), 1);
            const rt_r = try self.slots.alloc();
            try emitGetModuleField(self, "__rt", rt_r, line);
            const fk = try self.proto.addStrConst(self.a, "editor_action");
            _ = try self.proto.emitAbc(self.a, .tgets, cb, rt_r, @intCast(fk), line);
            const kk = try self.proto.addStrConst(self.a, @tagName(ea.kind));
            _ = try self.proto.emitAd(self.a, .kstr, cb + 2, kk, line);
            for (ea.args, 0..) |arg, i| {
                try emitExprInto(self, arg, cb + 3 + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, @intCast(ea.args.len + 2), line);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
            self.slots.restore(mark);
        },
        .async_op => |ao| {
            const mark = self.slots.mark();
            const cb = try emitCallExpr(self, e, if (ao.ret_count == 0) 0 else 1, line);
            if (ao.ret_count == 0) {
                _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
            } else {
                _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
            }
            self.slots.restore(mark);
        },
        .view_call => |vc| {
            const mark = self.slots.mark();
            const cb = try self.slots.allocCallFrame(2, 1);
            const vw_r = try self.slots.alloc();
            try emitGetModuleField(self, vc.view_name, vw_r, line);
            const rk = try self.proto.addStrConst(self.a, "render");
            _ = try self.proto.emitAbc(self.a, .tgets, cb, vw_r, @intCast(rk), line);
            _ = try self.proto.emitAd(self.a, .kpri, cb + 2, fmt.pri_nil, line);
            _ = try self.proto.emitAd(self.a, .tnew, cb + 3, fmt.tnewSize(0, @intCast(vc.props.len)), line);
            for (vc.props) |p| {
                const pm = self.slots.mark();
                const vr = try self.slots.alloc();
                try emitExprInto(self, p.value, vr);
                _ = try self.proto.emitAbc(self.a, .tsets, vr, cb + 3, @intCast(try self.proto.addStrConst(self.a, p.name)), line);
                self.slots.restore(pm);
            }
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, 3, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
            self.slots.restore(mark);
        },
        .builtin_call => |bc| try emitBuiltin(self, bc.builtin, bc.args, dst, line),
        .field_get => |fg| {
            const mark = self.slots.mark();
            const obj = try self.slots.alloc();
            try emitExprInto(self, fg.object, obj);
            const k = try self.proto.addStrConst(self.a, fg.field);
            _ = try self.proto.emitAbc(self.a, .tgets, dst, obj, @intCast(k), line);
            self.slots.restore(mark);
        },
        .list_get_checked => |lg| {
            const mark = self.slots.mark();
            const lst = try self.slots.alloc();
            try emitExprInto(self, lg.list, lst);
            const idx = try self.slots.alloc();
            try emitExprInto(self, lg.index, idx);
            try emitBoundsCheck(self, lst, idx, line);
            const one = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
            const lua_idx = try self.slots.alloc();
            _ = try self.proto.emitAbc(self.a, .addvv, lua_idx, idx, one, line);
            _ = try self.proto.emitAbc(self.a, .tgetv, dst, lst, lua_idx, line);
            self.slots.restore(mark);
        },
        .list_get_opt => |lg| {
            const mark = self.slots.mark();
            const lst = try self.slots.alloc();
            try emitExprInto(self, lg.list, lst);
            const idx = try self.slots.alloc();
            try emitExprInto(self, lg.index, idx);
            const zero = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, zero, 0, line);
            const one = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
            const n = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .len, n, lst, line);

            _ = try self.proto.emitAd(self.a, .iseqv, idx, idx, line);
            const jmp_not_nan = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            const jmp_oob_nan = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            self.proto.patchJumpHere(jmp_not_nan);

            _ = try self.proto.emitAd(self.a, .islt, idx, zero, line);
            const jmp_oob1 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            _ = try self.proto.emitAd(self.a, .isge, idx, n, line);
            const jmp_oob2 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            const rem = try self.slots.alloc();
            _ = try self.proto.emitAbc(self.a, .modvv, rem, idx, one, line);
            _ = try self.proto.emitAd(self.a, .isnev, rem, zero, line);
            const jmp_oob3 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            const lua_idx = try self.slots.alloc();
            _ = try self.proto.emitAbc(self.a, .addvv, lua_idx, idx, one, line);
            _ = try self.proto.emitAbc(self.a, .tgetv, dst, lst, lua_idx, line);
            const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            self.proto.patchJumpHere(jmp_oob_nan);
            self.proto.patchJumpHere(jmp_oob1);
            self.proto.patchJumpHere(jmp_oob2);
            self.proto.patchJumpHere(jmp_oob3);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
            self.proto.patchJumpHere(jmp_done);
            self.slots.restore(mark);
        },
        .list_len => |lst_e| {
            const mark = self.slots.mark();
            const lst = try self.slots.alloc();
            try emitExprInto(self, lst_e, lst);
            _ = try self.proto.emitAd(self.a, .len, dst, lst, line);
            self.slots.restore(mark);
        },
        .map_get => |mg| {
            const mark = self.slots.mark();
            const mp = try self.slots.alloc();
            try emitExprInto(self, mg.map, mp);
            const k = try self.slots.alloc();
            try emitExprInto(self, mg.key, k);
            _ = try self.proto.emitAbc(self.a, .tgetv, dst, mp, k, line);
            self.slots.restore(mark);
        },
        .list_lit => |items| {
            const mark = self.slots.mark();
            const tbl = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(@intCast(items.len), 0), line);
            for (items, 0..) |it, i| {
                const imark = self.slots.mark();
                const v = try self.slots.alloc();
                try emitExprInto(self, it, v);
                if (i + 1 <= 255) {
                    _ = try self.proto.emitAbc(self.a, .tsetb, v, tbl, @intCast(i + 1), line);
                } else {
                    const k = try self.slots.alloc();
                    try emitNumber(self, k, @floatFromInt(i + 1), line);
                    _ = try self.proto.emitAbc(self.a, .tsetv, v, tbl, k, line);
                }
                self.slots.restore(imark);
            }
            _ = try self.proto.emitAd(self.a, .mov, dst, tbl, line);
            self.slots.restore(mark);
        },
        .map_lit => |ml| {
            const mark = self.slots.mark();
            const tbl = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, @intCast(ml.keys.len)), line);
            for (ml.keys, ml.vals) |ke, ve| {
                const emark = self.slots.mark();
                const kr = try self.slots.alloc();
                try emitExprInto(self, ke, kr);
                if (ml.key_is_number) try emitNanGuard(self, kr, line);
                const vr = try self.slots.alloc();
                try emitExprInto(self, ve, vr);
                _ = try self.proto.emitAbc(self.a, .tsetv, vr, tbl, kr, line);
                self.slots.restore(emark);
            }
            _ = try self.proto.emitAd(self.a, .mov, dst, tbl, line);
            self.slots.restore(mark);
        },
        .struct_lit => |fields| {
            const mark = self.slots.mark();
            const tbl = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, @intCast(fields.len)), line);
            for (fields) |f| {
                const fmark = self.slots.mark();
                const vr = try self.slots.alloc();
                try emitExprInto(self, f.value, vr);
                const k = try self.proto.addStrConst(self.a, f.name);
                _ = try self.proto.emitAbc(self.a, .tsets, vr, tbl, @intCast(k), line);
                self.slots.restore(fmark);
            }
            _ = try self.proto.emitAd(self.a, .mov, dst, tbl, line);
            self.slots.restore(mark);
        },
        .tagged_variant => |tv| {
            const mark = self.slots.mark();
            const tbl = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, @intCast(tv.fields.len + 1)), line);
            const tr = try self.slots.alloc();
            try emitNumber(self, tr, @floatFromInt(tv.tag), line);
            const tk = try self.proto.addStrConst(self.a, "_tag");
            _ = try self.proto.emitAbc(self.a, .tsets, tr, tbl, @intCast(tk), line);
            for (tv.fields) |f| {
                const fmark = self.slots.mark();
                const vr = try self.slots.alloc();
                try emitExprInto(self, f.value, vr);
                const k = try self.proto.addStrConst(self.a, f.name);
                _ = try self.proto.emitAbc(self.a, .tsets, vr, tbl, @intCast(k), line);
                self.slots.restore(fmark);
            }
            _ = try self.proto.emitAd(self.a, .mov, dst, tbl, line);
            self.slots.restore(mark);
        },
        .tagged_is => |ti| {
            const mark = self.slots.mark();
            const v = try self.slots.alloc();
            try emitExprInto(self, ti.value, v);
            const cbase = try self.slots.allocCallFrame(1, 1);
            const type_k = try self.proto.addStrConst(self.a, "type");
            _ = try self.proto.emitAd(self.a, .gget, cbase, type_k, line);
            _ = try self.proto.emitAd(self.a, .mov, cbase + 2, v, line);
            _ = try self.proto.emitAbc(self.a, .call, cbase, 2, 2, line);
            const tab_k = try self.proto.addStrConst(self.a, "table");
            _ = try self.proto.emitAd(self.a, .isnes, cbase, tab_k, line);
            const jmp_false1 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            const tag_r = try self.slots.alloc();
            const tk = try self.proto.addStrConst(self.a, "_tag");
            _ = try self.proto.emitAbc(self.a, .tgets, tag_r, v, @intCast(tk), line);
            const nk = try self.proto.addNumConst(self.a, @floatFromInt(ti.tag));
            _ = try self.proto.emitAd(self.a, .isnen, tag_r, nk, line);
            const jmp_false2 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_true, line);
            const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            self.proto.patchJumpHere(jmp_false1);
            self.proto.patchJumpHere(jmp_false2);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_false, line);
            self.proto.patchJumpHere(jmp_done);
            self.slots.restore(mark);
        },
        .closure => |fid| {
            const f = &self.mod.functions[fid];
            const child = try core.compileFunction(self.a, self.mod, f, self);
            const pidx = try self.proto.addChildConst(self.a, child);
            _ = try self.proto.emitAd(self.a, .fnew, dst, pidx, line);
        },
        .block_expr => |be| {
            for (be.stmts) |bs| try self.emitStmt(bs);
            try emitExprInto(self, be.result, dst);
        },
        .if_expr => |ie| {
            const jmp_else = try emitJumpIfFalse(self, ie.cond, line);

            for (ie.then_stmts) |ts| try self.emitStmt(ts);
            try emitExprInto(self, ie.then_val, dst);
            const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

            self.proto.patchJumpHere(jmp_else);
            for (ie.else_stmts) |es| try self.emitStmt(es);
            try emitExprInto(self, ie.else_val, dst);
            self.proto.patchJumpHere(jmp_end);
        },
        .match_expr => |me| {
            const scr_slot = self.local_slots[me.scrutinee_local];
            try emitExprInto(self, me.scrutinee, scr_slot);

            var end_jumps: std.ArrayListUnmanaged(u32) = .empty;
            for (me.arms, 0..) |arm, ai| {
                const jmp_next = if (arm.cond) |c| try emitJumpIfFalse(self, c, line) else null;
                for (arm.binds) |bs| try self.emitStmt(bs);
                const jmp_guard = if (arm.guard) |g| try emitJumpIfFalse(self, g, line) else null;
                try emitExprInto(self, arm.body, dst);
                if (ai + 1 < me.arms.len) {
                    try end_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
                }
                if (jmp_next) |jn| self.proto.patchJumpHere(jn);
                if (jmp_guard) |jg| self.proto.patchJumpHere(jg);
            }
            for (end_jumps.items) |ej| self.proto.patchJumpHere(ej);
        },
    }
}

pub fn emitNumber(self: *FnEmitter, dst: u8, n: f64, line: u32) EmitError!void {
    const bits: u64 = @bitCast(n);
    if (bits != 0x8000_0000_0000_0000 and n >= -32768.0 and n <= 32767.0) {
        const iv: i16 = @intFromFloat(n);
        if (@as(f64, @floatFromInt(iv)) == n) {
            _ = try self.proto.emitAd(self.a, .kshort, dst, @bitCast(iv), line);
            return;
        }
    }
    const k = try self.proto.addNumConst(self.a, n);
    _ = try self.proto.emitAd(self.a, .knum, dst, k, line);
}

fn comparisonOpcode(op: ir.BinaryOp) ?Op {
    return switch (op) {
        .eq => .iseqv,
        .ne => .isnev,
        .lt, .gt => .islt,
        .le, .ge => .isle,
        else => null,
    };
}

fn emitComparison(self: *FnEmitter, op: ir.BinaryOp, opcode: Op, lhs: u8, rhs: u8, line: u32) EmitError!void {
    // ISGE and ISGT negate ISLT and ISLE, including unordered operands.
    // Reverse registers for > and >= only after both expressions have run.
    const reverse = op == .gt or op == .ge;
    _ = try self.proto.emitAd(self.a, opcode, if (reverse) rhs else lhs, if (reverse) lhs else rhs, line);
}

fn emitLiteralArithmetic(self: *FnEmitter, op: ir.BinaryOp, lhs: *const ir.Expr, rhs: *const ir.Expr, dst: u8, line: u32) EmitError!bool {
    const left = lhs.kind == .number;
    if (!left and rhs.kind != .number) return false;
    const opcode: Op = switch (op) {
        .add => if (left) .addnv else .addvn,
        .sub => if (left) .subnv else .subvn,
        .mul => if (left) .mulnv else .mulvn,
        .div => if (left) .divnv else .divvn,
        .mod => if (left) .modnv else .modvn,
        else => return false,
    };
    const number = if (left) lhs.kind.number else rhs.kind.number;
    const k = if (self.proto.knum.items.len <= 255)
        try self.proto.addNumConst(self.a, number)
    else blk: {
        for (self.proto.knum.items[0..256], 0..) |entry, i| {
            if (@as(u64, @bitCast(entry)) == @as(u64, @bitCast(number))) break :blk i;
        }
        return false;
    };

    const operand = if (left) rhs else lhs;
    const mark = self.slots.mark();
    defer self.slots.restore(mark);
    const reg = if (operand.kind == .local) self.local_slots[operand.kind.local] else blk: {
        const tmp = try self.slots.alloc();
        try emitExprInto(self, operand, tmp);
        break :blk tmp;
    };
    _ = try self.proto.emitAbc(self.a, opcode, dst, reg, @intCast(k), line);
    return true;
}

pub fn emitJumpIfFalse(self: *FnEmitter, cond: *const ir.Expr, line: u32) EmitError!u32 {
    const mark = self.slots.mark();
    defer self.slots.restore(mark);
    if (cond.kind == .binary) {
        const b = cond.kind.binary;
        if (comparisonOpcode(b.op)) |op| {
            const lhs = try self.slots.alloc();
            try emitExprInto(self, b.lhs, lhs);
            const rhs = try self.slots.alloc();
            try emitExprInto(self, b.rhs, rhs);
            const inverse: Op = switch (op) {
                .iseqv => .isnev,
                .isnev => .iseqv,
                .islt => .isge,
                .isle => .isgt,
                else => unreachable,
            };
            try emitComparison(self, b.op, inverse, lhs, rhs, cond.line);
            return self.proto.emitAj(self.a, .jmp, mark, 0, line);
        }
    }
    const value = try self.slots.alloc();
    try emitExprInto(self, cond, value);
    _ = try self.proto.emitAd(self.a, .isf, 0, value, line);
    return self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
}

pub fn emitBinary(self: *FnEmitter, op: ir.BinaryOp, lhs: *const ir.Expr, rhs: *const ir.Expr, dst: u8, line: u32) EmitError!void {
    switch (op) {
        .and_op => {
            try emitExprInto(self, lhs, dst);
            _ = try self.proto.emitAd(self.a, .isf, 0, dst, line);
            const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            try emitExprInto(self, rhs, dst);
            self.proto.patchJumpHere(jmp_end);
            return;
        },
        .or_op => {
            try emitExprInto(self, lhs, dst);
            _ = try self.proto.emitAd(self.a, .ist, 0, dst, line);
            const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
            try emitExprInto(self, rhs, dst);
            self.proto.patchJumpHere(jmp_end);
            return;
        },
        else => {},
    }

    const mark = self.slots.mark();
    if (try emitLiteralArithmetic(self, op, lhs, rhs, dst, line)) return;
    const lr = try self.slots.alloc();
    try emitExprInto(self, lhs, lr);
    const rr = try self.slots.alloc();
    try emitExprInto(self, rhs, rr);

    switch (op) {
        .add => _ = try self.proto.emitAbc(self.a, .addvv, dst, lr, rr, line),
        .sub => _ = try self.proto.emitAbc(self.a, .subvv, dst, lr, rr, line),
        .mul => _ = try self.proto.emitAbc(self.a, .mulvv, dst, lr, rr, line),
        .div => _ = try self.proto.emitAbc(self.a, .divvv, dst, lr, rr, line),
        .mod => _ = try self.proto.emitAbc(self.a, .modvv, dst, lr, rr, line),
        .eq, .ne, .lt, .le, .gt, .ge => {
            try emitComparison(self, op, comparisonOpcode(op).?, lr, rr, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 2, line);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_false, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 1, line);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_true, line);
        },
        .and_op, .or_op => unreachable,
    }
    self.slots.restore(mark);
}

pub fn emitStructEq(self: *FnEmitter, lhs: *const ir.Expr, rhs: *const ir.Expr, struct_idx: u32, negate: bool, dst: u8, line: u32) EmitError!void {
    const sdef = &self.mod.structs[struct_idx];
    const mark = self.slots.mark();
    const lr = try self.slots.alloc();
    try emitExprInto(self, lhs, lr);
    const rr = try self.slots.alloc();
    try emitExprInto(self, rhs, rr);

    var fail_jumps: std.ArrayListUnmanaged(u32) = .empty;
    for (sdef.fields) |f| {
        const fmark = self.slots.mark();
        const lf = try self.slots.alloc();
        const rf = try self.slots.alloc();
        const k = try self.proto.addStrConst(self.a, f.name);
        _ = try self.proto.emitAbc(self.a, .tgets, lf, lr, @intCast(k), line);
        _ = try self.proto.emitAbc(self.a, .tgets, rf, rr, @intCast(k), line);
        _ = try self.proto.emitAd(self.a, .isnev, lf, rf, line);
        try fail_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
        self.slots.restore(fmark);
    }

    _ = try self.proto.emitAd(self.a, .kpri, dst, if (negate) fmt.pri_false else fmt.pri_true, line);
    const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    for (fail_jumps.items) |fj| self.proto.patchJumpHere(fj);
    _ = try self.proto.emitAd(self.a, .kpri, dst, if (negate) fmt.pri_true else fmt.pri_false, line);
    self.proto.patchJumpHere(jmp_done);
    self.slots.restore(mark);
}

pub fn emitEnumEq(self: *FnEmitter, lhs: *const ir.Expr, rhs: *const ir.Expr, enum_idx: u32, negate: bool, dst: u8, line: u32) EmitError!void {
    const edef = &self.mod.enums[enum_idx];
    const mark = self.slots.mark();
    const lr = try self.slots.alloc();
    try emitExprInto(self, lhs, lr);
    const rr = try self.slots.alloc();
    try emitExprInto(self, rhs, rr);

    // Fast path: identical reference or equal bare integer tags
    _ = try self.proto.emitAd(self.a, .iseqv, lr, rr, line);
    const jmp_eq = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

    // Check both are tables
    var fail_jumps: std.ArrayListUnmanaged(u32) = .empty;
    for ([_]u8{ lr, rr }) |reg| {
        const cmark = self.slots.mark();
        const cb = try self.slots.allocCallFrame(1, 1);
        const tk = try self.proto.addStrConst(self.a, "type");
        _ = try self.proto.emitAd(self.a, .gget, cb, tk, line);
        _ = try self.proto.emitAd(self.a, .mov, cb + 2, reg, line);
        _ = try self.proto.emitAbc(self.a, .call, cb, 2, 2, line);
        const tabk = try self.proto.addStrConst(self.a, "table");
        _ = try self.proto.emitAd(self.a, .isnes, cb, tabk, line);
        try fail_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
        self.slots.restore(cmark);
    }

    // Compare `_tag`
    const lt = try self.slots.alloc();
    const rt = try self.slots.alloc();
    const tag_k = try self.proto.addStrConst(self.a, "_tag");
    _ = try self.proto.emitAbc(self.a, .tgets, lt, lr, @intCast(tag_k), line);
    _ = try self.proto.emitAbc(self.a, .tgets, rt, rr, @intCast(tag_k), line);
    _ = try self.proto.emitAd(self.a, .isnev, lt, rt, line);
    try fail_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));

    // Compare payload fields of the matching variant
    var eq_jumps: std.ArrayListUnmanaged(u32) = .empty;
    try eq_jumps.append(self.a, jmp_eq);
    for (edef.variants) |v| {
        if (v.fields.len == 0) continue;
        const nk = try self.proto.addNumConst(self.a, @floatFromInt(v.tag));
        _ = try self.proto.emitAd(self.a, .isnen, lt, nk, line);
        const skip_v = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
        for (v.fields) |vf| {
            const fmark = self.slots.mark();
            const lf = try self.slots.alloc();
            const rf = try self.slots.alloc();
            const fk = try self.proto.addStrConst(self.a, vf.name);
            _ = try self.proto.emitAbc(self.a, .tgets, lf, lr, @intCast(fk), line);
            _ = try self.proto.emitAbc(self.a, .tgets, rf, rr, @intCast(fk), line);
            _ = try self.proto.emitAd(self.a, .isnev, lf, rf, line);
            try fail_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
            self.slots.restore(fmark);
        }
        try eq_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
        self.proto.patchJumpHere(skip_v);
    }

    for (eq_jumps.items) |ej| self.proto.patchJumpHere(ej);
    _ = try self.proto.emitAd(self.a, .kpri, dst, if (negate) fmt.pri_false else fmt.pri_true, line);
    const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    for (fail_jumps.items) |fj| self.proto.patchJumpHere(fj);
    _ = try self.proto.emitAd(self.a, .kpri, dst, if (negate) fmt.pri_true else fmt.pri_false, line);
    self.proto.patchJumpHere(jmp_done);
    self.slots.restore(mark);
}

pub fn emitBoundsCheck(self: *FnEmitter, lst: u8, idx: u8, line: u32) EmitError!void {
    const mark = self.slots.mark();
    const zero = try self.slots.alloc();
    _ = try self.proto.emitAd(self.a, .kshort, zero, 0, line);
    const one = try self.slots.alloc();
    _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
    const n = try self.slots.alloc();
    _ = try self.proto.emitAd(self.a, .len, n, lst, line);

    _ = try self.proto.emitAd(self.a, .iseqv, idx, idx, line);
    const not_nan = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    const oob_nan = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    self.proto.patchJumpHere(not_nan);

    _ = try self.proto.emitAd(self.a, .islt, idx, zero, line);
    const oob1 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    _ = try self.proto.emitAd(self.a, .isge, idx, n, line);
    const oob2 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

    const rem = try self.slots.alloc();
    _ = try self.proto.emitAbc(self.a, .modvv, rem, idx, one, line);
    _ = try self.proto.emitAd(self.a, .isnev, rem, zero, line);
    const oob3 = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    const ok = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

    self.proto.patchJumpHere(oob_nan);
    self.proto.patchJumpHere(oob1);
    self.proto.patchJumpHere(oob2);
    self.proto.patchJumpHere(oob3);
    const msg = try std.fmt.allocPrint(self.a, "list index out of bounds at {s}:{d}", .{ self.mod.filename, line });
    try emitThrowError(self, msg, line);
    self.proto.patchJumpHere(ok);
    self.slots.restore(mark);
}

pub fn emitNanGuard(self: *FnEmitter, key: u8, line: u32) EmitError!void {
    // NaN ~= NaN in IEEE-754
    _ = try self.proto.emitAd(self.a, .iseqv, key, key, line);
    const ok = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
    const msg = try std.fmt.allocPrint(self.a, "NaN Map key at {s}:{d}", .{ self.mod.filename, line });
    try emitThrowError(self, msg, line);
    self.proto.patchJumpHere(ok);
}

pub fn emitThrowError(self: *FnEmitter, msg: []const u8, line: u32) EmitError!void {
    const mark = self.slots.mark();
    const cb = try self.slots.allocCallFrame(1, 0);
    const ek = try self.proto.addStrConst(self.a, "error");
    const mk = try self.proto.addStrConst(self.a, msg);
    _ = try self.proto.emitAd(self.a, .gget, cb, ek, line);
    _ = try self.proto.emitAd(self.a, .kstr, cb + 2, mk, line);
    _ = try self.proto.emitAbc(self.a, .call, cb, 1, 2, line);
    self.slots.restore(mark);
}

pub fn emitBuiltin(self: *FnEmitter, bk: ir.BuiltinKind, args: []const *const ir.Expr, dst: u8, line: u32) EmitError!void {
    const mark = self.slots.mark();
    defer self.slots.restore(mark);

    switch (bk) {
        .concat => {
            const base = try self.slots.allocN(@intCast(args.len));
            for (args, 0..) |arg, i| try emitExprInto(self, arg, base + @as(u8, @intCast(i)));
            _ = try self.proto.emitAbc(self.a, .cat, dst, base, base + @as(u8, @intCast(args.len - 1)), line);
        },
        .byte_len, .len => {
            const r = try self.slots.alloc();
            try emitExprInto(self, args[0], r);
            _ = try self.proto.emitAd(self.a, .len, dst, r, line);
        },
        .make_error => {
            const tbl = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, 1), line);
            const mr = try self.slots.alloc();
            try emitExprInto(self, args[0], mr);
            const mk = try self.proto.addStrConst(self.a, "message");
            _ = try self.proto.emitAbc(self.a, .tsets, mr, tbl, @intCast(mk), line);
            _ = try self.proto.emitAd(self.a, .mov, dst, tbl, line);
        },
        .div => {
            const cb = try self.slots.allocCallFrame(1, 1);
            const mt = try self.slots.alloc();
            const mk = try self.proto.addStrConst(self.a, "math");
            const fk = try self.proto.addStrConst(self.a, "floor");
            _ = try self.proto.emitAd(self.a, .gget, mt, mk, line);
            _ = try self.proto.emitAbc(self.a, .tgets, cb, mt, @intCast(fk), line);
            const a0 = try self.slots.alloc();
            const a1 = try self.slots.alloc();
            try emitExprInto(self, args[0], a0);
            try emitExprInto(self, args[1], a1);
            _ = try self.proto.emitAbc(self.a, .divvv, cb + 2, a0, a1, line);
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, 2, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
        },
        .format => try emitLibCall(self, "string", "format", args, dst, line),
        .lower => try emitLibCall(self, "string", "lower", args, dst, line),
        .upper => try emitLibCall(self, "string", "upper", args, dst, line),
        .list_pop => try emitLibCall(self, "table", "remove", args, dst, line),
        .tostring => {
            const cb = try self.slots.allocCallFrame(1, 1);
            const k = try self.proto.addStrConst(self.a, "tostring");
            _ = try self.proto.emitAd(self.a, .gget, cb, k, line);
            try emitExprInto(self, args[0], cb + 2);
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, 2, line);
            _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
        },
        .contains => {
            // string.find(hay, needle, 1, true) ~= nil
            const cb = try self.slots.allocCallFrame(4, 1);
            const st = try self.slots.alloc();
            const sk = try self.proto.addStrConst(self.a, "string");
            const fk = try self.proto.addStrConst(self.a, "find");
            _ = try self.proto.emitAd(self.a, .gget, st, sk, line);
            _ = try self.proto.emitAbc(self.a, .tgets, cb, st, @intCast(fk), line);
            try emitExprInto(self, args[0], cb + 2);
            try emitExprInto(self, args[1], cb + 3);
            _ = try self.proto.emitAd(self.a, .kshort, cb + 4, 1, line);
            _ = try self.proto.emitAd(self.a, .kpri, cb + 5, fmt.pri_true, line);
            _ = try self.proto.emitAbc(self.a, .call, cb, 2, 5, line);
            _ = try self.proto.emitAd(self.a, .isnep, cb, fmt.pri_nil, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 2, line);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_false, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 1, line);
            _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_true, line);
        },
        .list_slice => {
            // 0-based half-open slice [start, end)
            const lst = try self.slots.alloc();
            try emitExprInto(self, args[0], lst);
            const s_r = try self.slots.alloc();
            try emitExprInto(self, args[1], s_r);
            const e_r = try self.slots.alloc();
            try emitExprInto(self, args[2], e_r);

            const out_t = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .tnew, out_t, fmt.tnewSize(4, 0), line);
            const out_i = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, out_i, 1, line);
            const one = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
            const zero = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .kshort, zero, 0, line);
            const len_r = try self.slots.alloc();
            _ = try self.proto.emitAd(self.a, .len, len_r, lst, line);

            // Clamp start >= 0 and end <= #lst
            _ = try self.proto.emitAd(self.a, .isge, s_r, zero, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 1, line);
            _ = try self.proto.emitAd(self.a, .mov, s_r, zero, line);

            _ = try self.proto.emitAd(self.a, .isle, e_r, len_r, line);
            _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 1, line);
            _ = try self.proto.emitAd(self.a, .mov, e_r, len_r, line);

            const base = try self.slots.allocN(4);
            _ = try self.proto.emitAbc(self.a, .addvv, base, s_r, one, line);
            _ = try self.proto.emitAd(self.a, .mov, base + 1, e_r, line);
            _ = try self.proto.emitAd(self.a, .kshort, base + 2, 1, line);

            const fori_pc = try self.proto.emitAj(self.a, .fori, base, 0, line);
            const elem = try self.slots.alloc();
            _ = try self.proto.emitAbc(self.a, .tgetv, elem, lst, base + 3, line);
            _ = try self.proto.emitAbc(self.a, .tsetv, elem, out_t, out_i, line);
            _ = try self.proto.emitAbc(self.a, .addvv, out_i, out_i, one, line);
            self.slots.restore(base + 4);
            const forl_pc = self.proto.curPc();
            _ = try self.proto.emitAj(self.a, .forl, base, @as(i32, @intCast(fori_pc)) - @as(i32, @intCast(forl_pc)), line);
            self.proto.patchJumpHere(fori_pc);

            _ = try self.proto.emitAd(self.a, .mov, dst, out_t, line);
        },
    }
}

pub fn emitGetModuleField(self: *FnEmitter, name: []const u8, dst: u8, line: u32) EmitError!void {
    const mark = self.slots.mark();
    const mreg = try self.slots.alloc();
    if (self.mod_slot) |ms| {
        _ = try self.proto.emitAd(self.a, .mov, mreg, ms, line);
    } else {
        _ = try self.proto.emitAd(self.a, .uget, mreg, self.mod_uv.?, line);
    }
    const k = try self.proto.addStrConst(self.a, name);
    _ = try self.proto.emitAbc(self.a, .tgets, dst, mreg, @intCast(k), line);
    self.slots.restore(mark);
}

pub fn emitCallExpr(self: *FnEmitter, e: *const ir.Expr, ret_c: u8, line: u32) EmitError!u8 {
    switch (e.kind) {
        .call => |c| {
            const base = try self.slots.allocCallFrame(@intCast(c.args.len), ret_c);
            try emitExprInto(self, c.callee, base);
            for (c.args, 0..) |arg, i| {
                try emitExprInto(self, arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(c.args.len + 1), line);
            return base;
        },
        .store_action_call => |sc| {
            const base = try self.slots.allocCallFrame(@intCast(sc.args.len), ret_c);
            const st_r = try self.slots.alloc();
            try emitGetModuleField(self, sc.store_name, st_r, line);
            const ak = try self.proto.addStrConst(self.a, sc.action);
            _ = try self.proto.emitAbc(self.a, .tgets, base, st_r, @intCast(ak), line);
            for (sc.args, 0..) |arg, i| {
                try emitExprInto(self, arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(sc.args.len + 1), line);
            return base;
        },
        .extern_call => |ec| {
            if (ec.binding) |index| {
                const base = try self.slots.allocCallFrame(@intCast(ec.args.len), ret_c);
                if (self.mod_slot != null) {
                    _ = try self.proto.emitAd(self.a, .mov, base, index + 1, line);
                } else {
                    _ = try self.proto.emitAd(self.a, .uget, base, try self.captureBinding(index), line);
                }
                for (ec.args, 0..) |arg, i| {
                    try emitExprInto(self, arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
                }
                _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(ec.args.len + 1), line);
                return base;
            }
            // _M.__rt.extern_call(id, fn_idx, check, loc, args...)
            const base = try self.slots.allocCallFrame(@intCast(ec.args.len + 4), ret_c);
            const rt_r = try self.slots.alloc();
            try emitGetModuleField(self, "__rt", rt_r, line);
            const fk = try self.proto.addStrConst(self.a, if (ec.is_async) "async_call" else "extern_call");
            _ = try self.proto.emitAbc(self.a, .tgets, base, rt_r, @intCast(fk), line);
            _ = try self.proto.emitAd(self.a, .kshort, base + 2, @intCast(ec.extern_id), line);
            _ = try self.proto.emitAd(self.a, .kshort, base + 3, @intCast(ec.fn_idx), line);
            if (ec.is_async) {
                try emitGetModuleField(self, "__async", base + 4, line);
            } else {
                _ = try self.proto.emitAd(self.a, .kpri, base + 4, if (ec.check_boundary) fmt.pri_true else fmt.pri_false, line);
            }
            const loc_str = try std.fmt.allocPrint(self.a, "{s}:{d}", .{ self.mod.filename, line });
            const lk = try self.proto.addStrConst(self.a, loc_str);
            _ = try self.proto.emitAd(self.a, .kstr, base + 5, lk, line);
            for (ec.args, 0..) |arg, i| {
                try emitExprInto(self, arg, base + 6 + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(ec.args.len + 5), line);
            return base;
        },
        .extern_method_call => |em| {
            const base = try self.slots.allocCallFrame(@intCast(em.args.len + 1), ret_c);
            const recv_slot = base + SlotPool.fr2_call_header;
            try emitExprInto(self, em.receiver, recv_slot);
            const k = try self.proto.addStrConst(self.a, em.symbol);
            if (k <= 255) {
                _ = try self.proto.emitAbc(self.a, .tgets, base, recv_slot, @intCast(k), line);
            } else {
                const kmark = self.slots.mark();
                const kr = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .kstr, kr, k, line);
                _ = try self.proto.emitAbc(self.a, .tgetv, base, recv_slot, kr, line);
                self.slots.restore(kmark);
            }
            for (em.args, 0..) |arg, i| {
                try emitExprInto(self, arg, recv_slot + 1 + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(em.args.len + 2), line);
            return base;
        },
        .async_op => |ao| {
            const base = try self.slots.allocCallFrame(@intCast(ao.args.len), ret_c);
            const ar = try self.slots.alloc();
            try emitGetModuleField(self, "__async", ar, line);
            const fk = try self.proto.addStrConst(self.a, @tagName(ao.op));
            _ = try self.proto.emitAbc(self.a, .tgets, base, ar, @intCast(fk), line);
            for (ao.args, 0..) |arg, i| {
                try emitExprInto(self, arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
            }
            _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(ao.args.len + 1), line);
            return base;
        },
        else => unreachable,
    }
}

pub fn emitLibCall(self: *FnEmitter, lib: []const u8, func: []const u8, args: []const *const ir.Expr, dst: u8, line: u32) EmitError!void {
    const cb = try self.slots.allocCallFrame(@intCast(args.len), 1);
    const lt = try self.slots.alloc();
    const lk = try self.proto.addStrConst(self.a, lib);
    const fk = try self.proto.addStrConst(self.a, func);
    _ = try self.proto.emitAd(self.a, .gget, lt, lk, line);
    _ = try self.proto.emitAbc(self.a, .tgets, cb, lt, @intCast(fk), line);
    for (args, 0..) |arg, i| {
        try emitExprInto(self, arg, cb + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
    }
    _ = try self.proto.emitAbc(self.a, .call, cb, 2, @intCast(args.len + 1), line);
    _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
}
