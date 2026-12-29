const std = @import("std");
const ir = @import("../ir.zig");
const fmt = @import("ljbc_format.zig");
const ljbc_slots = @import("ljbc_slots.zig");
const runtime = @import("runtime.zig");
const ljbc_host = @import("ljbc_host.zig");
const ljbc_expr = @import("ljbc_expr.zig");

const Op = fmt.Op;
const Proto = fmt.Proto;
const SlotPool = ljbc_slots.SlotPool;

pub const EmitError = error{
    FrameOverflow,
    WriteFailed,
    OutOfMemory,
};

pub const BundleEntry = struct {
    name: []const u8,
    module: *const ir.Module,
};

pub fn emit(allocator: std.mem.Allocator, mod: *const ir.Module, views_mod: ?*const ir.Module, async_mod: ?*const ir.Module) EmitError![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const a = arena.allocator();
    const root = try ljbc_host.compileModuleProto(a, mod, false, views_mod, async_mod);

    const chunkname = try std.fmt.allocPrint(a, "@{s}", .{mod.filename});
    return fmt.serializeDump(allocator, chunkname, root);
}

pub fn emitBundle(allocator: std.mem.Allocator, entries: []const BundleEntry, views_mod: ?*const ir.Module, async_mod: ?*const ir.Module) EmitError![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const a = arena.allocator();
    const bundle_root = try a.create(Proto);
    bundle_root.* = .{};

    var pool = SlotPool{};
    const out_tbl = try pool.alloc();
    _ = try bundle_root.emitAd(a, .tnew, out_tbl, fmt.tnewSize(0, @intCast(entries.len)), 1);

    var views_slot: ?u8 = null;
    if (views_mod) |vm| {
        const vproto = try ljbc_host.compileModuleProto(a, vm, false, null, null);
        const vpidx = try bundle_root.addChildConst(a, vproto);
        const vbase = try pool.allocCallFrame(0, 1);
        _ = try bundle_root.emitAd(a, .fnew, vbase, vpidx, 1);
        _ = try bundle_root.emitAbc(a, .call, vbase, 2, 1, 1);
        pool.restore(vbase + 1);
        views_slot = vbase;
    }

    var async_slot: ?u8 = null;
    if (async_mod) |am| {
        const aproto = try ljbc_host.compileModuleProto(a, am, false, null, null);
        const apidx = try bundle_root.addChildConst(a, aproto);
        const abase = try pool.allocCallFrame(0, 1);
        _ = try bundle_root.emitAd(a, .fnew, abase, apidx, 1);
        _ = try bundle_root.emitAbc(a, .call, abase, 2, 1, 1);
        pool.restore(abase + 1);
        async_slot = abase;
    }

    var linker = ljbc_host.RuntimeLinker{ .a = a, .root = bundle_root, .slots = &pool, .views_mod = views_mod, .views_slot = views_slot };

    const hosts = try pool.alloc();
    _ = try bundle_root.emitAd(a, .tnew, hosts, 0, 1);
    try linker.setString(out_tbl, try bundle_root.addStrConst(a, "__vex_hosts"), hosts);
    var host_count: usize = 0;
    for (entries) |ent| {
        if (views_slot) |vslot| {
            if (std.mem.eql(u8, ent.name, "hosts.nvim.view")) {
                const k = try bundle_root.addStrConst(a, ent.name);
                try linker.setString(out_tbl, k, vslot);
                continue;
            }
        }
        if (async_slot) |aslot| {
            if (std.mem.eql(u8, ent.name, "std.async")) {
                const k = try bundle_root.addStrConst(a, ent.name);
                try linker.setString(out_tbl, k, aslot);
                continue;
            }
        }
        const need_rt = runtime.needsRuntime(ent.module);
        const inject = need_rt or ent.module.uses_async;
        const mod_proto = try ljbc_host.compileModuleProto(a, ent.module, inject, null, null);
        const pidx = try bundle_root.addChildConst(a, mod_proto);
        const mark = pool.mark();
        const cbase = try pool.allocCallFrame(0, 1);
        const k = try bundle_root.addStrConst(a, ent.name);
        _ = try bundle_root.emitAd(a, .fnew, cbase, pidx, 1);
        if (inject) {
            // Pass the initialized module table as the initializer's first FR2 argument.
            const module = try pool.alloc();
            _ = try bundle_root.emitAd(a, .tnew, module, 0, 1);
            if (need_rt) try linker.initialize(ent.module, module);
            if (ent.module.uses_async) {
                try linker.setString(module, try bundle_root.addStrConst(a, "__async"), async_slot.?);
            }
        }
        _ = try bundle_root.emitAbc(a, .call, cbase, 2, if (inject) 2 else 1, 1);
        try linker.setString(out_tbl, k, cbase);
        for (ent.module.views) |view| {
            if (!view.is_exported or view.host_kind == .view) continue;
            host_count += 1;
            const tmp = try pool.alloc();
            defer pool.restore(tmp);
            _ = try bundle_root.emitAd(a, .kstr, tmp, try bundle_root.addStrConst(a, view.name), 1);
            _ = try bundle_root.emitAbc(a, .tgetv, tmp, cbase, tmp, 1);
            const key = try pool.alloc();
            _ = try bundle_root.emitAd(a, .knum, key, try bundle_root.addNumConst(a, @floatFromInt(host_count)), 1);
            _ = try bundle_root.emitAbc(a, .tsetv, tmp, hosts, key, 1);
        }
        pool.restore(mark);
    }

    _ = try bundle_root.emitAd(a, .ret1, out_tbl, 2, 1);
    bundle_root.framesize = pool.frameSize();

    return fmt.serializeDump(allocator, "@vex.bundle.ljbc", bundle_root);
}

pub fn compileFunction(
    a: std.mem.Allocator,
    mod: *const ir.Module,
    f: *const ir.Function,
    parent: ?*FnEmitter,
) EmitError!*Proto {
    const parent_mod_uv = if (parent) |emitter| emitter.mod_uv else null;
    const pt = try a.create(Proto);
    pt.* = .{
        .numparams = f.param_count,
        .firstline = f.line,
        .lastline = f.end_line,
    };

    var uv_offset: u16 = 0;
    var mod_uv: ?u16 = null;
    if (f.uses_module or runtime.needsRuntime(mod)) {
        mod_uv = 0;
        uv_offset = 1;
        if (f.is_top_level) {
            try pt.upvalues.append(a, .{
                .slot = 0,
                .is_local = true,
                .is_immutable = true,
                .name = "_M",
            });
        } else {
            try pt.upvalues.append(a, .{
                .slot = parent_mod_uv orelse 0,
                .is_local = false,
                .is_immutable = true,
                .name = "_M",
            });
        }
    }

    for (f.upvalues) |uv| {
        if (uv.is_local) {
            const pslot = parent.?.local_slots[uv.index];
            try pt.upvalues.append(a, .{
                .slot = pslot,
                .is_local = true,
                .is_immutable = uv.is_immutable,
                .name = uv.name,
            });
        } else {
            const puv_shift: u16 = if (parent_mod_uv != null) 1 else 0;
            try pt.upvalues.append(a, .{
                .slot = @as(u16, @intCast(uv.index)) + puv_shift,
                .is_local = false,
                .is_immutable = uv.is_immutable,
                .name = uv.name,
            });
        }
    }

    // Reserve fixed slots for all IR locals up front (strict LIFO: locals at 0..N-1, temps at N..top).
    var pool = SlotPool{};
    const local_slots = try a.alloc(u8, f.locals.len);
    for (0..f.locals.len) |i| {
        local_slots[i] = try pool.alloc();
    }
    if (f.locals.len > f.param_count) {
        _ = try pt.emitAd(a, .knil, f.param_count, @intCast(f.locals.len - 1), f.line);
    }

    var em = FnEmitter{
        .a = a,
        .mod = mod,
        .proto = pt,
        .slots = pool,
        .local_slots = local_slots,
        .mod_slot = null,
        .mod_uv = mod_uv,
        .uv_offset = uv_offset,
        .parent = parent,
        .has_captured_local = funcCapturesAnyLocal(f),
    };

    for (f.body) |s| {
        try em.emitStmt(s);
    }

    // Ensure every prototype terminates with a RET instruction
    if (pt.code.items.len == 0 or !isRetInstruction(pt.code.items[pt.code.items.len - 1])) {
        try em.emitCloseAllUpvals(f.end_line);
        _ = try pt.emitAd(a, .ret0, 0, 1, f.end_line);
    }

    pt.framesize = em.slots.frameSize();
    return pt;
}

fn funcCapturesAnyLocal(f: *const ir.Function) bool {
    for (f.locals) |loc| {
        if (loc.is_captured) return true;
    }
    return false;
}

fn isRetInstruction(ins: u32) bool {
    const op: u8 = @truncate(ins);
    return op == @backingInt(Op.ret) or op == @backingInt(Op.ret0) or op == @backingInt(Op.ret1);
}

pub const LoopCtx = struct {
    break_jumps: std.ArrayListUnmanaged(u32) = .empty,
    continue_jumps: std.ArrayListUnmanaged(u32) = .empty,
};

pub const FnEmitter = struct {
    a: std.mem.Allocator,
    mod: *const ir.Module,
    proto: *Proto,
    slots: SlotPool,
    local_slots: []const u8,
    mod_slot: ?u8,
    mod_uv: ?u16,
    uv_offset: u16,
    parent: ?*FnEmitter = null,
    captured_bindings: std.AutoHashMapUnmanaged(u8, u16) = .empty,
    has_captured_local: bool = true,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,

    pub fn loadBindingField(self: *FnEmitter, slot: u8, name: []const u8) EmitError!void {
        const key = try self.proto.addStrConst(self.a, name);
        if (key <= 255) {
            _ = try self.proto.emitAbc(self.a, .tgets, slot, slot, @intCast(key), 1);
        } else {
            const tmp = try self.slots.alloc();
            defer self.slots.restore(tmp);
            _ = try self.proto.emitAd(self.a, .kstr, tmp, key, 1);
            _ = try self.proto.emitAbc(self.a, .tgetv, slot, slot, tmp, 1);
        }
    }

    pub fn captureBinding(self: *FnEmitter, index: u8) EmitError!u16 {
        if (self.captured_bindings.get(index)) |existing| return existing;
        if (self.proto.upvalues.items.len >= 60) return error.FrameOverflow;
        const local = self.parent == null or self.parent.?.mod_slot != null;
        const slot = if (local) @as(u16, index) + 1 else try self.parent.?.captureBinding(index);
        const id: u16 = @intCast(self.proto.upvalues.items.len);
        try self.proto.upvalues.append(self.a, .{
            .slot = slot,
            .is_local = local,
            .is_immutable = true,
            .name = self.mod.bindings[index].symbol,
        });
        try self.captured_bindings.put(self.a, index, id);
        return id;
    }

    pub fn emitCloseAllUpvals(self: *FnEmitter, line: u32) EmitError!void {
        if (self.has_captured_local and self.local_slots.len > 0) {
            _ = try self.proto.emitAj(self.a, .uclo, 0, 0, line);
        }
    }

    pub fn emitLoopBody(self: *FnEmitter, body: []const ir.Stmt, close_from_local: ?u32, line: u32) EmitError!void {
        for (body) |stmt| try self.emitStmt(stmt);
        if (close_from_local) |lid| {
            _ = try self.proto.emitAj(self.a, .uclo, self.local_slots[lid], 0, line);
        }
    }

    pub fn emitStmt(self: *FnEmitter, s: ir.Stmt) EmitError!void {
        const line = s.line;
        switch (s.kind) {
            .let_local => |ll| {
                const dst = self.local_slots[ll.local_id];
                try self.emitExprInto(ll.value, dst);
            },
            .let_pair => |lp| {
                const mark = self.slots.mark();
                const base = try self.emitCallExpr(lp.call, 2, line);
                if (lp.val_local) |vl| {
                    _ = try self.proto.emitAd(self.a, .mov, self.local_slots[vl], base, line);
                }
                if (lp.err_local) |el| {
                    _ = try self.proto.emitAd(self.a, .mov, self.local_slots[el], base + 1, line);
                }
                self.slots.restore(mark);
            },
            .set_local => |sl| {
                const dst = self.local_slots[sl.local_id];
                try self.emitExprInto(sl.value, dst);
            },
            .set_upval => |su| {
                const mark = self.slots.mark();
                const tmp = try self.slots.alloc();
                try self.emitExprInto(su.value, tmp);
                const uv_idx: u16 = @as(u16, @intCast(su.upval_idx)) + self.uv_offset;
                _ = try self.proto.emitAd(self.a, .usetv, @intCast(uv_idx), tmp, line);
                self.slots.restore(mark);
            },
            .set_field => |sf| {
                const mark = self.slots.mark();
                const obj = try self.slots.alloc();
                try self.emitExprInto(sf.object, obj);
                const val = try self.slots.alloc();
                try self.emitExprInto(sf.value, val);
                const k = try self.proto.addStrConst(self.a, sf.field);
                _ = try self.proto.emitAbc(self.a, .tsets, val, obj, @intCast(k), line);
                self.slots.restore(mark);
            },
            .set_list_idx => |sli| {
                const mark = self.slots.mark();
                const lst = try self.slots.alloc();
                try self.emitExprInto(sli.list, lst);
                const idx = try self.slots.alloc();
                try self.emitExprInto(sli.index, idx);
                const val = try self.slots.alloc();
                try self.emitExprInto(sli.value, val);
                try self.emitBoundsCheck(lst, idx, line);
                const one = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
                const lua_idx = try self.slots.alloc();
                _ = try self.proto.emitAbc(self.a, .addvv, lua_idx, idx, one, line);
                _ = try self.proto.emitAbc(self.a, .tsetv, val, lst, lua_idx, line);
                self.slots.restore(mark);
            },
            .set_map_idx => |smi| {
                const mark = self.slots.mark();
                const mp = try self.slots.alloc();
                try self.emitExprInto(smi.map, mp);
                const k = try self.slots.alloc();
                try self.emitExprInto(smi.key, k);
                if (smi.key_is_number) try self.emitNanGuard(k, line);
                const val = try self.slots.alloc();
                try self.emitExprInto(smi.value, val);
                _ = try self.proto.emitAbc(self.a, .tsetv, val, mp, k, line);
                self.slots.restore(mark);
            },
            .list_push => |lp| {
                const mark = self.slots.mark();
                const lst = try self.slots.alloc();
                try self.emitExprInto(lp.list, lst);
                const val = try self.slots.alloc();
                try self.emitExprInto(lp.value, val);
                const n = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .len, n, lst, line);
                const one = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
                _ = try self.proto.emitAbc(self.a, .addvv, n, n, one, line);
                _ = try self.proto.emitAbc(self.a, .tsetv, val, lst, n, line);
                self.slots.restore(mark);
            },
            .store_set => |ss| {
                const mark = self.slots.mark();
                const cb = try self.slots.allocCallFrame(2, 0);
                const st_r = try self.slots.alloc();
                try self.emitGetModuleField(ss.store_name, st_r, line);
                const set_k = try self.proto.addStrConst(self.a, "_set");
                _ = try self.proto.emitAbc(self.a, .tgets, cb, st_r, @intCast(set_k), line);
                const fk = try self.proto.addStrConst(self.a, ss.field);
                _ = try self.proto.emitAd(self.a, .kstr, cb + 2, fk, line);
                try self.emitExprInto(ss.value, cb + 3);
                _ = try self.proto.emitAbc(self.a, .call, cb, 1, 3, line);
                self.slots.restore(mark);
            },
            .view_state_set => |vs| {
                const mark = self.slots.mark();
                const cb = try self.slots.allocCallFrame(2, 0);
                const st_r = try self.slots.alloc();
                try self.emitExprInto(vs.state_obj, st_r);
                const set_k = try self.proto.addStrConst(self.a, "_set");
                _ = try self.proto.emitAbc(self.a, .tgets, cb, st_r, @intCast(set_k), line);
                const fk = try self.proto.addStrConst(self.a, vs.field);
                _ = try self.proto.emitAd(self.a, .kstr, cb + 2, fk, line);
                try self.emitExprInto(vs.value, cb + 3);
                _ = try self.proto.emitAbc(self.a, .call, cb, 1, 3, line);
                self.slots.restore(mark);
            },
            .expr_stmt => |e| {
                const mark = self.slots.mark();
                const tmp = try self.slots.alloc();
                try self.emitExprInto(e, tmp);
                self.slots.restore(mark);
            },
            .return_void => {
                try self.emitCloseAllUpvals(line);
                _ = try self.proto.emitAd(self.a, .ret0, 0, 1, line);
            },
            .return_one => |val| {
                const mark = self.slots.mark();
                const r = try self.slots.alloc();
                try self.emitExprInto(val, r);
                try self.emitCloseAllUpvals(line);
                _ = try self.proto.emitAd(self.a, .ret1, r, 2, line);
                self.slots.restore(mark);
            },
            .return_pair => |rp| {
                const mark = self.slots.mark();
                const base = try self.slots.allocN(2);
                try self.emitExprInto(rp.first, base);
                try self.emitExprInto(rp.second, base + 1);
                try self.emitCloseAllUpvals(line);
                _ = try self.proto.emitAd(self.a, .ret, base, 3, line);
                self.slots.restore(mark);
            },
            .if_stmt => |ifs| {
                const mark = self.slots.mark();
                const cond_r = try self.slots.alloc();
                try self.emitExprInto(ifs.cond, cond_r);
                _ = try self.proto.emitAd(self.a, .isf, 0, cond_r, line);
                const jmp_else = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                self.slots.restore(mark);

                for (ifs.then_stmts) |ts| try self.emitStmt(ts);

                if (ifs.else_stmts.len > 0) {
                    const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                    self.proto.patchJumpHere(jmp_else);
                    for (ifs.else_stmts) |es| try self.emitStmt(es);
                    self.proto.patchJumpHere(jmp_end);
                } else {
                    self.proto.patchJumpHere(jmp_else);
                }
            },
            .while_stmt => |ws| {
                try self.loops.append(self.a, .{});
                const start_pc = self.proto.curPc();
                const loop_ins = try self.proto.emitAj(self.a, .loop, self.slots.mark(), 0, line);

                const mark = self.slots.mark();
                const cond_r = try self.slots.alloc();
                try self.emitExprInto(ws.cond, cond_r);
                _ = try self.proto.emitAd(self.a, .isf, 0, cond_r, line);
                const jmp_exit = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                self.slots.restore(mark);

                try self.emitLoopBody(ws.body, ws.close_from_local, line);

                const lctx = self.loops.pop().?;
                for (lctx.continue_jumps.items) |cj| self.proto.patchJump(cj, start_pc);

                const back_pc = self.proto.curPc();
                const back_off: i32 = @as(i32, @intCast(start_pc)) - @as(i32, @intCast(back_pc)) - 1;
                _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), back_off, line);

                self.proto.patchJumpHere(jmp_exit);
                self.proto.patchJumpHere(loop_ins);
                for (lctx.break_jumps.items) |bj| self.proto.patchJumpHere(bj);
            },
            .for_range => |fr| {
                try self.loops.append(self.a, .{});
                const mark = self.slots.mark();
                const base = try self.slots.allocN(4); // [base]=idx, [base+1]=stop, [base+2]=step, [base+3]=ext
                try self.emitExprInto(fr.start, base);
                try self.emitExprInto(fr.end_val, base + 1);
                if (!fr.inclusive) {
                    const one = try self.slots.alloc();
                    _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
                    _ = try self.proto.emitAbc(self.a, .subvv, base + 1, base + 1, one, line);
                    self.slots.restore(base + 4);
                }
                _ = try self.proto.emitAd(self.a, .kshort, base + 2, 1, line);

                const fori_pc = try self.proto.emitAj(self.a, .fori, base, 0, line);
                const idx_slot = self.local_slots[fr.idx_local];
                _ = try self.proto.emitAd(self.a, .mov, idx_slot, base + 3, line);

                try self.emitLoopBody(fr.body, fr.close_from_local, line);

                const lctx = self.loops.pop().?;
                for (lctx.continue_jumps.items) |cj| self.proto.patchJumpHere(cj);
                const forl_pc = self.proto.curPc();
                const back_off: i32 = @as(i32, @intCast(fori_pc)) - @as(i32, @intCast(forl_pc));
                _ = try self.proto.emitAj(self.a, .forl, base, back_off, line);
                self.proto.patchJumpHere(fori_pc);
                for (lctx.break_jumps.items) |bj| self.proto.patchJumpHere(bj);
                self.slots.restore(mark);
            },
            .for_list => |fl| {
                try self.loops.append(self.a, .{});
                const mark = self.slots.mark();
                const lst_slot = try self.slots.alloc();
                try self.emitExprInto(fl.list, lst_slot);

                const base = try self.slots.allocN(4);
                _ = try self.proto.emitAd(self.a, .kshort, base, 1, line); // 1-based Lua start
                _ = try self.proto.emitAd(self.a, .len, base + 1, lst_slot, line); // #list
                _ = try self.proto.emitAd(self.a, .kshort, base + 2, 1, line); // step = 1

                const fori_pc = try self.proto.emitAj(self.a, .fori, base, 0, line);
                const item_slot = self.local_slots[fl.item_local];
                _ = try self.proto.emitAbc(self.a, .tgetv, item_slot, lst_slot, base + 3, line);

                if (fl.idx_local) |il| {
                    const idx_slot = self.local_slots[il];
                    const one = try self.slots.alloc();
                    _ = try self.proto.emitAd(self.a, .kshort, one, 1, line);
                    _ = try self.proto.emitAbc(self.a, .subvv, idx_slot, base + 3, one, line);
                    self.slots.restore(base + 4);
                }

                try self.emitLoopBody(fl.body, fl.close_from_local, line);

                const lctx = self.loops.pop().?;
                for (lctx.continue_jumps.items) |cj| self.proto.patchJumpHere(cj);
                const forl_pc = self.proto.curPc();
                const back_off: i32 = @as(i32, @intCast(fori_pc)) - @as(i32, @intCast(forl_pc));
                _ = try self.proto.emitAj(self.a, .forl, base, back_off, line);
                self.proto.patchJumpHere(fori_pc);
                for (lctx.break_jumps.items) |bj| self.proto.patchJumpHere(bj);
                self.slots.restore(mark);
            },
            .for_map => |fm| {
                // Uses standard FR2 CALL to `next(map, k)` for clean GC64/FR2 compatibility
                try self.loops.append(self.a, .{});
                const mark = self.slots.mark();
                const map_slot = try self.slots.alloc();
                try self.emitExprInto(fm.map, map_slot);
                const k_slot = self.local_slots[fm.key_local];
                const v_slot = self.local_slots[fm.val_local];
                _ = try self.proto.emitAd(self.a, .kpri, k_slot, fmt.pri_nil, line);

                const start_pc = self.proto.curPc();
                const loop_ins = try self.proto.emitAj(self.a, .loop, self.slots.mark(), 0, line);

                const call_mark = self.slots.mark();
                const cbase = try self.slots.allocCallFrame(2, 2);
                const next_k = try self.proto.addStrConst(self.a, "next");
                _ = try self.proto.emitAd(self.a, .gget, cbase, next_k, line);
                _ = try self.proto.emitAd(self.a, .mov, cbase + 2, map_slot, line);
                _ = try self.proto.emitAd(self.a, .mov, cbase + 3, k_slot, line);
                _ = try self.proto.emitAbc(self.a, .call, cbase, 3, 3, line);
                _ = try self.proto.emitAd(self.a, .mov, k_slot, cbase, line);
                _ = try self.proto.emitAd(self.a, .mov, v_slot, cbase + 1, line);
                self.slots.restore(call_mark);

                _ = try self.proto.emitAd(self.a, .iseqp, k_slot, fmt.pri_nil, line);
                const jmp_exit = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

                try self.emitLoopBody(fm.body, fm.close_from_local, line);

                const lctx = self.loops.pop().?;
                for (lctx.continue_jumps.items) |cj| self.proto.patchJumpHere(cj);
                const back_pc = self.proto.curPc();
                const back_off: i32 = @as(i32, @intCast(start_pc)) - @as(i32, @intCast(back_pc)) - 1;
                _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), back_off, line);

                self.proto.patchJumpHere(jmp_exit);
                self.proto.patchJumpHere(loop_ins);
                for (lctx.break_jumps.items) |bj| self.proto.patchJumpHere(bj);
                self.slots.restore(mark);
            },
            .break_stmt => |bs| {
                const jpc = if (bs.close_from_local) |lid|
                    try self.proto.emitAj(self.a, .uclo, self.local_slots[lid], 0, line)
                else
                    try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                try self.loops.items[self.loops.items.len - 1].break_jumps.append(self.a, jpc);
            },
            .continue_stmt => |cs| {
                const jpc = if (cs.close_from_local) |lid|
                    try self.proto.emitAj(self.a, .uclo, self.local_slots[lid], 0, line)
                else
                    try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                try self.loops.items[self.loops.items.len - 1].continue_jumps.append(self.a, jpc);
            },
            .block => |blk| {
                for (blk.stmts) |bs| try self.emitStmt(bs);
                if (blk.close_from_local) |lid| {
                    _ = try self.proto.emitAj(self.a, .uclo, self.local_slots[lid], 0, line);
                }
            },
        }
    }

    pub fn emitExprInto(self: *FnEmitter, e: *const ir.Expr, dst: u8) EmitError!void {
        return ljbc_expr.emitExprInto(self, e, dst);
    }

    pub fn emitNumber(self: *FnEmitter, dst: u8, n: f64, line: u32) EmitError!void {
        return ljbc_expr.emitNumber(self, dst, n, line);
    }

    pub fn emitBoundsCheck(self: *FnEmitter, lst: u8, idx: u8, line: u32) EmitError!void {
        return ljbc_expr.emitBoundsCheck(self, lst, idx, line);
    }

    pub fn emitNanGuard(self: *FnEmitter, key: u8, line: u32) EmitError!void {
        return ljbc_expr.emitNanGuard(self, key, line);
    }

    pub fn emitCallExpr(self: *FnEmitter, e: *const ir.Expr, ret_c: u8, line: u32) EmitError!u8 {
        return ljbc_expr.emitCallExpr(self, e, ret_c, line);
    }

    pub fn emitGetModuleField(self: *FnEmitter, name: []const u8, dst: u8, line: u32) EmitError!void {
        return ljbc_expr.emitGetModuleField(self, name, dst, line);
    }
};
