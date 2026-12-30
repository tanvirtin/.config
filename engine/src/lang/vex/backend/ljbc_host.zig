const std = @import("std");
const ir = @import("../ir.zig");
const fmt = @import("ljbc_format.zig");
const ljbc_slots = @import("ljbc_slots.zig");
const runtime = @import("runtime.zig");
const core = @import("ljbc.zig");

const Op = fmt.Op;
const Proto = fmt.Proto;
const SlotPool = ljbc_slots.SlotPool;
const EmitError = core.EmitError;
const FnEmitter = core.FnEmitter;

fn artifact(helper: runtime.Helper) []const u8 {
    return switch (helper) {
        .core => @embedFile("core.ljproto"),
    };
}

test "Vex runtime prototypes match their sources (zig run src/lang/vex/regen_runtime.zig)" {
    for (std.enums.values(runtime.Helper)) |helper| {
        const source = try helper.source(std.testing.allocator);
        defer std.testing.allocator.free(source);
        const hash = std.mem.readInt(u64, artifact(helper)[0..8], .little);
        try std.testing.expectEqual(hash, std.hash.Wyhash.hash(0, source));
    }
}

pub const RuntimeLinker = struct {
    a: std.mem.Allocator,
    root: *Proto,
    slots: *SlotPool,
    core: ?u16 = null,
    views_mod: ?*const ir.Module = null,
    views_slot: ?u8 = null,

    pub fn instantiate(self: *RuntimeLinker, helper: runtime.Helper, dst: u8) EmitError!void {
        const index = switch (helper) {
            .core => &self.core,
        };
        if (index.* == null) {
            self.root.flags |= fmt.proto_child;
            index.* = @intCast(self.root.kgc.items.len);
            try self.root.kgc.append(self.a, .{ .linked = artifact(helper)[8..] });
        }
        _ = try self.root.emitAd(self.a, .fnew, dst, index.*.?, 1);
    }

    pub fn initialize(self: *RuntimeLinker, mod: *const ir.Module, module: u8) EmitError!void {
        const mark = self.slots.mark();
        defer self.slots.restore(mark);
        const base = try self.slots.allocCallFrame(1, 1);
        try self.instantiate(.core, base);
        try self.metadata(base + 2, try runtime.externMetadata(self.a, mod));
        _ = try self.root.emitAbc(self.a, .call, base, 2, 2, 1);
        if (runtime.needsViews(mod)) {
            _ = try self.root.emitAd(self.a, .mov, base + 2, base, 1);
            const attach_key = try self.root.addStrConst(self.a, "attach_views");
            if (self.views_slot) |vslot| {
                try self.getString(base, vslot, attach_key);
            } else {
                const vproto = try compileModuleProto(self.a, self.views_mod.?, false, null, null);
                const vpidx = try self.root.addChildConst(self.a, vproto);
                const tmp = try self.slots.allocCallFrame(0, 1);
                _ = try self.root.emitAd(self.a, .fnew, tmp, vpidx, 1);
                _ = try self.root.emitAbc(self.a, .call, tmp, 2, 1, 1);
                try self.getString(base, tmp, attach_key);
                self.slots.restore(tmp);
            }
            _ = try self.root.emitAbc(self.a, .call, base, 2, 2, 1);
        }
        try self.setString(module, try self.root.addStrConst(self.a, "__rt"), base);
    }

    pub fn getString(self: *RuntimeLinker, dst: u8, table: u8, key: u16) EmitError!void {
        if (key <= 255) {
            _ = try self.root.emitAbc(self.a, .tgets, dst, table, @intCast(key), 1);
        } else {
            const r = try self.slots.alloc();
            defer self.slots.restore(r);
            _ = try self.root.emitAd(self.a, .kstr, r, key, 1);
            _ = try self.root.emitAbc(self.a, .tgetv, dst, table, r, 1);
        }
    }

    pub fn setString(self: *RuntimeLinker, table: u8, key: u16, value: u8) EmitError!void {
        if (key <= 255) {
            _ = try self.root.emitAbc(self.a, .tsets, value, table, @intCast(key), 1);
        } else {
            const r = try self.slots.alloc();
            defer self.slots.restore(r);
            _ = try self.root.emitAd(self.a, .kstr, r, key, 1);
            _ = try self.root.emitAbc(self.a, .tsetv, value, table, r, 1);
        }
    }

    pub fn metadata(self: *RuntimeLinker, dst: u8, value: runtime.Metadata) EmitError!void {
        const root = self.root;
        const a = self.a;
        switch (value) {
            .string => |s| _ = try root.emitAd(a, .kstr, dst, try root.addStrConst(a, s), 1),
            .yes => _ = try root.emitAd(a, .kpri, dst, fmt.pri_true, 1),
            .mask => |mask| _ = try root.emitAd(a, .knum, dst, try root.addNumConst(a, @floatFromInt(mask)), 1),
            .table => |table| {
                _ = try root.emitAd(a, .tnew, dst, 0, 1);
                for (table.items) |field| {
                    const tmp = try self.slots.alloc();
                    defer self.slots.restore(tmp);
                    try self.metadata(tmp, field.value);
                    switch (field.key) {
                        .name => |s| try self.setString(dst, try root.addStrConst(a, s), tmp),
                        .index => |i| if (i <= 255) {
                            _ = try root.emitAbc(a, .tsetb, tmp, dst, @intCast(i), 1);
                        } else {
                            const key = try self.slots.alloc();
                            _ = try root.emitAd(a, .knum, key, try root.addNumConst(a, @floatFromInt(i)), 1);
                            _ = try root.emitAbc(a, .tsetv, tmp, dst, key, 1);
                        },
                    }
                }
            },
        }
    }
};

fn emitKeyedStore(parent: *FnEmitter, st: ir.StoreInfo) EmitError!void {
    const a = parent.a;
    const child = try a.create(Proto);
    child.* = .{ .numparams = 1 };
    var slots = SlotPool{};
    const scope = try slots.alloc();
    var builder = FnEmitter{
        .a = a,
        .mod = parent.mod,
        .proto = child,
        .slots = slots,
        .local_slots = &.{},
        .mod_slot = scope,
        .mod_uv = null,
        .uv_offset = 0,
    };
    for (parent.mod.bindings, 0..) |binding, index| {
        const slot = try builder.slots.alloc();
        try child.upvalues.append(a, .{ .slot = slot, .is_local = true, .is_immutable = true, .name = binding.symbol });
        _ = try child.emitAd(a, .uget, slot, @intCast(index), 1);
    }
    const instance = try emitStore(&builder, st);
    _ = try child.emitAj(a, .uclo, 0, 0, 1);
    _ = try child.emitAd(a, .ret1, instance, 2, 1);
    child.framesize = builder.slots.frameSize();

    const root = parent.proto;
    const mark = parent.slots.mark();
    defer parent.slots.restore(mark);
    const base = try parent.slots.allocCallFrame(2, 1);
    const module = parent.mod_slot.?;
    var linker = RuntimeLinker{ .a = a, .root = root, .slots = &parent.slots };
    try linker.getString(base, module, try root.addStrConst(a, "__async"));
    try linker.getString(base, base, try root.addStrConst(a, "create_keyed"));
    _ = try root.emitAd(a, .mov, base + 2, module, 1);
    _ = try root.emitAd(a, .fnew, base + 3, try root.addChildConst(a, child), 1);
    _ = try root.emitAbc(a, .call, base, 2, 3, 1);
    try linker.setString(module, try root.addStrConst(a, st.name), base);
    const factory = try std.fmt.allocPrint(a, "$factory:{s}", .{st.name});
    try linker.setString(module, try root.addStrConst(a, factory), base);
}

fn emitStore(root_emit: *FnEmitter, st: ir.StoreInfo) EmitError!u8 {
    const a = root_emit.a;
    const mod = root_emit.mod;
    const root = root_emit.proto;
    const mod_slot = root_emit.mod_slot.?;
    const mark = root_emit.slots.mark();
    const argc: u8 = if (st.invariants.len > 0) 8 else 7;
    const cbase = try root_emit.slots.allocCallFrame(argc, 1);
    const rt_r = try root_emit.slots.alloc();
    const rt_k = try root.addStrConst(a, "__rt");
    const cs_k = try root.addStrConst(a, "create_store");
    _ = try root.emitAbc(a, .tgets, rt_r, mod_slot, @intCast(rt_k), 1);
    _ = try root.emitAbc(a, .tgets, cbase, rt_r, @intCast(cs_k), 1);

    // arg 0: _M module table (so derives can read `_M[name]` during initial computation)
    _ = try root.emitAd(a, .mov, cbase + 2, mod_slot, 1);

    // arg 1: store name
    const name_k = try root.addStrConst(a, st.name);
    _ = try root.emitAd(a, .kstr, cbase + 3, name_k, 1);

    // arg 2: init_state table
    _ = try root.emitAd(a, .tnew, cbase + 4, fmt.tnewSize(0, @intCast(st.states.len)), 1);
    for (st.states) |sf| {
        const smark = root_emit.slots.mark();
        const vr = try root_emit.slots.alloc();
        try root_emit.emitExprInto(sf.init, vr);
        const fk = try root.addStrConst(a, sf.name);
        _ = try root.emitAbc(a, .tsets, vr, cbase + 4, @intCast(fk), sf.line);
        root_emit.slots.restore(smark);
    }

    // arg 3: derives array { { name = ..., fn = ... }, ... }
    _ = try root.emitAd(a, .tnew, cbase + 5, fmt.tnewSize(@intCast(st.derives.len), 0), 1);
    for (st.derives, 0..) |dv, di| {
        const dmark = root_emit.slots.mark();
        const entry = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, entry, fmt.tnewSize(0, 2), dv.line);
        const nr = try root_emit.slots.alloc();
        const dnk = try root.addStrConst(a, dv.name);
        _ = try root.emitAd(a, .kstr, nr, dnk, dv.line);
        const k_name = try root.addStrConst(a, "name");
        _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(k_name), dv.line);
        const fr = try root_emit.slots.alloc();
        const df_child = try core.compileFunction(a, mod, &mod.functions[dv.func_id], null);
        const pidx = try root.addChildConst(a, df_child);
        _ = try root.emitAd(a, .fnew, fr, pidx, dv.line);
        const k_fn = try root.addStrConst(a, "fn");
        _ = try root.emitAbc(a, .tsets, fr, entry, @intCast(k_fn), dv.line);
        _ = try root.emitAbc(a, .tsetb, entry, cbase + 5, @intCast(di + 1), dv.line);
        root_emit.slots.restore(dmark);
    }

    // arg 4: handlers array
    _ = try root.emitAd(a, .tnew, cbase + 6, fmt.tnewSize(@intCast(st.handlers.len), 0), 1);
    for (st.handlers, 0..) |hd, hi| {
        const hmark = root_emit.slots.mark();
        const entry = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, entry, fmt.tnewSize(0, 2), 1);
        const fr = try root_emit.slots.alloc();
        const hf_child = try core.compileFunction(a, mod, &mod.functions[hd.func_id], null);
        const pidx = try root.addChildConst(a, hf_child);
        _ = try root.emitAd(a, .fnew, fr, pidx, 1);
        const k_fn = try root.addStrConst(a, "fn");
        _ = try root.emitAbc(a, .tsets, fr, entry, @intCast(k_fn), 1);

        const tlist = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, tlist, fmt.tnewSize(@intCast(hd.triggers.len), 0), 1);
        for (hd.triggers, 0..) |tr, ti| {
            const tmark = root_emit.slots.mark();
            const tobj = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .tnew, tobj, fmt.tnewSize(0, 4), 1);
            const k_kind = try root.addStrConst(a, "kind");
            const kr = try root_emit.slots.alloc();
            switch (tr) {
                .mount => {
                    const s = try root.addStrConst(a, "mount");
                    _ = try root.emitAd(a, .kstr, kr, s, 1);
                    _ = try root.emitAbc(a, .tsets, kr, tobj, @intCast(k_kind), 1);
                },
                .unmount => {
                    const s = try root.addStrConst(a, "unmount");
                    _ = try root.emitAd(a, .kstr, kr, s, 1);
                    _ = try root.emitAbc(a, .tsets, kr, tobj, @intCast(k_kind), 1);
                },
                .editor_event => |ek| {
                    const s = try root.addStrConst(a, "editor");
                    _ = try root.emitAd(a, .kstr, kr, s, 1);
                    _ = try root.emitAbc(a, .tsets, kr, tobj, @intCast(k_kind), 1);
                    const evr = try root_emit.slots.alloc();
                    const evs = try root.addStrConst(a, @tagName(ek));
                    const k_ev = try root.addStrConst(a, "event");
                    _ = try root.emitAd(a, .kstr, evr, evs, 1);
                    _ = try root.emitAbc(a, .tsets, evr, tobj, @intCast(k_ev), 1);
                },
                .extern_event => |ee| {
                    const ext_ev = mod.externs[ee.extern_id].events[ee.event_idx];
                    const s = try root.addStrConst(a, "extern");
                    _ = try root.emitAd(a, .kstr, kr, s, 1);
                    _ = try root.emitAbc(a, .tsets, kr, tobj, @intCast(k_kind), 1);
                    const idr = try root_emit.slots.alloc();
                    _ = try root.emitAd(a, .kshort, idr, @intCast(ee.extern_id), 1);
                    const k_eid = try root.addStrConst(a, "extern_id");
                    _ = try root.emitAbc(a, .tsets, idr, tobj, @intCast(k_eid), 1);
                    const sfr = try root_emit.slots.alloc();
                    const sfs = try root.addStrConst(a, ext_ev.subscribe_fn);
                    const k_sf = try root.addStrConst(a, "sub_fn");
                    _ = try root.emitAd(a, .kstr, sfr, sfs, 1);
                    _ = try root.emitAbc(a, .tsets, sfr, tobj, @intCast(k_sf), 1);
                    const alist = try root_emit.slots.alloc();
                    _ = try root.emitAd(a, .tnew, alist, fmt.tnewSize(@intCast(ext_ev.subscribe_args.len), 0), 1);
                    for (ext_ev.subscribe_args, 0..) |sa, sai| {
                        const ar = try root_emit.slots.alloc();
                        try root_emit.emitExprInto(sa, ar);
                        _ = try root.emitAbc(a, .tsetb, ar, alist, @intCast(sai + 1), 1);
                    }
                    const k_sa = try root.addStrConst(a, "sub_args");
                    _ = try root.emitAbc(a, .tsets, alist, tobj, @intCast(k_sa), 1);
                },
            }
            _ = try root.emitAbc(a, .tsetb, tobj, tlist, @intCast(ti + 1), 1);
            root_emit.slots.restore(tmark);
        }
        const k_tr = try root.addStrConst(a, "triggers");
        _ = try root.emitAbc(a, .tsets, tlist, entry, @intCast(k_tr), 1);
        _ = try root.emitAbc(a, .tsetb, entry, cbase + 6, @intCast(hi + 1), 1);
        root_emit.slots.restore(hmark);
    }

    // arg 5: actions table { action_name = fn, ... }
    _ = try root.emitAd(a, .tnew, cbase + 7, fmt.tnewSize(0, @intCast(st.actions.len)), 1);
    for (st.actions) |ac| {
        const amark = root_emit.slots.mark();
        const fr = try root_emit.slots.alloc();
        const af_child = try core.compileFunction(a, mod, &mod.functions[ac.func_id], null);
        const pidx = try root.addChildConst(a, af_child);
        _ = try root.emitAd(a, .fnew, fr, pidx, 1);
        const ak = try root.addStrConst(a, ac.name);
        _ = try root.emitAbc(a, .tsets, fr, cbase + 7, @intCast(ak), 1);
        root_emit.slots.restore(amark);
    }

    var linker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
    try linker.metadata(cbase + 8, try runtime.storeMetadata(a, st));
    if (st.invariants.len > 0) {
        _ = try root.emitAd(a, .tnew, cbase + 9, fmt.tnewSize(@intCast(st.invariants.len), 0), 1);
        for (st.invariants, 0..) |inv, ii| {
            const imark = root_emit.slots.mark();
            const entry = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .tnew, entry, fmt.tnewSize(0, 3), 1);
            const tmp = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .kstr, tmp, try root.addStrConst(a, inv.label), 1);
            try linker.setString(entry, try root.addStrConst(a, "label"), tmp);
            _ = try root.emitAd(a, .kstr, tmp, try root.addStrConst(a, inv.loc), 1);
            try linker.setString(entry, try root.addStrConst(a, "loc"), tmp);
            const ichild = try core.compileFunction(a, mod, &mod.functions[inv.func_id], null);
            _ = try root.emitAd(a, .fnew, tmp, try root.addChildConst(a, ichild), 1);
            try linker.setString(entry, try root.addStrConst(a, "fn"), tmp);
            _ = try root.emitAbc(a, .tsetb, entry, cbase + 9, @intCast(ii + 1), 1);
            root_emit.slots.restore(imark);
        }
        _ = try root.emitAbc(a, .call, cbase, 2, 9, 1);
    } else {
        _ = try root.emitAbc(a, .call, cbase, 2, 8, 1);
    }
    root_emit.slots.restore(mark);
    return cbase;
}

pub fn compileModuleProto(
    a: std.mem.Allocator,
    mod: *const ir.Module,
    injected: bool,
    views_mod: ?*const ir.Module,
    async_mod: ?*const ir.Module,
) EmitError!*Proto {
    const root = try a.create(Proto);
    root.* = .{};

    var root_slots = SlotPool{};
    const mod_slot = try root_slots.alloc(); // slot 0 = `_M` module table
    if (injected) {
        root.numparams = 1;
    } else {
        _ = try root.emitAd(a, .tnew, mod_slot, fmt.tnewSize(0, @intCast(mod.functions.len + mod.consts.len + mod.stores.len + mod.views.len + 2)), 1);
    }

    // Build a minimal emitter for root constant & store initializers
    var root_emit = FnEmitter{
        .a = a,
        .mod = mod,
        .proto = root,
        .slots = root_slots,
        .local_slots = &.{},
        .mod_slot = mod_slot,
        .mod_uv = null,
        .uv_offset = 0,
    };

    if (!injected and runtime.needsRuntime(mod)) {
        var linker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots, .views_mod = views_mod };
        try linker.initialize(mod, mod_slot);
    }
    if (!injected and mod.uses_async) {
        var alinker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
        const aproto = try compileModuleProto(a, async_mod.?, false, null, null);
        const apidx = try root.addChildConst(a, aproto);
        const amark = root_emit.slots.mark();
        const abase = try root_emit.slots.allocCallFrame(0, 1);
        _ = try root.emitAd(a, .fnew, abase, apidx, 1);
        _ = try root.emitAbc(a, .call, abase, 2, 1, 1);
        try alinker.setString(mod_slot, try root.addStrConst(a, "__async"), abase);
        root_emit.slots.restore(amark);
    }

    for (mod.bindings) |binding| {
        const slot = try root_emit.slots.alloc();
        var parts = std.mem.splitScalar(u8, binding.target, '.');
        _ = try root.emitAd(a, .gget, slot, try root.addStrConst(a, parts.first()), 1);
        while (parts.next()) |segment| try root_emit.loadBindingField(slot, segment);
        try root_emit.loadBindingField(slot, binding.symbol);
    }

    // Compile all top-level functions (excluding store & view internals) and bind into `_M.<name>`
    // before evaluating `mod.consts` so const tables/maps can reference module functions.
    var is_special_fn = try a.alloc(bool, mod.functions.len);
    @memset(is_special_fn, false);
    for (mod.stores) |st| {
        for (st.derives) |d| is_special_fn[d.func_id] = true;
        for (st.handlers) |h| is_special_fn[h.func_id] = true;
        for (st.actions) |ac| is_special_fn[ac.func_id] = true;
        for (st.invariants) |inv| is_special_fn[inv.func_id] = true;
    }
    for (mod.views) |vw| {
        is_special_fn[vw.render_func_id] = true;
        for (vw.timers) |td| {
            is_special_fn[td.delay_func_id] = true;
            if (td.when_func_id) |wf| is_special_fn[wf] = true;
            is_special_fn[td.action_func_id] = true;
        }
    }

    for (mod.functions) |*f| {
        if (!f.is_top_level or is_special_fn[f.id]) continue;
        const child = try core.compileFunction(a, mod, f, null);
        const pidx = try root.addChildConst(a, child);
        const mark = root_emit.slots.mark();
        const tmp = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .fnew, tmp, pidx, f.line);
        const k = try root.addStrConst(a, f.name);
        _ = try root.emitAbc(a, .tsets, tmp, mod_slot, @intCast(k), f.line);
        root_emit.slots.restore(mark);
    }

    for (mod.consts) |c| {
        const mark = root_emit.slots.mark();
        const r = try root_emit.slots.alloc();
        try root_emit.emitExprInto(c.value, r);
        const k = try root.addStrConst(a, c.name);
        _ = try root.emitAbc(a, .tsets, r, mod_slot, @intCast(k), c.line);
        root_emit.slots.restore(mark);
    }

    for (mod.stores) |st| {
        if (st.keyed) try emitKeyedStore(&root_emit, st) else _ = try emitStore(&root_emit, st);
    }

    // Initialize views & host surfaces via `_M.__rt.create_view(_M, spec)`
    for (mod.views) |vw| {
        const mark = root_emit.slots.mark();
        const cbase = try root_emit.slots.allocCallFrame(2, 1);
        const rt_r = try root_emit.slots.alloc();
        const rt_k = try root.addStrConst(a, "__rt");
        const cv_k = try root.addStrConst(a, "create_view");
        _ = try root.emitAbc(a, .tgets, rt_r, mod_slot, @intCast(rt_k), 1);
        _ = try root.emitAbc(a, .tgets, cbase, rt_r, @intCast(cv_k), 1);

        _ = try root.emitAd(a, .mov, cbase + 2, mod_slot, 1);
        _ = try root.emitAd(a, .tnew, cbase + 3, fmt.tnewSize(0, 9), 1);

        // name, host_kind
        const nr = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .kstr, nr, try root.addStrConst(a, vw.name), 1);
        _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "name")), 1);
        _ = try root.emitAd(a, .kstr, nr, try root.addStrConst(a, @tagName(vw.host_kind)), 1);
        _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "host_kind")), 1);

        // render fn
        const rchild = try core.compileFunction(a, mod, &mod.functions[vw.render_func_id], null);
        const rpidx = try root.addChildConst(a, rchild);
        _ = try root.emitAd(a, .fnew, nr, rpidx, 1);
        _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "render")), 1);

        if (vw.direct) |direct| {
            for (direct.handlers) |*hf| {
                const hproto = try core.compileFunction(a, mod, hf, null);
                _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, hproto), 1);
                _ = try root.emitAbc(a, .tsets, nr, mod_slot, @intCast(try root.addStrConst(a, hf.name)), 1);
            }
            const fn_proto = try core.compileFunction(a, mod, &direct.function, null);
            _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, fn_proto), 1);
            _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "direct")), 1);
            var colors = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
            try colors.metadata(nr, try runtime.colorMetadata(a, direct.colors));
            try colors.setString(cbase + 3, try root.addStrConst(a, "colors"), nr);
        }

        // init_state
        const st_tbl = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, st_tbl, fmt.tnewSize(0, @intCast(vw.states.len)), 1);
        for (vw.states) |sf| {
            const sm = root_emit.slots.mark();
            const vr = try root_emit.slots.alloc();
            try root_emit.emitExprInto(sf.init, vr);
            _ = try root.emitAbc(a, .tsets, vr, st_tbl, @intCast(try root.addStrConst(a, sf.name)), sf.line);
            root_emit.slots.restore(sm);
        }
        _ = try root.emitAbc(a, .tsets, st_tbl, cbase + 3, @intCast(try root.addStrConst(a, "init_state")), 1);

        // host_configs
        const hc_tbl = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, hc_tbl, fmt.tnewSize(0, @intCast(vw.host_configs.len)), 1);
        for (vw.host_configs) |hc| {
            const hm = root_emit.slots.mark();
            const vr = try root_emit.slots.alloc();
            try root_emit.emitExprInto(hc.value, vr);
            _ = try root.emitAbc(a, .tsets, vr, hc_tbl, @intCast(try root.addStrConst(a, hc.name)), 1);
            root_emit.slots.restore(hm);
        }
        _ = try root.emitAbc(a, .tsets, hc_tbl, cbase + 3, @intCast(try root.addStrConst(a, "host_configs")), 1);

        // store_deps
        const sd_tbl = try root_emit.slots.alloc();
        var linker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
        try linker.metadata(sd_tbl, try runtime.viewMetadata(a, vw.store_deps));
        _ = try root.emitAbc(a, .tsets, sd_tbl, cbase + 3, @intCast(try root.addStrConst(a, "store_deps")), 1);

        // editor_deps
        const ed_tbl = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, ed_tbl, fmt.tnewSize(0, 4), 1);
        const ed_pairs = [_]struct { []const u8, bool }{
            .{ "buffer", vw.editor_deps.buffer },
            .{ "cursor", vw.editor_deps.cursor },
            .{ "diagnostics", vw.editor_deps.diagnostics },
            .{ "mode", vw.editor_deps.mode },
        };
        for (ed_pairs) |ep| {
            _ = try root.emitAd(a, .kpri, nr, if (ep[1]) fmt.pri_true else fmt.pri_false, 1);
            _ = try root.emitAbc(a, .tsets, nr, ed_tbl, @intCast(try root.addStrConst(a, ep[0])), 1);
        }
        _ = try root.emitAbc(a, .tsets, ed_tbl, cbase + 3, @intCast(try root.addStrConst(a, "editor_deps")), 1);

        // timers
        const tm_tbl = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, tm_tbl, fmt.tnewSize(@intCast(vw.timers.len), 0), 1);
        for (vw.timers, 0..) |td, ti| {
            const tm = root_emit.slots.mark();
            const entry = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .tnew, entry, fmt.tnewSize(0, 5), 1);
            _ = try root.emitAd(a, .kstr, nr, try root.addStrConst(a, td.name), 1);
            _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "name")), 1);
            _ = try root.emitAd(a, .kpri, nr, if (td.is_every) fmt.pri_true else fmt.pri_false, 1);
            _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "is_every")), 1);

            const dc = try core.compileFunction(a, mod, &mod.functions[td.delay_func_id], null);
            _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, dc), 1);
            _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "delay_fn")), 1);

            if (td.when_func_id) |wf| {
                const wc = try core.compileFunction(a, mod, &mod.functions[wf], null);
                _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, wc), 1);
                _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "when_fn")), 1);
            }

            const ac = try core.compileFunction(a, mod, &mod.functions[td.action_func_id], null);
            _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, ac), 1);
            _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "action_fn")), 1);

            _ = try root.emitAbc(a, .tsetb, entry, tm_tbl, @intCast(ti + 1), 1);
            root_emit.slots.restore(tm);
        }
        _ = try root.emitAbc(a, .tsets, tm_tbl, cbase + 3, @intCast(try root.addStrConst(a, "timers")), 1);

        _ = try root.emitAbc(a, .call, cbase, 2, 3, 1);
        root_emit.slots.restore(mark);
    }

    // Build export table `_E` and return it
    const exp_slot = try root_emit.slots.alloc();
    _ = try root.emitAd(a, .tnew, exp_slot, fmt.tnewSize(0, @intCast(mod.exports.len + (if (mod.tests.len > 0) @as(usize, 1) else 0))), 1);
    for (mod.exports) |exp| {
        const mark = root_emit.slots.mark();
        const tmp = try root_emit.slots.alloc();
        const k = try root.addStrConst(a, exp.name);
        _ = try root.emitAbc(a, .tgets, tmp, mod_slot, @intCast(k), 1);
        _ = try root.emitAbc(a, .tsets, tmp, exp_slot, @intCast(k), 1);
        root_emit.slots.restore(mark);
    }
    if (mod.tests.len > 0) {
        var tlinker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
        const tmark = root_emit.slots.mark();
        try tlinker.setString(exp_slot, try root.addStrConst(a, "__vex_module"), mod_slot);
        const tlist = try root_emit.slots.alloc();
        _ = try root.emitAd(a, .tnew, tlist, fmt.tnewSize(@intCast(mod.tests.len), 0), 1);
        for (mod.tests, 0..) |t, ti| {
            const emark = root_emit.slots.mark();
            const entry = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .tnew, entry, fmt.tnewSize(0, 3), t.line);
            const tmp = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .kstr, tmp, try root.addStrConst(a, t.name), t.line);
            try tlinker.setString(entry, try root.addStrConst(a, "name"), tmp);
            if (t.is_async) {
                _ = try root.emitAd(a, .kpri, tmp, fmt.pri_true, t.line);
                try tlinker.setString(entry, try root.addStrConst(a, "async"), tmp);
            }
            _ = try root.emitAd(a, .knum, tmp, try root.addNumConst(a, @floatFromInt(t.line)), t.line);
            try tlinker.setString(entry, try root.addStrConst(a, "line"), tmp);
            try tlinker.getString(tmp, mod_slot, try root.addStrConst(a, mod.functions[t.func_id].name));
            try tlinker.setString(entry, try root.addStrConst(a, "fn"), tmp);
            const idx_slot = try root_emit.slots.alloc();
            _ = try root.emitAd(a, .knum, idx_slot, try root.addNumConst(a, @floatFromInt(ti + 1)), t.line);
            _ = try root.emitAbc(a, .tsetv, entry, tlist, idx_slot, t.line);
            root_emit.slots.restore(emark);
        }
        try tlinker.setString(exp_slot, try root.addStrConst(a, "__vex_tests"), tlist);
        root_emit.slots.restore(tmark);
    }

    // Close `_M` upvalue on root exit so closures retain `_M` cleanly
    _ = try root.emitAj(a, .uclo, 0, 0, 1);
    _ = try root.emitAd(a, .ret1, exp_slot, 2, 1);
    root.framesize = root_emit.slots.frameSize();
    return root;
}
