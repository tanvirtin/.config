const std = @import("std");
const ir = @import("../ir.zig");
const fmt = @import("ljbc_format.zig");
const slots_mod = @import("ljbc_slots.zig");
const rt_mod = @import("runtime.zig");

const Op = fmt.Op;
const Proto = fmt.Proto;
const SlotPool = slots_mod.SlotPool;

pub const EmitError = error{
    FrameOverflow,
    WriteFailed,
    OutOfMemory,
};

pub const BundleEntry = struct {
    name: []const u8,
    module: *const ir.Module,
};

pub fn emit(allocator: std.mem.Allocator, mod: *const ir.Module) EmitError![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const a = arena.allocator();
    const root = try compileModuleProto(a, mod, false);

    const chunkname = try std.fmt.allocPrint(a, "@{s}", .{mod.filename});
    return fmt.serializeDump(allocator, chunkname, root);
}

pub fn emitBundle(allocator: std.mem.Allocator, entries: []const BundleEntry) EmitError![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const a = arena.allocator();
    const bundle_root = try a.create(Proto);
    bundle_root.* = .{};

    var pool = SlotPool{};
    const out_tbl = try pool.alloc();
    _ = try bundle_root.emitAd(a, .tnew, out_tbl, fmt.tnewSize(0, @intCast(entries.len)), 1);

    var runtime = RuntimeLinker{ .a = a, .root = bundle_root, .slots = &pool };

    const hosts = try pool.alloc();
    _ = try bundle_root.emitAd(a, .tnew, hosts, 0, 1);
    try runtime.setString(out_tbl, try bundle_root.addStrConst(a, "__vex_hosts"), hosts);
    var host_count: usize = 0;
    for (entries) |ent| {
        const inject = rt_mod.needsRuntime(ent.module);
        const mod_proto = try compileModuleProto(a, ent.module, inject);
        const pidx = try bundle_root.addChildConst(a, mod_proto);
        const mark = pool.mark();
        const cbase = try pool.allocCallFrame(0, 1);
        const k = try bundle_root.addStrConst(a, ent.name);
        _ = try bundle_root.emitAd(a, .fnew, cbase, pidx, 1);
        if (inject) {
            // Pass the initialized module table as the initializer's first FR2 argument.
            const module = try pool.alloc();
            _ = try bundle_root.emitAd(a, .tnew, module, 0, 1);
            try runtime.initialize(ent.module, module);
        }
        _ = try bundle_root.emitAbc(a, .call, cbase, 2, if (inject) 2 else 1, 1);
        try runtime.setString(out_tbl, k, cbase);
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

fn artifact(helper: rt_mod.Helper) []const u8 {
    return switch (helper) {
        .core => @embedFile("core.ljproto"),
        .views => @embedFile("views.ljproto"),
        .host => @embedFile("host.ljproto"),
    };
}

test "Vex runtime prototypes match their sources (zig run src/vex/regen_runtime.zig)" {
    for (std.enums.values(rt_mod.Helper)) |helper| {
        const source = try helper.source(std.testing.allocator);
        defer std.testing.allocator.free(source);
        const hash = std.mem.readInt(u64, artifact(helper)[0..8], .little);
        try std.testing.expectEqual(hash, std.hash.Wyhash.hash(0, source));
    }
}

const RuntimeLinker = struct {
    a: std.mem.Allocator,
    root: *Proto,
    slots: *SlotPool,
    core: ?u16 = null,
    views: ?u16 = null,
    host: ?u16 = null,

    fn instantiate(self: *RuntimeLinker, helper: rt_mod.Helper, dst: u8) EmitError!void {
        const index = switch (helper) {
            .core => &self.core,
            .views => &self.views,
            .host => &self.host,
        };
        if (index.* == null) {
            self.root.flags |= fmt.proto_child;
            index.* = @intCast(self.root.kgc.items.len);
            try self.root.kgc.append(self.a, .{ .linked = artifact(helper)[8..] });
        }
        _ = try self.root.emitAd(self.a, .fnew, dst, index.*.?, 1);
    }

    fn initialize(self: *RuntimeLinker, mod: *const ir.Module, module: u8) EmitError!void {
        const mark = self.slots.mark();
        defer self.slots.restore(mark);
        const base = try self.slots.allocCallFrame(1, 1);
        try self.instantiate(.core, base);
        try self.metadata(base + 2, try rt_mod.externMetadata(self.a, mod));
        _ = try self.root.emitAbc(self.a, .call, base, 2, 2, 1);
        if (mod.views.len > 0) {
            _ = try self.root.emitAd(self.a, .mov, base + 2, base, 1);
            try self.instantiate(.views, base);
            _ = try self.root.emitAbc(self.a, .call, base, 2, 2, 1);
        }
        if (rt_mod.needsHost(mod)) {
            _ = try self.root.emitAd(self.a, .mov, base + 2, base, 1);
            try self.instantiate(.host, base);
            _ = try self.root.emitAbc(self.a, .call, base, 2, 2, 1);
        }
        try self.setString(module, try self.root.addStrConst(self.a, "__rt"), base);
    }

    fn setString(self: *RuntimeLinker, table: u8, key: u16, value: u8) EmitError!void {
        if (key <= 255) {
            _ = try self.root.emitAbc(self.a, .tsets, value, table, @intCast(key), 1);
        } else {
            const r = try self.slots.alloc();
            defer self.slots.restore(r);
            _ = try self.root.emitAd(self.a, .kstr, r, key, 1);
            _ = try self.root.emitAbc(self.a, .tsetv, value, table, r, 1);
        }
    }

    fn metadata(self: *RuntimeLinker, dst: u8, value: rt_mod.Metadata) EmitError!void {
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

fn compileModuleProto(a: std.mem.Allocator, mod: *const ir.Module, injected: bool) EmitError!*Proto {
    const root = try a.create(Proto);
    root.* = .{};

    var root_slots = SlotPool{};
    const mod_slot = try root_slots.alloc(); // slot 0 = `_M` module table
    if (injected) {
        root.numparams = 1;
    } else {
        _ = try root.emitAd(a, .tnew, mod_slot, fmt.tnewSize(0, @intCast(mod.functions.len + mod.consts.len + mod.stores.len + mod.views.len + 1)), 1);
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

    if (!injected and rt_mod.needsRuntime(mod)) {
        var runtime = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
        try runtime.initialize(mod, mod_slot);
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
        const child = try compileFunction(a, mod, f, null);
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

    // Initialize stores via `_M.__rt.create_store(_M, name, init_state, derives, handlers, actions)`
    for (mod.stores) |st| {
        const mark = root_emit.slots.mark();
        const cbase = try root_emit.slots.allocCallFrame(7, 1);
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
            const df_child = try compileFunction(a, mod, &mod.functions[dv.func_id], null);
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
            const hf_child = try compileFunction(a, mod, &mod.functions[hd.func_id], null);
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
            const af_child = try compileFunction(a, mod, &mod.functions[ac.func_id], null);
            const pidx = try root.addChildConst(a, af_child);
            _ = try root.emitAd(a, .fnew, fr, pidx, 1);
            const ak = try root.addStrConst(a, ac.name);
            _ = try root.emitAbc(a, .tsets, fr, cbase + 7, @intCast(ak), 1);
            root_emit.slots.restore(amark);
        }

        var linker = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
        try linker.metadata(cbase + 8, try rt_mod.storeMetadata(a, st));
        _ = try root.emitAbc(a, .call, cbase, 2, 8, 1);
        root_emit.slots.restore(mark);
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
        const rchild = try compileFunction(a, mod, &mod.functions[vw.render_func_id], null);
        const rpidx = try root.addChildConst(a, rchild);
        _ = try root.emitAd(a, .fnew, nr, rpidx, 1);
        _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "render")), 1);

        if (vw.direct) |direct| {
            for (direct.handlers) |*hf| {
                const hproto = try compileFunction(a, mod, hf, null);
                _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, hproto), 1);
                _ = try root.emitAbc(a, .tsets, nr, mod_slot, @intCast(try root.addStrConst(a, hf.name)), 1);
            }
            const fn_proto = try compileFunction(a, mod, &direct.function, null);
            _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, fn_proto), 1);
            _ = try root.emitAbc(a, .tsets, nr, cbase + 3, @intCast(try root.addStrConst(a, "direct")), 1);
            var colors = RuntimeLinker{ .a = a, .root = root, .slots = &root_emit.slots };
            try colors.metadata(nr, try rt_mod.colorMetadata(a, direct.colors));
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
        try linker.metadata(sd_tbl, try rt_mod.viewMetadata(a, vw.store_deps));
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

            const dc = try compileFunction(a, mod, &mod.functions[td.delay_func_id], null);
            _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, dc), 1);
            _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "delay_fn")), 1);

            if (td.when_func_id) |wf| {
                const wc = try compileFunction(a, mod, &mod.functions[wf], null);
                _ = try root.emitAd(a, .fnew, nr, try root.addChildConst(a, wc), 1);
                _ = try root.emitAbc(a, .tsets, nr, entry, @intCast(try root.addStrConst(a, "when_fn")), 1);
            }

            const ac = try compileFunction(a, mod, &mod.functions[td.action_func_id], null);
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
    _ = try root.emitAd(a, .tnew, exp_slot, fmt.tnewSize(0, @intCast(mod.exports.len)), 1);
    for (mod.exports) |exp| {
        const mark = root_emit.slots.mark();
        const tmp = try root_emit.slots.alloc();
        const k = try root.addStrConst(a, exp.name);
        _ = try root.emitAbc(a, .tgets, tmp, mod_slot, @intCast(k), 1);
        _ = try root.emitAbc(a, .tsets, tmp, exp_slot, @intCast(k), 1);
        root_emit.slots.restore(mark);
    }

    // Close `_M` upvalue on root exit so closures retain `_M` cleanly
    _ = try root.emitAj(a, .uclo, 0, 0, 1);
    _ = try root.emitAd(a, .ret1, exp_slot, 2, 1);
    root.framesize = root_emit.slots.frameSize();
    return root;
}

fn compileFunction(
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
    if (f.uses_module or rt_mod.needsRuntime(mod)) {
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

const LoopCtx = struct {
    break_jumps: std.ArrayListUnmanaged(u32) = .empty,
    continue_jumps: std.ArrayListUnmanaged(u32) = .empty,
};

const FnEmitter = struct {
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

    fn loadBindingField(self: *FnEmitter, slot: u8, name: []const u8) EmitError!void {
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

    fn captureBinding(self: *FnEmitter, index: u8) EmitError!u16 {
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

    fn emitCloseAllUpvals(self: *FnEmitter, line: u32) EmitError!void {
        if (self.has_captured_local and self.local_slots.len > 0) {
            _ = try self.proto.emitAj(self.a, .uclo, 0, 0, line);
        }
    }

    fn emitLoopBody(self: *FnEmitter, body: []const ir.Stmt, close_from_local: ?u32, line: u32) EmitError!void {
        for (body) |stmt| try self.emitStmt(stmt);
        if (close_from_local) |lid| {
            _ = try self.proto.emitAj(self.a, .uclo, self.local_slots[lid], 0, line);
        }
    }

    fn emitStmt(self: *FnEmitter, s: ir.Stmt) EmitError!void {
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

    fn emitExprInto(self: *FnEmitter, e: *const ir.Expr, dst: u8) EmitError!void {
        const line = e.line;
        switch (e.kind) {
            .number => |n| try self.emitNumber(dst, n, line),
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
                try self.emitExprInto(u.operand, r);
                _ = try self.proto.emitAd(self.a, if (u.op == .neg) .unm else .not, dst, r, line);
                self.slots.restore(mark);
            },
            .binary => |b| try self.emitBinary(b.op, b.lhs, b.rhs, dst, line),
            .struct_eq => |se| try self.emitStructEq(se.lhs, se.rhs, se.struct_idx, se.negate, dst, line),
            .enum_eq => |ee| try self.emitEnumEq(ee.lhs, ee.rhs, ee.enum_idx, ee.negate, dst, line),
            .coalesce => |c| {
                try self.emitExprInto(c.lhs, dst);
                _ = try self.proto.emitAd(self.a, .isnep, dst, fmt.pri_nil, line);
                const jmp_done = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                try self.emitExprInto(c.rhs, dst);
                self.proto.patchJumpHere(jmp_done);
            },
            .try_expr => |te| {
                const mark = self.slots.mark();
                const ret_c: u8 = switch (te.call.kind) {
                    .call => |c| c.ret_count,
                    .extern_call => |ec| ec.ret_count,
                    .store_action_call => |sc| sc.ret_count,
                    else => 2,
                };
                const base = try self.emitCallExpr(te.call, ret_c, line);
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
            .call, .extern_call, .store_action_call => {
                const mark = self.slots.mark();
                const base = try self.emitCallExpr(e, 1, line);
                _ = try self.proto.emitAd(self.a, .mov, dst, base, line);
                self.slots.restore(mark);
            },
            .store_get => |sg| {
                const mark = self.slots.mark();
                const st_r = try self.slots.alloc();
                try self.emitGetModuleField(sg.store_name, st_r, line);
                const fk = try self.proto.addStrConst(self.a, sg.field);
                _ = try self.proto.emitAbc(self.a, .tgets, dst, st_r, @intCast(fk), line);
                self.slots.restore(mark);
            },
            .editor_read => |ek| {
                const mark = self.slots.mark();
                const cb = try self.slots.allocCallFrame(1, 1);
                const rt_r = try self.slots.alloc();
                try self.emitGetModuleField("__rt", rt_r, line);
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
                try self.emitGetModuleField("__rt", rt_r, line);
                const fk = try self.proto.addStrConst(self.a, "editor_action");
                _ = try self.proto.emitAbc(self.a, .tgets, cb, rt_r, @intCast(fk), line);
                const kk = try self.proto.addStrConst(self.a, @tagName(ea.kind));
                _ = try self.proto.emitAd(self.a, .kstr, cb + 2, kk, line);
                for (ea.args, 0..) |arg, i| {
                    try self.emitExprInto(arg, cb + 3 + @as(u8, @intCast(i)));
                }
                _ = try self.proto.emitAbc(self.a, .call, cb, 2, @intCast(ea.args.len + 2), line);
                _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_nil, line);
                self.slots.restore(mark);
            },
            .view_call => |vc| {
                const mark = self.slots.mark();
                const cb = try self.slots.allocCallFrame(2, 1);
                const vw_r = try self.slots.alloc();
                try self.emitGetModuleField(vc.view_name, vw_r, line);
                const rk = try self.proto.addStrConst(self.a, "render");
                _ = try self.proto.emitAbc(self.a, .tgets, cb, vw_r, @intCast(rk), line);
                _ = try self.proto.emitAd(self.a, .kpri, cb + 2, fmt.pri_nil, line);
                _ = try self.proto.emitAd(self.a, .tnew, cb + 3, fmt.tnewSize(0, @intCast(vc.props.len)), line);
                for (vc.props) |p| {
                    const pm = self.slots.mark();
                    const vr = try self.slots.alloc();
                    try self.emitExprInto(p.value, vr);
                    _ = try self.proto.emitAbc(self.a, .tsets, vr, cb + 3, @intCast(try self.proto.addStrConst(self.a, p.name)), line);
                    self.slots.restore(pm);
                }
                _ = try self.proto.emitAbc(self.a, .call, cb, 2, 3, line);
                _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
                self.slots.restore(mark);
            },
            .builtin_call => |bc| try self.emitBuiltin(bc.builtin, bc.args, dst, line),
            .field_get => |fg| {
                const mark = self.slots.mark();
                const obj = try self.slots.alloc();
                try self.emitExprInto(fg.object, obj);
                const k = try self.proto.addStrConst(self.a, fg.field);
                _ = try self.proto.emitAbc(self.a, .tgets, dst, obj, @intCast(k), line);
                self.slots.restore(mark);
            },
            .list_get_checked => |lg| {
                const mark = self.slots.mark();
                const lst = try self.slots.alloc();
                try self.emitExprInto(lg.list, lst);
                const idx = try self.slots.alloc();
                try self.emitExprInto(lg.index, idx);
                try self.emitBoundsCheck(lst, idx, line);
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
                try self.emitExprInto(lg.list, lst);
                const idx = try self.slots.alloc();
                try self.emitExprInto(lg.index, idx);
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
                try self.emitExprInto(lst_e, lst);
                _ = try self.proto.emitAd(self.a, .len, dst, lst, line);
                self.slots.restore(mark);
            },
            .map_get => |mg| {
                const mark = self.slots.mark();
                const mp = try self.slots.alloc();
                try self.emitExprInto(mg.map, mp);
                const k = try self.slots.alloc();
                try self.emitExprInto(mg.key, k);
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
                    try self.emitExprInto(it, v);
                    if (i + 1 <= 255) {
                        _ = try self.proto.emitAbc(self.a, .tsetb, v, tbl, @intCast(i + 1), line);
                    } else {
                        const k = try self.slots.alloc();
                        try self.emitNumber(k, @floatFromInt(i + 1), line);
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
                    try self.emitExprInto(ke, kr);
                    if (ml.key_is_number) try self.emitNanGuard(kr, line);
                    const vr = try self.slots.alloc();
                    try self.emitExprInto(ve, vr);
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
                    try self.emitExprInto(f.value, vr);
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
                try self.emitNumber(tr, @floatFromInt(tv.tag), line);
                const tk = try self.proto.addStrConst(self.a, "_tag");
                _ = try self.proto.emitAbc(self.a, .tsets, tr, tbl, @intCast(tk), line);
                for (tv.fields) |f| {
                    const fmark = self.slots.mark();
                    const vr = try self.slots.alloc();
                    try self.emitExprInto(f.value, vr);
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
                try self.emitExprInto(ti.value, v);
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
                const child = try compileFunction(self.a, self.mod, f, self);
                const pidx = try self.proto.addChildConst(self.a, child);
                _ = try self.proto.emitAd(self.a, .fnew, dst, pidx, line);
            },
            .block_expr => |be| {
                for (be.stmts) |bs| try self.emitStmt(bs);
                try self.emitExprInto(be.result, dst);
            },
            .if_expr => |ie| {
                const mark = self.slots.mark();
                const cond_r = try self.slots.alloc();
                try self.emitExprInto(ie.cond, cond_r);
                _ = try self.proto.emitAd(self.a, .isf, 0, cond_r, line);
                const jmp_else = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                self.slots.restore(mark);

                for (ie.then_stmts) |ts| try self.emitStmt(ts);
                try self.emitExprInto(ie.then_val, dst);
                const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);

                self.proto.patchJumpHere(jmp_else);
                for (ie.else_stmts) |es| try self.emitStmt(es);
                try self.emitExprInto(ie.else_val, dst);
                self.proto.patchJumpHere(jmp_end);
            },
            .match_expr => |me| {
                const scr_slot = self.local_slots[me.scrutinee_local];
                try self.emitExprInto(me.scrutinee, scr_slot);

                var end_jumps: std.ArrayListUnmanaged(u32) = .empty;
                for (me.arms, 0..) |arm, ai| {
                    var jmp_next: ?u32 = null;
                    if (arm.cond) |c| {
                        const cmark = self.slots.mark();
                        const cr = try self.slots.alloc();
                        try self.emitExprInto(c, cr);
                        _ = try self.proto.emitAd(self.a, .isf, 0, cr, line);
                        jmp_next = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                        self.slots.restore(cmark);
                    }
                    for (arm.binds) |bs| try self.emitStmt(bs);
                    try self.emitExprInto(arm.body, dst);
                    if (ai + 1 < me.arms.len) {
                        try end_jumps.append(self.a, try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line));
                    }
                    if (jmp_next) |jn| self.proto.patchJumpHere(jn);
                }
                for (end_jumps.items) |ej| self.proto.patchJumpHere(ej);
            },
        }
    }

    fn emitNumber(self: *FnEmitter, dst: u8, n: f64, line: u32) EmitError!void {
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

    fn emitBinary(self: *FnEmitter, op: ir.BinaryOp, lhs: *const ir.Expr, rhs: *const ir.Expr, dst: u8, line: u32) EmitError!void {
        switch (op) {
            .and_op => {
                try self.emitExprInto(lhs, dst);
                _ = try self.proto.emitAd(self.a, .isf, 0, dst, line);
                const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                try self.emitExprInto(rhs, dst);
                self.proto.patchJumpHere(jmp_end);
                return;
            },
            .or_op => {
                try self.emitExprInto(lhs, dst);
                _ = try self.proto.emitAd(self.a, .ist, 0, dst, line);
                const jmp_end = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
                try self.emitExprInto(rhs, dst);
                self.proto.patchJumpHere(jmp_end);
                return;
            },
            else => {},
        }

        const mark = self.slots.mark();
        const lr = try self.slots.alloc();
        try self.emitExprInto(lhs, lr);
        const rr = try self.slots.alloc();
        try self.emitExprInto(rhs, rr);

        switch (op) {
            .add => _ = try self.proto.emitAbc(self.a, .addvv, dst, lr, rr, line),
            .sub => _ = try self.proto.emitAbc(self.a, .subvv, dst, lr, rr, line),
            .mul => _ = try self.proto.emitAbc(self.a, .mulvv, dst, lr, rr, line),
            .div => _ = try self.proto.emitAbc(self.a, .divvv, dst, lr, rr, line),
            .mod => _ = try self.proto.emitAbc(self.a, .modvv, dst, lr, rr, line),
            .eq, .ne, .lt, .le, .gt, .ge => {
                const cmp_op: Op = switch (op) {
                    .eq => .iseqv,
                    .ne => .isnev,
                    .lt => .islt,
                    .le => .isle,
                    .gt => .isgt,
                    .ge => .isge,
                    else => unreachable,
                };
                _ = try self.proto.emitAd(self.a, cmp_op, lr, rr, line);
                _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 2, line);
                _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_false, line);
                _ = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 1, line);
                _ = try self.proto.emitAd(self.a, .kpri, dst, fmt.pri_true, line);
            },
            .and_op, .or_op => unreachable,
        }
        self.slots.restore(mark);
    }

    fn emitStructEq(self: *FnEmitter, lhs: *const ir.Expr, rhs: *const ir.Expr, struct_idx: u32, negate: bool, dst: u8, line: u32) EmitError!void {
        const sdef = &self.mod.structs[struct_idx];
        const mark = self.slots.mark();
        const lr = try self.slots.alloc();
        try self.emitExprInto(lhs, lr);
        const rr = try self.slots.alloc();
        try self.emitExprInto(rhs, rr);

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

    fn emitEnumEq(self: *FnEmitter, lhs: *const ir.Expr, rhs: *const ir.Expr, enum_idx: u32, negate: bool, dst: u8, line: u32) EmitError!void {
        const edef = &self.mod.enums[enum_idx];
        const mark = self.slots.mark();
        const lr = try self.slots.alloc();
        try self.emitExprInto(lhs, lr);
        const rr = try self.slots.alloc();
        try self.emitExprInto(rhs, rr);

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

    fn emitBoundsCheck(self: *FnEmitter, lst: u8, idx: u8, line: u32) EmitError!void {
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
        try self.emitThrowError(msg, line);
        self.proto.patchJumpHere(ok);
        self.slots.restore(mark);
    }

    fn emitNanGuard(self: *FnEmitter, key: u8, line: u32) EmitError!void {
        // NaN ~= NaN in IEEE-754
        _ = try self.proto.emitAd(self.a, .iseqv, key, key, line);
        const ok = try self.proto.emitAj(self.a, .jmp, self.slots.mark(), 0, line);
        const msg = try std.fmt.allocPrint(self.a, "NaN Map key at {s}:{d}", .{ self.mod.filename, line });
        try self.emitThrowError(msg, line);
        self.proto.patchJumpHere(ok);
    }

    fn emitThrowError(self: *FnEmitter, msg: []const u8, line: u32) EmitError!void {
        const mark = self.slots.mark();
        const cb = try self.slots.allocCallFrame(1, 0);
        const ek = try self.proto.addStrConst(self.a, "error");
        const mk = try self.proto.addStrConst(self.a, msg);
        _ = try self.proto.emitAd(self.a, .gget, cb, ek, line);
        _ = try self.proto.emitAd(self.a, .kstr, cb + 2, mk, line);
        _ = try self.proto.emitAbc(self.a, .call, cb, 1, 2, line);
        self.slots.restore(mark);
    }

    fn emitBuiltin(self: *FnEmitter, bk: ir.BuiltinKind, args: []const *const ir.Expr, dst: u8, line: u32) EmitError!void {
        const mark = self.slots.mark();
        defer self.slots.restore(mark);

        switch (bk) {
            .concat => {
                const base = try self.slots.allocN(@intCast(args.len));
                for (args, 0..) |arg, i| try self.emitExprInto(arg, base + @as(u8, @intCast(i)));
                _ = try self.proto.emitAbc(self.a, .cat, dst, base, base + @as(u8, @intCast(args.len - 1)), line);
            },
            .byte_len, .len => {
                const r = try self.slots.alloc();
                try self.emitExprInto(args[0], r);
                _ = try self.proto.emitAd(self.a, .len, dst, r, line);
            },
            .make_error => {
                const tbl = try self.slots.alloc();
                _ = try self.proto.emitAd(self.a, .tnew, tbl, fmt.tnewSize(0, 1), line);
                const mr = try self.slots.alloc();
                try self.emitExprInto(args[0], mr);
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
                try self.emitExprInto(args[0], a0);
                try self.emitExprInto(args[1], a1);
                _ = try self.proto.emitAbc(self.a, .divvv, cb + 2, a0, a1, line);
                _ = try self.proto.emitAbc(self.a, .call, cb, 2, 2, line);
                _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
            },
            .format => try self.emitLibCall("string", "format", args, dst, line),
            .lower => try self.emitLibCall("string", "lower", args, dst, line),
            .upper => try self.emitLibCall("string", "upper", args, dst, line),
            .list_pop => try self.emitLibCall("table", "remove", args, dst, line),
            .tostring => {
                const cb = try self.slots.allocCallFrame(1, 1);
                const k = try self.proto.addStrConst(self.a, "tostring");
                _ = try self.proto.emitAd(self.a, .gget, cb, k, line);
                try self.emitExprInto(args[0], cb + 2);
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
                try self.emitExprInto(args[0], cb + 2);
                try self.emitExprInto(args[1], cb + 3);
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
                try self.emitExprInto(args[0], lst);
                const s_r = try self.slots.alloc();
                try self.emitExprInto(args[1], s_r);
                const e_r = try self.slots.alloc();
                try self.emitExprInto(args[2], e_r);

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

    fn emitGetModuleField(self: *FnEmitter, name: []const u8, dst: u8, line: u32) EmitError!void {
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

    fn emitCallExpr(self: *FnEmitter, e: *const ir.Expr, ret_c: u8, line: u32) EmitError!u8 {
        switch (e.kind) {
            .call => |c| {
                const base = try self.slots.allocCallFrame(@intCast(c.args.len), ret_c);
                try self.emitExprInto(c.callee, base);
                for (c.args, 0..) |arg, i| {
                    try self.emitExprInto(arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
                }
                _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(c.args.len + 1), line);
                return base;
            },
            .store_action_call => |sc| {
                const base = try self.slots.allocCallFrame(@intCast(sc.args.len), ret_c);
                const st_r = try self.slots.alloc();
                try self.emitGetModuleField(sc.store_name, st_r, line);
                const ak = try self.proto.addStrConst(self.a, sc.action);
                _ = try self.proto.emitAbc(self.a, .tgets, base, st_r, @intCast(ak), line);
                for (sc.args, 0..) |arg, i| {
                    try self.emitExprInto(arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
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
                        try self.emitExprInto(arg, base + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
                    }
                    _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(ec.args.len + 1), line);
                    return base;
                }
                // _M.__rt.extern_call(id, fn_idx, check, loc, args...)
                const base = try self.slots.allocCallFrame(@intCast(ec.args.len + 4), ret_c);
                const rt_r = try self.slots.alloc();
                try self.emitGetModuleField("__rt", rt_r, line);
                const fk = try self.proto.addStrConst(self.a, "extern_call");
                _ = try self.proto.emitAbc(self.a, .tgets, base, rt_r, @intCast(fk), line);
                _ = try self.proto.emitAd(self.a, .kshort, base + 2, @intCast(ec.extern_id), line);
                _ = try self.proto.emitAd(self.a, .kshort, base + 3, @intCast(ec.fn_idx), line);
                _ = try self.proto.emitAd(self.a, .kpri, base + 4, if (ec.check_boundary) fmt.pri_true else fmt.pri_false, line);
                const loc_str = try std.fmt.allocPrint(self.a, "{s}:{d}", .{ self.mod.filename, line });
                const lk = try self.proto.addStrConst(self.a, loc_str);
                _ = try self.proto.emitAd(self.a, .kstr, base + 5, lk, line);
                for (ec.args, 0..) |arg, i| {
                    try self.emitExprInto(arg, base + 6 + @as(u8, @intCast(i)));
                }
                _ = try self.proto.emitAbc(self.a, .call, base, ret_c + 1, @intCast(ec.args.len + 5), line);
                return base;
            },
            else => unreachable,
        }
    }

    fn emitLibCall(self: *FnEmitter, lib: []const u8, func: []const u8, args: []const *const ir.Expr, dst: u8, line: u32) EmitError!void {
        const cb = try self.slots.allocCallFrame(@intCast(args.len), 1);
        const lt = try self.slots.alloc();
        const lk = try self.proto.addStrConst(self.a, lib);
        const fk = try self.proto.addStrConst(self.a, func);
        _ = try self.proto.emitAd(self.a, .gget, lt, lk, line);
        _ = try self.proto.emitAbc(self.a, .tgets, cb, lt, @intCast(fk), line);
        for (args, 0..) |arg, i| {
            try self.emitExprInto(arg, cb + SlotPool.fr2_call_header + @as(u8, @intCast(i)));
        }
        _ = try self.proto.emitAbc(self.a, .call, cb, 2, @intCast(args.len + 1), line);
        _ = try self.proto.emitAd(self.a, .mov, dst, cb, line);
    }
};
