const async_pass = @import("lower_async.zig");
const core = @import("lower.zig");
const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const effects = @import("optimizer.zig");
const TypeId = core.TypeId;
const LowerError = core.LowerError;
const ViewMeta = core.ViewMeta;
const StoreMeta = core.StoreMeta;
const FnBuild = core.FnBuild;
const LowerCtx = core.LowerCtx;

pub fn registerStoreDecl(self: *LowerCtx, sd: ast.StoreDecl, span: core.Span, is_exported: bool) LowerError!void {
    if (self.store_map.contains(sd.name)) {
        return self.failFmt(span, "duplicate store '{s}'", .{sd.name});
    }
    var sm = StoreMeta{
        .id = @intCast(self.store_order.items.len),
        .name = sd.name,
        .is_exported = is_exported,
    };
    var seen_members: std.StringHashMapUnmanaged(void) = .empty;
    if (sd.key) |param| {
        if (try self.resolveType(param.type_expr) != types_mod.ty_text) return self.fail(param.span, "store key must be Text");
        if (core.isReservedStoreMember(param.name)) return self.fail(param.span, "store key conflicts with reserved store method");
        try seen_members.put(self.arena, param.name, {});
        sm.key = param.name;
        self.uses_async = true;
        const idx: u32 = @intCast(self.types.structs.items.len);
        try self.types.structs.append(self.arena, .{ .name = sd.name, .is_store = true, .fields = &.{} });
        sm.instance_ty = try self.types.intern(self.arena, .{ .struct_ty = idx });
        sm.factory_ty = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{types_mod.ty_text}, .ret = .{ .single = sm.instance_ty.? } } });
    }
    for (sd.members) |m| {
        switch (m.kind) {
            .state_decl => |st| {
                if (core.isReservedStoreMember(st.name)) return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{st.name});
                if (seen_members.contains(st.name)) return self.failFmt(m.span, "duplicate store member '{s}'", .{st.name});
                try seen_members.put(self.arena, st.name, {});
                const sty = try self.resolveType(st.type_expr);
                try sm.states.append(self.arena, .{ .name = st.name, .ty = sty, .span = m.span, .init = st.init });
            },
            .derive_decl => |dv| {
                if (core.isReservedStoreMember(dv.name)) return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{dv.name});
                if (seen_members.contains(dv.name)) return self.failFmt(m.span, "duplicate store member '{s}'", .{dv.name});
                try seen_members.put(self.arena, dv.name, {});
                const result = if (dv.type_ann) |ta| try self.resolveType(ta) else types_mod.ty_void;
                const dty = if (dv.async_spec != null) try self.types.makeAsync(self.arena, result) else result;
                const fid = self.next_func_id;
                self.next_func_id += 1;
                try sm.derives.append(self.arena, .{ .name = dv.name, .ty = dty, .has_ann = dv.type_ann != null, .span = m.span, .value = dv.value, .async_spec = dv.async_spec, .func_id = fid });
            },
            .fn_decl => |fd| {
                if (core.isReservedStoreMember(fd.name)) return self.failFmt(m.span, "store member '{s}' conflicts with reserved store method", .{fd.name});
                if (seen_members.contains(fd.name)) return self.failFmt(m.span, "duplicate store member '{s}'", .{fd.name});
                try seen_members.put(self.arena, fd.name, {});
                var ptypes: std.ArrayListUnmanaged(TypeId) = .empty;
                for (fd.params) |p| try ptypes.append(self.arena, try self.resolveType(p.type_expr));
                const pslice = try ptypes.toOwnedSlice(self.arena);
                const inner = try self.resolveReturnSig(fd.ret);
                const ret: types_mod.ReturnKind = if (fd.is_async) .{ .single = try self.types.makeTask(self.arena, inner) } else inner;
                const fid = self.next_func_id;
                self.next_func_id += 1;
                try sm.actions.append(self.arena, .{
                    .name = fd.name,
                    .func_id = fid,
                    .params = pslice,
                    .ret = ret,
                    .decl = fd,
                    .status = if (fd.is_async) .{
                        .field = try std.fmt.allocPrint(self.arena, "$action:{s}", .{fd.name}),
                        .ty = try self.types.makeActionStatus(self.arena),
                    } else null,
                });
            },
            .on_decl => |od| {
                const fid = self.next_func_id;
                self.next_func_id += 1;
                try sm.handlers.append(self.arena, .{ .func_id = fid, .triggers = od.triggers, .body = od.body, .span = m.span });
            },
            .invariant_decl => |inv| {
                const fid = self.next_func_id;
                self.next_func_id += 1;
                try sm.invariants.append(self.arena, .{ .label = inv.label, .span = m.span, .cond = inv.cond, .func_id = fid });
            },
        }
    }
    try self.store_map.put(self.arena, sd.name, sm);
    try self.store_order.append(self.arena, sd.name);
}

pub fn recordStoreDep(self: *LowerCtx, store_name: []const u8, field: []const u8) LowerError!void {
    const deps = self.cur_view_store_deps orelse return;
    var mask: u32 = effects.all;
    for (self.stores_ir.items) |store| {
        if (std.mem.eql(u8, store.name, store_name)) {
            mask = effects.maskOf(store.states, store.derives, field);
            for (store.actions) |action| {
                const status = action.status orelse continue;
                if (std.mem.eql(u8, status.field, field)) mask = status.mask;
            }
            break;
        }
    }
    for (deps.items) |*existing| {
        if (std.mem.eql(u8, existing.name, store_name)) {
            existing.mask |= mask;
            return;
        }
    }
    try deps.append(self.arena, .{ .name = store_name, .mask = mask });
}

pub fn recordEditorDep(self: *LowerCtx, kind: ir.EditorReadKind) void {
    const ed = self.cur_view_editor_deps orelse return;
    switch (kind) {
        .buffer => ed.buffer = true,
        .cursor => ed.cursor = true,
        .diagnostics => ed.diagnostics = true,
        .mode => ed.mode = true,
    }
}

pub fn lowerView(self: *LowerCtx, vm: *ViewMeta) LowerError!ir.ViewInfo {
    var configs_ir: std.ArrayListUnmanaged(ir.HostConfigVal) = .empty;
    for (vm.decl.host_configs) |hc| {
        const val = try self.lowerExpr(hc.value, null);
        try configs_ir.append(self.arena, .{ .name = hc.name, .value = val });
    }

    var states_ir: std.ArrayListUnmanaged(ir.StoreState) = .empty;
    for (vm.states.items) |st| {
        const init_ir = try self.lowerExpr(st.init, st.ty);
        if (!self.types.canAssign(st.ty, init_ir.ty)) {
            return self.failFmt(st.span, "view state '{s}' initial value type mismatch", .{st.name});
        }
        try states_ir.append(self.arena, .{
            .name = st.name,
            .line = self.lineOf(st.span),
            .init = init_ir,
        });
    }

    var store_deps: std.ArrayListUnmanaged(ir.StoreDependency) = .empty;
    var editor_deps: ir.EditorDeps = .{};

    const prev_view = self.cur_view;
    const prev_sd = self.cur_view_store_deps;
    const prev_ed = self.cur_view_editor_deps;
    const prev_hi = self.cur_view_has_input;
    self.cur_view = vm;
    self.cur_view_store_deps = &store_deps;
    self.cur_view_editor_deps = &editor_deps;
    self.cur_view_has_input = false;
    defer {
        self.cur_view = prev_view;
        self.cur_view_store_deps = prev_sd;
        self.cur_view_editor_deps = prev_ed;
        self.cur_view_has_input = prev_hi;
    }

    // Build `render($st, $props) -> $SvgNode`
    var fb = FnBuild{
        .id = vm.render_func_id,
        .name = vm.name,
        .line = self.lineOf(vm.decl.root.span),
        .end_line = self.endLineOf(vm.decl.root.span),
        .param_count = 2,
        .ret = .{ .single = self.ty_svg_node },
        .is_top_level = true,
        .uses_module = true,
    };
    try fb.pushScope(self.arena, false);
    const st_lid = try fb.allocLocal(self.arena, "$st", true);
    const props_lid = try fb.allocLocal(self.arena, "$props", true);
    try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });
    try fb.currentScope().vars.append(self.arena, .{ .name = "$props", .local_id = props_lid, .ty = self.ty_svg_node, .is_const = true });

    const prev_fn = self.cur_fn;
    self.cur_fn = &fb;
    defer self.cur_fn = prev_fn;

    var body_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    // Lower view-local consts & derives into render locals (evaluated fresh on each render)
    for (vm.decl.members) |m| {
        switch (m.kind) {
            .const_decl => |cd| {
                const exp: ?TypeId = if (cd.type_ann) |ta| try self.resolveType(ta) else null;
                const v_ir = try self.lowerExpr(cd.value, exp);
                const lid = try fb.allocLocal(self.arena, cd.name, true);
                try fb.currentScope().vars.append(self.arena, .{ .name = cd.name, .local_id = lid, .ty = exp orelse v_ir.ty, .is_const = true });
                try body_stmts.append(self.arena, .{ .line = self.lineOf(m.span), .kind = .{ .let_local = .{ .local_id = lid, .value = v_ir } } });
            },
            .derive_decl => |dv| {
                self.in_derive = true;
                defer self.in_derive = false;
                const exp: ?TypeId = if (dv.type_ann) |ta| try self.resolveType(ta) else null;
                const v_ir = try self.lowerExpr(dv.value, exp);
                if (exp) |et| {
                    if (!self.types.canAssign(et, v_ir.ty)) return self.failFmt(m.span, "derive '{s}' type mismatch", .{dv.name});
                }
                const lid = try fb.allocLocal(self.arena, dv.name, true);
                try fb.currentScope().vars.append(self.arena, .{ .name = dv.name, .local_id = lid, .ty = exp orelse v_ir.ty, .is_const = true });
                try body_stmts.append(self.arena, .{ .line = self.lineOf(m.span), .kind = .{ .let_local = .{ .local_id = lid, .value = v_ir } } });
            },
            else => {},
        }
    }

    // Lower root `<svg>` tree (state mutations forbidden during render!)
    self.allow_view_mutation = false;
    const root_ir = try self.lowerExpr(vm.decl.root, self.ty_svg_node);
    try body_stmts.append(self.arena, .{ .line = root_ir.line, .kind = .{ .return_one = root_ir } });
    _ = fb.popScope();

    self.functions.items[vm.render_func_id] = .{
        .id = fb.id,
        .name = fb.name,
        .line = fb.line,
        .end_line = fb.end_line,
        .param_count = 2,
        .locals = try fb.locals.toOwnedSlice(self.arena),
        .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
        .uses_module = true,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = true,
        .body = try body_stmts.toOwnedSlice(self.arena),
    };

    // Lower timers (each timer gets delay($st), optional when($st), and action($st) functions)
    var timers_ir: std.ArrayListUnmanaged(ir.ViewTimer) = .empty;
    for (vm.decl.members) |m| {
        switch (m.kind) {
            .timer_decl => |td| {
                const dfid = try self.lowerViewHelperExpr(vm, td.delay, types_mod.ty_number, false);
                const wfid: ?u32 = if (td.when_cond) |wc|
                    try self.lowerViewHelperExpr(vm, wc, types_mod.ty_bool, false)
                else
                    null;
                const afid = try self.lowerViewHelperBlock(vm, td.body, true);
                try timers_ir.append(self.arena, .{
                    .name = td.name,
                    .is_every = td.kind == .every,
                    .delay_func_id = dfid,
                    .when_func_id = wfid,
                    .action_func_id = afid,
                });
            },
            else => {},
        }
    }

    return .{
        .id = vm.id,
        .name = vm.name,
        .host_kind = switch (vm.host_kind) {
            .view => .view,
            .statusline => .statusline,
            .popup => .popup,
            .panel => .panel,
        },
        .is_exported = vm.is_exported,
        .host_configs = try configs_ir.toOwnedSlice(self.arena),
        .states = try states_ir.toOwnedSlice(self.arena),
        .timers = try timers_ir.toOwnedSlice(self.arena),
        .render_func_id = vm.render_func_id,
        .direct = try effects.project(self.arena, self.functions.items, self.functions.items[vm.render_func_id], switch (vm.host_kind) {
            .view => .view,
            .statusline => .statusline,
            .popup => .popup,
            .panel => .panel,
        }),
        .store_deps = try store_deps.toOwnedSlice(self.arena),
        .editor_deps = editor_deps,
        .has_input = self.cur_view_has_input,
    };
}

pub fn lowerViewHelperExpr(self: *LowerCtx, vm: *const ViewMeta, expr: *ast.Expr, expected: TypeId, allow_mut: bool) LowerError!u32 {
    _ = vm;
    const fid = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);

    var fb = FnBuild{
        .id = fid,
        .name = "$vhelper",
        .line = self.lineOf(expr.span),
        .end_line = self.endLineOf(expr.span),
        .param_count = 1,
        .ret = .{ .single = expected },
        .is_top_level = true,
        .uses_module = true,
    };
    try fb.pushScope(self.arena, false);
    const st_lid = try fb.allocLocal(self.arena, "$st", true);
    try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });

    const prev_fn = self.cur_fn;
    const prev_mut = self.allow_view_mutation;
    self.cur_fn = &fb;
    self.allow_view_mutation = allow_mut;
    defer {
        self.cur_fn = prev_fn;
        self.allow_view_mutation = prev_mut;
    }

    const e = try self.lowerExpr(expr, expected);
    if (!self.types.canAssign(expected, e.ty)) {
        return self.fail(expr.span, "timer expression type mismatch");
    }
    const ret_stmt = ir.Stmt{ .line = e.line, .kind = .{ .return_one = e } };
    _ = fb.popScope();

    self.functions.items[fid] = .{
        .id = fid,
        .name = "$vhelper",
        .line = fb.line,
        .end_line = fb.end_line,
        .param_count = 1,
        .locals = try fb.locals.toOwnedSlice(self.arena),
        .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
        .uses_module = true,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = true,
        .body = try self.arena.dupe(ir.Stmt, &.{ret_stmt}),
    };
    return fid;
}

pub fn lowerViewHelperBlock(self: *LowerCtx, vm: *const ViewMeta, blk: ast.Block, allow_mut: bool) LowerError!u32 {
    _ = vm;
    const fid = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);

    var fb = FnBuild{
        .id = fid,
        .name = "$vaction",
        .line = self.lineOf(blk.span),
        .end_line = self.endLineOf(blk.span),
        .param_count = 1,
        .ret = .void_ret,
        .is_top_level = true,
        .uses_module = true,
    };
    try fb.pushScope(self.arena, false);
    const st_lid = try fb.allocLocal(self.arena, "$st", true);
    try fb.currentScope().vars.append(self.arena, .{ .name = "$st", .local_id = st_lid, .ty = self.ty_svg_node, .is_const = true });

    const prev_fn = self.cur_fn;
    const prev_mut = self.allow_view_mutation;
    self.cur_fn = &fb;
    self.allow_view_mutation = allow_mut;
    defer {
        self.cur_fn = prev_fn;
        self.allow_view_mutation = prev_mut;
    }

    var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    for (blk.stmts) |s| try self.lowerStmt(s, &stmts);
    if (blk.tail) |t| {
        const te = try self.lowerDiscardedExpr(t);
        try stmts.append(self.arena, .{ .line = te.line, .kind = .{ .expr_stmt = te } });
    }
    try stmts.append(self.arena, .{ .line = fb.end_line, .kind = .return_void });
    _ = fb.popScope();

    self.functions.items[fid] = .{
        .id = fid,
        .name = "$vaction",
        .line = fb.line,
        .end_line = fb.end_line,
        .param_count = 1,
        .locals = try fb.locals.toOwnedSlice(self.arena),
        .upvalues = try fb.upvalues.toOwnedSlice(self.arena),
        .uses_module = true,
        .is_top_level = true,
        .ret_is_fallible = false,
        .ret_has_value = false,
        .body = try stmts.toOwnedSlice(self.arena),
    };
    return fid;
}

fn defineInstanceFields(self: *LowerCtx, sm: *StoreMeta, instance: TypeId) LowerError!void {
    var fields: std.ArrayListUnmanaged(types_mod.StructFieldDef) = .empty;
    for (sm.states.items) |s| try fields.append(self.arena, .{ .name = s.name, .ty = s.ty, .has_default = false });
    for (sm.derives.items) |d| try fields.append(self.arena, .{ .name = d.name, .ty = d.ty, .has_default = false });
    for (sm.actions.items) |action| {
        const ty = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = action.params, .ret = action.ret } });
        try fields.append(self.arena, .{ .name = action.name, .ty = ty, .has_default = false });
    }
    const callback = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = &.{}, .ret = .void_ret } });
    const subscribe = try self.types.intern(self.arena, .{ .fn_ty = .{
        .params = try self.arena.dupe(TypeId, &.{callback}),
        .ret = .{ .single = callback },
    } });
    try fields.append(self.arena, .{ .name = "subscribe", .ty = subscribe, .has_default = false });
    self.types.structs.items[self.types.get(instance).struct_ty].fields = try fields.toOwnedSlice(self.arena);
}

pub fn lowerStore(self: *LowerCtx, sm: *StoreMeta) LowerError!ir.StoreInfo {
    self.store_key = sm.key;
    defer self.store_key = null;
    var states_ir: std.ArrayListUnmanaged(ir.StoreState) = .empty;
    for (sm.states.items, 0..) |st, index| {
        const init_ir = try self.lowerExpr(st.init, st.ty);
        if (!self.types.canAssign(st.ty, init_ir.ty)) {
            return self.failFmt(st.span, "state '{s}' initial value type mismatch", .{st.name});
        }
        try states_ir.append(self.arena, .{
            .mask = if (index < 32) @as(u32, 1) << @intCast(index) else effects.all,
            .name = st.name,
            .line = self.lineOf(st.span),
            .init = init_ir,
        });
    }

    const prev_store = self.cur_store;
    self.cur_store = sm;
    defer self.cur_store = prev_store;

    // Lower derives and collect derive->derive dependency edges for DAG cycle detection + topo sort
    const num_derives = sm.derives.items.len;
    const dep_lists = try self.arena.alloc(std.ArrayListUnmanaged(usize), num_derives);
    for (dep_lists) |*dl| dl.* = .empty;

    for (sm.derives.items, 0..) |*dv, di| {
        if (dv.async_spec) |spec| {
            self.in_derive = true;
            defer self.in_derive = false;
            const source = sm.findState(dv.value.kind.ident) orelse return self.fail(dv.value.span, "async derive key must name a store state");
            if ((self.types.unwrapOptional(source.ty) orelse source.ty) != types_mod.ty_text)
                return self.fail(dv.value.span, "async derive key must be Text or Text?");
            const result = self.types.enums.items[self.types.get(dv.ty).enum_ty].async_value.?;
            const name = try std.fmt.allocPrint(self.arena, "$fetch_{s}_{s}", .{ sm.name, dv.name });
            const fetch = try async_pass.lowerAsyncFn(self, dv.func_id, name, &.{spec.param}, &.{types_mod.ty_text}, .{ .single = result }, spec.body);
            self.functions.items[dv.func_id] = fetch;
            continue;
        }
        self.in_derive = true;
        self.cur_derive_deps = &dep_lists[di];
        defer {
            self.in_derive = false;
            self.cur_derive_deps = null;
        }
        const d_block = ast.Block{
            .span = dv.value.span,
            .stmts = &.{},
            .tail = dv.value,
        };
        const d_ret: types_mod.ReturnKind = if (dv.has_ann) .{ .single = dv.ty } else blk: {
            // Infer derive type via temporary probe
            var probe_fb = FnBuild{
                .id = dv.func_id,
                .name = dv.name,
                .line = self.lineOf(dv.span),
                .end_line = self.endLineOf(dv.span),
                .param_count = 0,
                .ret = .void_ret,
                .is_top_level = true,
            };
            try probe_fb.pushScope(self.arena, false);
            const prev_fn = self.cur_fn;
            self.cur_fn = &probe_fb;
            const probe_e = try self.lowerExpr(dv.value, null);
            self.cur_fn = prev_fn;
            dv.ty = probe_e.ty;
            break :blk .{ .single = dv.ty };
        };
        const dfn = try self.lowerFn(dv.func_id, dv.name, &.{}, &.{}, d_ret, d_block, true, null);
        self.functions.items[dv.func_id] = dfn;
    }

    // Topological sort + cycle check on derives (0 = unvisited, 1 = visiting, 2 = visited)
    const colors = try self.arena.alloc(u8, num_derives);
    @memset(colors, 0);
    var topo_order: std.ArrayListUnmanaged(usize) = .empty;
    for (0..num_derives) |i| {
        if (colors[i] == 0) {
            try self.topoVisitDerive(sm, i, dep_lists, colors, &topo_order);
        }
    }
    var derives_ir: std.ArrayListUnmanaged(ir.StoreDerive) = .empty;
    var next_bit = states_ir.items.len;
    for (topo_order.items) |di| {
        const dv = sm.derives.items[di];
        if (dv.async_spec) |spec| {
            if (next_bit >= 32) return self.fail(dv.span, "async derive needs a free store field bit");
            try derives_ir.append(self.arena, .{
                .name = dv.name,
                .line = self.lineOf(dv.span),
                .func_id = dv.func_id,
                .read_mask = @as(u32, 1) << @intCast(next_bit),
                .async_spec = .{ .source = dv.value.kind.ident, .capacity = spec.capacity, .debounce = spec.debounce, .keep_previous = spec.keep_previous },
            });
            next_bit += 1;
            continue;
        }
        const info = effects.Analysis.analyze(states_ir.items, derives_ir.items, self.functions.items[dv.func_id]);
        try derives_ir.append(self.arena, .{
            .read_mask = info.reads,
            .name = dv.name,
            .line = self.lineOf(dv.span),
            .func_id = dv.func_id,
        });
    }

    if (sm.instance_ty) |instance| try defineInstanceFields(self, sm, instance);

    // Lower lifecycle & event handlers
    var handlers_ir: std.ArrayListUnmanaged(ir.StoreHandler) = .empty;
    for (sm.handlers.items) |h| {
        var triggers: std.ArrayListUnmanaged(ir.StoreTrigger) = .empty;
        for (h.triggers) |tr| {
            switch (tr) {
                .mount => try triggers.append(self.arena, .mount),
                .unmount => try triggers.append(self.arena, .unmount),
                .event_path => |ep| {
                    if (ep.qualifier) |q| {
                        if (std.mem.eql(u8, q, "editor")) {
                            const ek: ir.EditorEventKind = if (std.mem.eql(u8, ep.name, "buffer_changed"))
                                .buffer_changed
                            else if (std.mem.eql(u8, ep.name, "cursor_moved"))
                                .cursor_moved
                            else if (std.mem.eql(u8, ep.name, "diagnostics_changed"))
                                .diagnostics_changed
                            else
                                return self.failFmt(h.span, "unknown editor event 'editor.{s}'", .{ep.name});
                            try triggers.append(self.arena, .{ .editor_event = ek });
                        } else {
                            return self.failFmt(h.span, "unknown event qualifier '{s}'", .{q});
                        }
                    } else {
                        const em = self.extern_event_map.get(ep.name) orelse {
                            return self.failFmt(h.span, "unknown extern event '{s}'", .{ep.name});
                        };
                        try triggers.append(self.arena, .{ .extern_event = .{
                            .extern_id = em.extern_id,
                            .event_idx = em.event_idx,
                        } });
                    }
                },
            }
        }
        const hfn = try self.lowerFn(h.func_id, "$on", &.{}, &.{}, .void_ret, h.body, true, null);
        self.functions.items[h.func_id] = hfn;
        try handlers_ir.append(self.arena, .{
            .func_id = h.func_id,
            .triggers = try triggers.toOwnedSlice(self.arena),
        });
    }

    // Lower store actions
    var actions_ir: std.ArrayListUnmanaged(ir.StoreAction) = .empty;
    for (sm.actions.items) |ac| {
        if (ac.status) |status| {
            if (next_bit >= 32) return self.fail(ac.decl.body.span, "async action needs a free store field bit");
            const inner = self.types.get(ac.ret.single).task;
            const action = try async_pass.lowerAsyncFn(self, ac.func_id, ac.name, ac.decl.params, ac.params, inner, ac.decl.body);
            self.functions.items[ac.func_id] = action;
            try actions_ir.append(self.arena, .{
                .status = .{
                    .field = status.field,
                    .policy = @tagName(ac.decl.action_mode),
                    .mask = @as(u32, 1) << @intCast(next_bit),
                },
                .name = ac.name,
                .func_id = ac.func_id,
                .can_throw = false,
                .write_mask = 0,
            });
            next_bit += 1;
            continue;
        }
        const afn = try self.lowerFn(ac.func_id, ac.name, ac.decl.params, ac.params, ac.ret, ac.decl.body, true, null);
        self.functions.items[ac.func_id] = afn;
        const info = effects.Analysis.analyze(states_ir.items, derives_ir.items, afn);
        try actions_ir.append(self.arena, .{
            .can_throw = info.can_throw,
            .write_mask = info.writes,
            .name = ac.name,
            .func_id = ac.func_id,
        });
    }

    // Lower store invariants (checked in dev/test builds, erased to 0 bytes in release)
    var invariants_ir: std.ArrayListUnmanaged(ir.StoreInvariant) = .empty;
    for (sm.invariants.items, 0..) |inv, ii| {
        self.in_derive = true;
        defer self.in_derive = false;
        const iblk = ast.Block{ .span = inv.cond.span, .stmts = &.{}, .tail = inv.cond };
        const iname = try std.fmt.allocPrint(self.arena, "$inv_{d}", .{ii});
        const ifn = try self.lowerFn(inv.func_id, iname, &.{}, &.{}, .{ .single = types_mod.ty_bool }, iblk, true, null);
        self.functions.items[inv.func_id] = ifn;
        if (self.dev_checks) {
            const loc = try std.fmt.allocPrint(self.arena, "{s}:{d}", .{ self.filename, self.lineOf(inv.span) });
            try invariants_ir.append(self.arena, .{ .label = inv.label, .loc = loc, .func_id = inv.func_id });
        }
    }

    return .{
        .id = sm.id,
        .keyed = sm.key != null,
        .name = sm.name,
        .is_exported = sm.is_exported,
        .states = try states_ir.toOwnedSlice(self.arena),
        .derives = try derives_ir.toOwnedSlice(self.arena),
        .handlers = try handlers_ir.toOwnedSlice(self.arena),
        .actions = try actions_ir.toOwnedSlice(self.arena),
        .invariants = try invariants_ir.toOwnedSlice(self.arena),
    };
}

pub fn topoVisitDerive(
    self: *LowerCtx,
    sm: *const StoreMeta,
    idx: usize,
    dep_lists: []const std.ArrayListUnmanaged(usize),
    colors: []u8,
    out: *std.ArrayListUnmanaged(usize),
) LowerError!void {
    colors[idx] = 1;
    for (dep_lists[idx].items) |dep| {
        if (colors[dep] == 1) {
            return self.failFmt(sm.derives.items[idx].span, "cyclic derive dependency involving '{s}'", .{sm.derives.items[dep].name});
        }
        if (colors[dep] == 0) {
            try self.topoVisitDerive(sm, dep, dep_lists, colors, out);
        }
    }
    colors[idx] = 2;
    try out.append(self.arena, idx);
}
