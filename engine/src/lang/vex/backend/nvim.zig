const std = @import("std");
const ir = @import("../ir.zig");
const rt_mod = @import("runtime.zig");

pub const BundleEntry = struct {
    name: []const u8,
    module: *const ir.Module,
};

pub fn emit(allocator: std.mem.Allocator, mod: *const ir.Module, views_mod: ?*const ir.Module) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();

    var em = LuaEmitter{
        .allocator = allocator,
        .w = &out.writer,
        .mod = mod,
        .views_mod = views_mod,
    };
    try em.emitModule();
    return out.toOwnedSlice();
}

pub fn emitBundle(allocator: std.mem.Allocator, entries: []const BundleEntry, views_mod: ?*const ir.Module) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("local _hosts = {}\nlocal _BUNDLE = { __vex_hosts = _hosts }\n");
    if (views_mod) |vm| {
        try w.writeAll("local _VEX_VIEWS = (function()\n");
        var vem = LuaEmitter{ .allocator = allocator, .w = w, .mod = vm };
        try vem.emitModule();
        try w.writeAll("end)()\n");
    }
    if (try rt_mod.buildBundleFactory(allocator, entries)) |factory| {
        defer allocator.free(factory);
        try w.writeAll("local _newModule = (function()\n");
        try w.writeAll(factory);
        try w.writeAll("end)()\n");
    }
    for (entries) |ent| {
        if (views_mod != null and std.mem.eql(u8, ent.name, "hosts.nvim.view")) {
            try w.writeAll("_BUNDLE[");
            try writeLuaString(w, ent.name);
            try w.writeAll("] = _VEX_VIEWS\n");
            continue;
        }
        try w.writeAll("_BUNDLE[");
        try writeLuaString(w, ent.name);
        try w.writeAll("] = (function(_M)\n");
        var em = LuaEmitter{ .allocator = allocator, .w = w, .mod = ent.module, .bundled = true };
        try em.emitModule();
        try w.writeAll("end)(");
        if (rt_mod.needsRuntime(ent.module)) {
            try w.writeAll("_newModule(");
            try writeLuaString(w, ent.name);
            if (rt_mod.needsViews(ent.module)) try w.writeAll(", _VEX_VIEWS.attach_views");
            try w.writeAll(")");
        } else try w.writeAll("{}");
        try w.writeAll(")\n");
        for (ent.module.views) |view| {
            if (!view.is_exported or view.host_kind == .view) continue;
            try w.writeAll("_hosts[#_hosts+1] = _BUNDLE[");
            try writeLuaString(w, ent.name);
            try w.writeAll("][");
            try writeLuaString(w, view.name);
            try w.writeAll("]\n");
        }
    }
    try w.writeAll("return _BUNDLE\n");
    return out.toOwnedSlice();
}

const LuaEmitter = struct {
    allocator: std.mem.Allocator,
    w: *std.Io.Writer,
    mod: *const ir.Module,
    views_mod: ?*const ir.Module = null,
    bundled: bool = false,
    indent: usize = 0,
    next_tmp: u32 = 0,
    next_label: u32 = 0,
    loop_labels: [32]u32 = undefined,
    loop_depth: usize = 0,
    cur_fn: ?*const ir.Function = null,

    fn freshTmp(self: *LuaEmitter) u32 {
        const id = self.next_tmp;
        self.next_tmp += 1;
        return id;
    }

    fn writeIndent(self: *LuaEmitter) !void {
        for (0..self.indent) |_| try self.w.writeAll("  ");
    }

    fn emitModule(self: *LuaEmitter) !void {
        if (!self.bundled) try self.w.writeAll("local _M = {}\n");
        try self.w.writeAll(
            \\local function _v_get(t, i, loc)
            \\  if not (i == i and i >= 0 and i < #t and i % 1 == 0) then error("list index out of bounds at " .. loc) end
            \\  return t[i + 1]
            \\end
            \\local function _v_set(t, i, v, loc)
            \\  if not (i == i and i >= 0 and i < #t and i % 1 == 0) then error("list index out of bounds at " .. loc) end
            \\  t[i + 1] = v
            \\end
            \\local function _v_opt(t, i)
            \\  if not (i == i and i >= 0 and i < #t and i % 1 == 0) then return nil end
            \\  return t[i + 1]
            \\end
            \\local function _v_map_set(t, k, v, is_num, loc)
            \\  if is_num and k ~= k then error("NaN Map key at " .. loc) end
            \\  t[k] = v
            \\end
            \\local function _v_slice(t, s, e)
            \\  if s < 0 then s = 0 end
            \\  if e > #t then e = #t end
            \\  local out = {}
            \\  local n = 1
            \\  for i = s + 1, e do
            \\    out[n] = t[i]
            \\    n = n + 1
            \\  end
            \\  return out
            \\end
            \\
        );

        if (!self.bundled and rt_mod.needsRuntime(self.mod)) {
            const rt_src = try rt_mod.buildRuntimeLua(self.allocator, self.mod);
            defer self.allocator.free(rt_src);
            try self.w.writeAll("_M.__rt = (function()\n");
            try self.w.writeAll(rt_src);
            try self.w.writeAll("end)()\n");
            if (rt_mod.needsViews(self.mod)) {
                if (self.views_mod) |vm| {
                    try self.w.writeAll("local _VEX_VIEWS = (function()\n");
                    var vem = LuaEmitter{ .allocator = self.allocator, .w = self.w, .mod = vm };
                    try vem.emitModule();
                    try self.w.writeAll("end)()\n_VEX_VIEWS.attach_views(_M.__rt)\n");
                }
            }
        }

        for (self.mod.bindings, 0..) |binding, index| {
            var parts = std.mem.splitScalar(u8, binding.target, '.');
            try self.w.print("local _v_bind{d} = {s}", .{ index, parts.first() });
            while (parts.next()) |segment| {
                try self.w.writeByte('[');
                try writeLuaString(self.w, segment);
                try self.w.writeByte(']');
            }
            try self.w.writeByte('[');
            try writeLuaString(self.w, binding.symbol);
            try self.w.writeAll("]\n");
        }

        const is_special_fn = try self.allocator.alloc(bool, self.mod.functions.len);
        defer self.allocator.free(is_special_fn);
        @memset(is_special_fn, false);
        for (self.mod.stores) |st| {
            for (st.derives) |d| is_special_fn[d.func_id] = true;
            for (st.handlers) |h| is_special_fn[h.func_id] = true;
            for (st.actions) |ac| is_special_fn[ac.func_id] = true;
        }
        for (self.mod.views) |vw| {
            is_special_fn[vw.render_func_id] = true;
            for (vw.timers) |td| {
                is_special_fn[td.delay_func_id] = true;
                if (td.when_func_id) |wf| is_special_fn[wf] = true;
                is_special_fn[td.action_func_id] = true;
            }
        }

        for (self.mod.functions) |*f| {
            if (!f.is_top_level or is_special_fn[f.id]) continue;
            try self.w.writeAll("_M[");
            try writeLuaString(self.w, f.name);
            try self.w.writeAll("] = ");
            try self.emitFunctionExpr(f);
            try self.w.writeAll("\n");
        }

        for (self.mod.consts) |c| {
            const r = try self.emitExpr(c.value);
            try self.w.writeAll("_M[");
            try writeLuaString(self.w, c.name);
            try self.w.print("] = _t{d}\n", .{r});
        }

        for (self.mod.stores) |st| {
            const init_r = self.freshTmp();
            try self.w.print("local _t{d} = {{}}\n", .{init_r});
            for (st.states) |sf| {
                const vr = try self.emitExpr(sf.init);
                try self.w.print("_t{d}[", .{init_r});
                try writeLuaString(self.w, sf.name);
                try self.w.print("] = _t{d}\n", .{vr});
            }
            const der_r = self.freshTmp();
            try self.w.print("local _t{d} = {{\n", .{der_r});
            for (st.derives) |dv| {
                try self.w.writeAll("  { name = ");
                try writeLuaString(self.w, dv.name);
                try self.w.writeAll(", fn = ");
                try self.emitFunctionExpr(&self.mod.functions[dv.func_id]);
                try self.w.writeAll(" },\n");
            }
            try self.w.writeAll("}\n");

            const hdl_r = self.freshTmp();
            try self.w.print("local _t{d} = {{\n", .{hdl_r});
            for (st.handlers) |hd| {
                try self.w.writeAll("  { fn = ");
                try self.emitFunctionExpr(&self.mod.functions[hd.func_id]);
                try self.w.writeAll(", triggers = { ");
                for (hd.triggers, 0..) |tr, ti| {
                    if (ti > 0) try self.w.writeAll(", ");
                    switch (tr) {
                        .mount => try self.w.writeAll("{ kind = \"mount\" }"),
                        .unmount => try self.w.writeAll("{ kind = \"unmount\" }"),
                        .editor_event => |ek| try self.w.print("{{ kind = \"editor\", event = \"{s}\" }}", .{@tagName(ek)}),
                        .extern_event => |ee| {
                            const ev = self.mod.externs[ee.extern_id].events[ee.event_idx];
                            try self.w.print("{{ kind = \"extern\", extern_id = {d}, sub_fn = ", .{ee.extern_id});
                            try writeLuaString(self.w, ev.subscribe_fn);
                            try self.w.writeAll(", sub_args = { ");
                            for (ev.subscribe_args, 0..) |sa, sai| {
                                if (sai > 0) try self.w.writeAll(", ");
                                switch (sa.kind) {
                                    .string => |s| try writeLuaString(self.w, s),
                                    .number => |n| try self.w.print("{d}", .{n}),
                                    .bool_lit => |b| try self.w.writeAll(if (b) "true" else "false"),
                                    else => try self.w.writeAll("nil"),
                                }
                            }
                            try self.w.writeAll(" } }");
                        },
                    }
                }
                try self.w.writeAll(" } },\n");
            }
            try self.w.writeAll("}\n");

            const act_r = self.freshTmp();
            try self.w.print("local _t{d} = {{\n", .{act_r});
            for (st.actions) |ac| {
                try self.w.writeAll("  [");
                try writeLuaString(self.w, ac.name);
                try self.w.writeAll("] = ");
                try self.emitFunctionExpr(&self.mod.functions[ac.func_id]);
                try self.w.writeAll(",\n");
            }
            try self.w.writeAll("}\n");

            try self.w.writeAll("_M.__rt.create_store(_M, ");
            try writeLuaString(self.w, st.name);
            try self.w.print(", _t{d}, _t{d}, _t{d}, _t{d}, ", .{ init_r, der_r, hdl_r, act_r });
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();
            const metadata = try rt_mod.storeMetadata(arena.allocator(), st);
            try metadata.write(self.w);
            try self.w.writeAll(")\n");
        }

        for (self.mod.views) |vw| {
            if (vw.direct) |direct| {
                for (direct.handlers) |*hf| {
                    try self.w.writeAll("_M[");
                    try writeLuaString(self.w, hf.name);
                    try self.w.writeAll("] = ");
                    try self.emitFunctionExpr(hf);
                    try self.w.writeByte('\n');
                }
            }
            const st_r = self.freshTmp();
            try self.w.print("local _t{d} = {{}}\n", .{st_r});
            for (vw.states) |sf| {
                const vr = try self.emitExpr(sf.init);
                try self.w.print("_t{d}[", .{st_r});
                try writeLuaString(self.w, sf.name);
                try self.w.print("] = _t{d}\n", .{vr});
            }
            const hc_r = self.freshTmp();
            try self.w.print("local _t{d} = {{}}\n", .{hc_r});
            for (vw.host_configs) |hc| {
                const vr = try self.emitExpr(hc.value);
                try self.w.print("_t{d}[", .{hc_r});
                try writeLuaString(self.w, hc.name);
                try self.w.print("] = _t{d}\n", .{vr});
            }
            try self.w.writeAll("_M.__rt.create_view(_M, {\n  name = ");
            try writeLuaString(self.w, vw.name);
            try self.w.print(",\n  host_kind = \"{s}\",\n  init_state = _t{d},\n  host_configs = _t{d},\n  store_deps = ", .{
                @tagName(vw.host_kind),
                st_r,
                hc_r,
            });
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();
            const metadata = try rt_mod.viewMetadata(arena.allocator(), vw.store_deps);
            try metadata.write(self.w);
            try self.w.print(",\n  editor_deps = {{ buffer = {s}, cursor = {s}, diagnostics = {s}, mode = {s} }},\n  render = ", .{
                if (vw.editor_deps.buffer) "true" else "false",
                if (vw.editor_deps.cursor) "true" else "false",
                if (vw.editor_deps.diagnostics) "true" else "false",
                if (vw.editor_deps.mode) "true" else "false",
            });
            try self.emitFunctionExpr(&self.mod.functions[vw.render_func_id]);
            if (vw.direct) |direct| {
                try self.w.writeAll(",\n  direct = ");
                try self.emitFunctionExpr(&direct.function);
                try self.w.writeAll(",\n  colors = ");
                const colors = try rt_mod.colorMetadata(arena.allocator(), direct.colors);
                try colors.write(self.w);
            }
            try self.w.writeAll(",\n  timers = {\n");
            for (vw.timers) |td| {
                try self.w.writeAll("    { name = ");
                try writeLuaString(self.w, td.name);
                try self.w.print(", is_every = {s}, delay_fn = ", .{if (td.is_every) "true" else "false"});
                try self.emitFunctionExpr(&self.mod.functions[td.delay_func_id]);
                if (td.when_func_id) |wf| {
                    try self.w.writeAll(", when_fn = ");
                    try self.emitFunctionExpr(&self.mod.functions[wf]);
                }
                try self.w.writeAll(", action_fn = ");
                try self.emitFunctionExpr(&self.mod.functions[td.action_func_id]);
                try self.w.writeAll(" },\n");
            }
            try self.w.writeAll("  },\n})\n");
        }

        try self.w.writeAll("local _E = {}\n");
        for (self.mod.exports) |exp| {
            try self.w.writeAll("_E[");
            try writeLuaString(self.w, exp.name);
            try self.w.writeAll("] = _M[");
            try writeLuaString(self.w, exp.name);
            try self.w.writeAll("]\n");
        }
        if (self.mod.tests.len > 0) {
            try self.w.writeAll("_E[\"__vex_tests\"] = {\n");
            for (self.mod.tests) |t| {
                try self.w.writeAll("  { name = ");
                try writeLuaString(self.w, t.name);
                try self.w.print(", line = {d}, fn = _M[", .{t.line});
                try writeLuaString(self.w, self.mod.functions[t.func_id].name);
                try self.w.writeAll("] },\n");
            }
            try self.w.writeAll("}\n");
        }
        try self.w.writeAll("return _E\n");
    }

    fn emitFunctionExpr(self: *LuaEmitter, f: *const ir.Function) !void {
        const prev_fn = self.cur_fn;
        self.cur_fn = f;
        defer self.cur_fn = prev_fn;

        try self.w.writeAll("function(");
        for (0..f.param_count) |pi| {
            if (pi > 0) try self.w.writeAll(", ");
            try self.w.print("_l{d}_{d}", .{ f.id, pi });
        }
        try self.w.writeAll(")\n");
        self.indent += 1;

        // Pre-declare non-param locals that aren't loop-captured inside the body
        for (f.locals[f.param_count..]) |loc| {
            if (loc.is_captured) continue;
            try self.writeIndent();
            try self.w.print("local _l{d}_{d}\n", .{ f.id, loc.id });
        }

        for (f.body) |s| try self.emitStmt(s);

        self.indent -= 1;
        try self.writeIndent();
        try self.w.writeAll("end");
    }

    fn localName(self: *const LuaEmitter, local_id: u32) struct { u32, u32 } {
        return .{ self.cur_fn.?.id, local_id };
    }

    fn writeLocal(self: *LuaEmitter, local_id: u32) !void {
        const pair = self.localName(local_id);
        try self.w.print("_l{d}_{d}", .{ pair[0], pair[1] });
    }

    fn writeUpval(self: *LuaEmitter, uv_idx: u32) !void {
        const f = self.cur_fn.?;
        const uv = f.upvalues[uv_idx];
        // Locate enclosing function that defines this upvalue
        var target_fn = self.findParentFn(f.id);
        var cur_uv = uv;
        while (!cur_uv.is_local) {
            cur_uv = target_fn.upvalues[cur_uv.index];
            target_fn = self.findParentFn(target_fn.id);
        }
        try self.w.print("_l{d}_{d}", .{ target_fn.id, cur_uv.index });
    }

    fn findParentFn(self: *const LuaEmitter, child_id: u32) *const ir.Function {
        for (self.mod.functions) |*f| {
            if (fnContainsClosure(f.body, child_id)) return f;
        }
        return &self.mod.functions[0];
    }

    fn emitStmt(self: *LuaEmitter, s: ir.Stmt) !void {
        const f = self.cur_fn.?;
        switch (s.kind) {
            .let_local => |ll| if (f.locals[ll.local_id].is_captured) {
                try self.writeIndent();
                try self.w.writeAll("local ");
                try self.writeLocal(ll.local_id);
                try self.w.writeByte('\n');
            },
            .let_pair => |lp| {
                if (lp.val_local) |vl| if (f.locals[vl].is_captured) {
                    try self.writeIndent();
                    try self.w.writeAll("local ");
                    try self.writeLocal(vl);
                    try self.w.writeByte('\n');
                };
                if (lp.err_local) |el| if (f.locals[el].is_captured) {
                    try self.writeIndent();
                    try self.w.writeAll("local ");
                    try self.writeLocal(el);
                    try self.w.writeByte('\n');
                };
            },
            else => {},
        }
        const scoped = switch (s.kind) {
            .return_void, .return_one, .return_pair, .break_stmt, .continue_stmt, .block => false,
            else => true,
        };
        if (scoped) {
            try self.writeIndent();
            try self.w.writeAll("do\n");
            self.indent += 1;
        }
        switch (s.kind) {
            .let_local => |ll| {
                const r = try self.emitExpr(ll.value);
                try self.writeIndent();
                try self.writeLocal(ll.local_id);
                try self.w.print(" = _t{d}\n", .{r});
            },
            .let_pair => |lp| {
                const tv = self.freshTmp();
                const te = self.freshTmp();
                try self.emitCallAssign(lp.call, tv, te, s.line);
                if (lp.val_local) |vl| {
                    try self.writeIndent();
                    try self.writeLocal(vl);
                    try self.w.print(" = _t{d}\n", .{tv});
                }
                if (lp.err_local) |el| {
                    try self.writeIndent();
                    try self.writeLocal(el);
                    try self.w.print(" = _t{d}\n", .{te});
                }
            },
            .set_local => |sl| {
                const r = try self.emitExpr(sl.value);
                try self.writeIndent();
                try self.writeLocal(sl.local_id);
                try self.w.print(" = _t{d}\n", .{r});
            },
            .set_upval => |su| {
                const r = try self.emitExpr(su.value);
                try self.writeIndent();
                try self.writeUpval(su.upval_idx);
                try self.w.print(" = _t{d}\n", .{r});
            },
            .set_field => |sf| {
                const obj = try self.emitExpr(sf.object);
                const val = try self.emitExpr(sf.value);
                try self.writeIndent();
                try self.w.print("_t{d}[", .{obj});
                try writeLuaString(self.w, sf.field);
                try self.w.print("] = _t{d}\n", .{val});
            },
            .set_list_idx => |sli| {
                const lst = try self.emitExpr(sli.list);
                const idx = try self.emitExpr(sli.index);
                const val = try self.emitExpr(sli.value);
                try self.writeIndent();
                try self.w.print("_v_set(_t{d}, _t{d}, _t{d}, ", .{ lst, idx, val });
                try self.writeLocString(s.line);
                try self.w.writeAll(")\n");
            },
            .set_map_idx => |smi| {
                const mp = try self.emitExpr(smi.map);
                const k = try self.emitExpr(smi.key);
                const val = try self.emitExpr(smi.value);
                try self.writeIndent();
                try self.w.print("_v_map_set(_t{d}, _t{d}, _t{d}, {s}, ", .{
                    mp,
                    k,
                    val,
                    if (smi.key_is_number) "true" else "false",
                });
                try self.writeLocString(s.line);
                try self.w.writeAll(")\n");
            },
            .list_push => |lp| {
                const lst = try self.emitExpr(lp.list);
                const val = try self.emitExpr(lp.value);
                try self.writeIndent();
                try self.w.print("_t{d}[#_t{d} + 1] = _t{d}\n", .{ lst, lst, val });
            },
            .store_set => |ss| {
                const val = try self.emitExpr(ss.value);
                try self.writeIndent();
                try self.w.writeAll("_M[");
                try writeLuaString(self.w, ss.store_name);
                try self.w.writeAll("]._set(");
                try writeLuaString(self.w, ss.field);
                try self.w.print(", _t{d})\n", .{val});
            },
            .view_state_set => |vs| {
                const st_r = try self.emitExpr(vs.state_obj);
                const val = try self.emitExpr(vs.value);
                try self.writeIndent();
                try self.w.print("_t{d}._set(", .{st_r});
                try writeLuaString(self.w, vs.field);
                try self.w.print(", _t{d})\n", .{val});
            },
            .expr_stmt => |e| {
                _ = try self.emitExpr(e);
            },
            .return_void => {
                try self.writeIndent();
                try self.w.writeAll("return\n");
            },
            .return_one => |e| {
                const r = try self.emitExpr(e);
                try self.writeIndent();
                try self.w.print("return _t{d}\n", .{r});
            },
            .return_pair => |rp| {
                const r1 = try self.emitExpr(rp.first);
                const r2 = try self.emitExpr(rp.second);
                try self.writeIndent();
                try self.w.print("return _t{d}, _t{d}\n", .{ r1, r2 });
            },
            .if_stmt => |ifs| {
                const cr = try self.emitExpr(ifs.cond);
                try self.writeIndent();
                try self.w.print("if _t{d} then\n", .{cr});
                self.indent += 1;
                for (ifs.then_stmts) |ts| try self.emitStmt(ts);
                self.indent -= 1;
                if (ifs.else_stmts.len > 0) {
                    try self.writeIndent();
                    try self.w.writeAll("else\n");
                    self.indent += 1;
                    for (ifs.else_stmts) |es| try self.emitStmt(es);
                    self.indent -= 1;
                }
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .while_stmt => |ws| {
                const lbl = self.next_label;
                self.next_label += 1;
                self.loop_labels[self.loop_depth] = lbl;
                self.loop_depth += 1;
                defer self.loop_depth -= 1;

                try self.writeIndent();
                try self.w.writeAll("while true do\n");
                self.indent += 1;
                const cr = try self.emitExpr(ws.cond);
                try self.writeIndent();
                try self.w.print("if not _t{d} then break end\n", .{cr});
                for (ws.body) |bs| try self.emitStmt(bs);
                try self.writeIndent();
                try self.w.print("::_cont_{d}::\n", .{lbl});
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .for_range => |fr| {
                const lbl = self.next_label;
                self.next_label += 1;
                self.loop_labels[self.loop_depth] = lbl;
                self.loop_depth += 1;
                defer self.loop_depth -= 1;

                const sr = try self.emitExpr(fr.start);
                const er = try self.emitExpr(fr.end_val);
                const iv = self.freshTmp();
                try self.writeIndent();
                if (fr.inclusive) {
                    try self.w.print("for _t{d} = _t{d}, _t{d} do\n", .{ iv, sr, er });
                } else {
                    try self.w.print("for _t{d} = _t{d}, _t{d} - 1 do\n", .{ iv, sr, er });
                }
                self.indent += 1;
                try self.writeIndent();
                if (f.locals[fr.idx_local].is_captured) try self.w.writeAll("local ");
                try self.writeLocal(fr.idx_local);
                try self.w.print(" = _t{d}\n", .{iv});
                for (fr.body) |bs| try self.emitStmt(bs);
                try self.writeIndent();
                try self.w.print("::_cont_{d}::\n", .{lbl});
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .for_list => |fl| {
                const lbl = self.next_label;
                self.next_label += 1;
                self.loop_labels[self.loop_depth] = lbl;
                self.loop_depth += 1;
                defer self.loop_depth -= 1;

                const lr = try self.emitExpr(fl.list);
                const iv = self.freshTmp();
                try self.writeIndent();
                try self.w.print("for _t{d} = 1, #_t{d} do\n", .{ iv, lr });
                self.indent += 1;
                if (fl.idx_local) |il| {
                    try self.writeIndent();
                    if (f.locals[il].is_captured) try self.w.writeAll("local ");
                    try self.writeLocal(il);
                    try self.w.print(" = _t{d} - 1\n", .{iv});
                }
                try self.writeIndent();
                if (f.locals[fl.item_local].is_captured) try self.w.writeAll("local ");
                try self.writeLocal(fl.item_local);
                try self.w.print(" = _t{d}[_t{d}]\n", .{ lr, iv });
                for (fl.body) |bs| try self.emitStmt(bs);
                try self.writeIndent();
                try self.w.print("::_cont_{d}::\n", .{lbl});
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .for_map => |fm| {
                const lbl = self.next_label;
                self.next_label += 1;
                self.loop_labels[self.loop_depth] = lbl;
                self.loop_depth += 1;
                defer self.loop_depth -= 1;

                const mr = try self.emitExpr(fm.map);
                const kv = self.freshTmp();
                const vv = self.freshTmp();
                try self.writeIndent();
                try self.w.print("for _t{d}, _t{d} in next, _t{d} do\n", .{ kv, vv, mr });
                self.indent += 1;
                try self.writeIndent();
                if (f.locals[fm.key_local].is_captured) try self.w.writeAll("local ");
                try self.writeLocal(fm.key_local);
                try self.w.print(" = _t{d}\n", .{kv});
                try self.writeIndent();
                if (f.locals[fm.val_local].is_captured) try self.w.writeAll("local ");
                try self.writeLocal(fm.val_local);
                try self.w.print(" = _t{d}\n", .{vv});
                for (fm.body) |bs| try self.emitStmt(bs);
                try self.writeIndent();
                try self.w.print("::_cont_{d}::\n", .{lbl});
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .break_stmt => {
                try self.writeIndent();
                try self.w.writeAll("break\n");
            },
            .continue_stmt => {
                try self.writeIndent();
                try self.w.print("goto _cont_{d}\n", .{self.loop_labels[self.loop_depth - 1]});
            },
            .block => |blk| {
                try self.writeIndent();
                try self.w.writeAll("do\n");
                self.indent += 1;
                for (blk.stmts) |bs| try self.emitStmt(bs);
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
        }
        if (scoped) {
            self.indent -= 1;
            try self.writeIndent();
            try self.w.writeAll("end\n");
        }
    }

    fn emitExpr(self: *LuaEmitter, e: *const ir.Expr) anyerror!u32 {
        const dst = self.freshTmp();
        switch (e.kind) {
            .number => |n| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {d}\n", .{ dst, n });
            },
            .string => |s| {
                try self.writeIndent();
                try self.w.print("local _t{d} = ", .{dst});
                try writeLuaString(self.w, s);
                try self.w.writeAll("\n");
            },
            .bool_lit => |b| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {s}\n", .{ dst, if (b) "true" else "false" });
            },
            .none_lit => {
                try self.writeIndent();
                try self.w.print("local _t{d} = nil\n", .{dst});
            },
            .local => |lid| {
                try self.writeIndent();
                try self.w.print("local _t{d} = ", .{dst});
                try self.writeLocal(lid);
                try self.w.writeAll("\n");
            },
            .upval => |uv| {
                try self.writeIndent();
                try self.w.print("local _t{d} = ", .{dst});
                try self.writeUpval(uv);
                try self.w.writeAll("\n");
            },
            .module_get => |name| {
                try self.writeIndent();
                try self.w.print("local _t{d} = _M[", .{dst});
                try writeLuaString(self.w, name);
                try self.w.writeAll("]\n");
            },
            .unary => |u| {
                const r = try self.emitExpr(u.operand);
                try self.writeIndent();
                if (u.op == .neg) {
                    try self.w.print("local _t{d} = -(_t{d})\n", .{ dst, r });
                } else {
                    try self.w.print("local _t{d} = not _t{d}\n", .{ dst, r });
                }
            },
            .binary => |b| {
                if (b.op == .and_op or b.op == .or_op) {
                    const lr = try self.emitExpr(b.lhs);
                    try self.writeIndent();
                    try self.w.print("local _t{d} = _t{d}\n", .{ dst, lr });
                    try self.writeIndent();
                    if (b.op == .and_op) {
                        try self.w.print("if _t{d} then\n", .{dst});
                    } else {
                        try self.w.print("if not _t{d} then\n", .{dst});
                    }
                    self.indent += 1;
                    const rr = try self.emitExpr(b.rhs);
                    try self.writeIndent();
                    try self.w.print("_t{d} = _t{d}\n", .{ dst, rr });
                    self.indent -= 1;
                    try self.writeIndent();
                    try self.w.writeAll("end\n");
                } else {
                    const lr = try self.emitExpr(b.lhs);
                    const rr = try self.emitExpr(b.rhs);
                    const op_s: []const u8 = switch (b.op) {
                        .eq => "==",
                        .ne => "~=",
                        .lt => "<",
                        .le => "<=",
                        .gt => ">",
                        .ge => ">=",
                        .add => "+",
                        .sub => "-",
                        .mul => "*",
                        .div => "/",
                        .mod => "%",
                        else => unreachable,
                    };
                    try self.writeIndent();
                    try self.w.print("local _t{d} = _t{d} {s} _t{d}\n", .{ dst, lr, op_s, rr });
                }
            },
            .struct_eq => |se| {
                const sdef = &self.mod.structs[se.struct_idx];
                const lr = try self.emitExpr(se.lhs);
                const rr = try self.emitExpr(se.rhs);
                try self.writeIndent();
                try self.w.print("local _t{d} = true\n", .{dst});
                for (sdef.fields) |f| {
                    try self.writeIndent();
                    try self.w.print("if _t{d} and _t{d}[", .{ dst, lr });
                    try writeLuaString(self.w, f.name);
                    try self.w.print("] ~= _t{d}[", .{rr});
                    try writeLuaString(self.w, f.name);
                    try self.w.print("] then _t{d} = false end\n", .{dst});
                }
                if (se.negate) {
                    try self.writeIndent();
                    try self.w.print("_t{d} = not _t{d}\n", .{ dst, dst });
                }
            },
            .enum_eq => |ee| {
                const edef = &self.mod.enums[ee.enum_idx];
                const lr = try self.emitExpr(ee.lhs);
                const rr = try self.emitExpr(ee.rhs);
                try self.writeIndent();
                try self.w.print("local _t{d} = (_t{d} == _t{d})\n", .{ dst, lr, rr });
                try self.writeIndent();
                try self.w.print("if not _t{d} and type(_t{d}) == 'table' and type(_t{d}) == 'table' and _t{d}._tag == _t{d}._tag then\n", .{ dst, lr, rr, lr, rr });
                self.indent += 1;
                for (edef.variants) |v| {
                    if (v.fields.len == 0) continue;
                    try self.writeIndent();
                    try self.w.print("if _t{d}._tag == {d} then\n", .{ lr, v.tag });
                    self.indent += 1;
                    try self.writeIndent();
                    try self.w.print("_t{d} = true\n", .{dst});
                    for (v.fields) |vf| {
                        try self.writeIndent();
                        try self.w.print("if _t{d}[", .{lr});
                        try writeLuaString(self.w, vf.name);
                        try self.w.print("] ~= _t{d}[", .{rr});
                        try writeLuaString(self.w, vf.name);
                        try self.w.print("] then _t{d} = false end\n", .{dst});
                    }
                    self.indent -= 1;
                    try self.writeIndent();
                    try self.w.writeAll("end\n");
                }
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
                if (ee.negate) {
                    try self.writeIndent();
                    try self.w.print("_t{d} = not _t{d}\n", .{ dst, dst });
                }
            },
            .coalesce => |c| {
                const lr = try self.emitExpr(c.lhs);
                try self.writeIndent();
                try self.w.print("local _t{d} = _t{d}\n", .{ dst, lr });
                try self.writeIndent();
                try self.w.print("if _t{d} == nil then\n", .{dst});
                self.indent += 1;
                const rr = try self.emitExpr(c.rhs);
                try self.writeIndent();
                try self.w.print("_t{d} = _t{d}\n", .{ dst, rr });
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .try_expr => |te| {
                const ret_c: u8 = switch (te.call.kind) {
                    .call => |c| c.ret_count,
                    .extern_call => |ec| ec.ret_count,
                    .extern_method_call => |em| em.ret_count,
                    .store_action_call => |sc| sc.ret_count,
                    else => 2,
                };
                const err_r = self.freshTmp();
                if (ret_c == 2) {
                    try self.emitCallAssign(te.call, dst, err_r, e.line);
                } else {
                    try self.writeIndent();
                    try self.w.print("local _t{d} = nil\n", .{dst});
                    try self.emitCallAssign(te.call, err_r, null, e.line);
                }
                try self.writeIndent();
                try self.w.print("if _t{d} ~= nil then\n", .{err_r});
                self.indent += 1;
                for (te.defers) |ds| try self.emitStmt(ds);
                try self.writeIndent();
                if (te.ret_has_value) {
                    try self.w.print("return nil, _t{d}\n", .{err_r});
                } else {
                    try self.w.print("return _t{d}\n", .{err_r});
                }
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .try_catch => |tc| {
                const ok_r = self.freshTmp();
                const res_r = self.freshTmp();
                try self.writeIndent();
                try self.w.print("local _t{d}, _t{d} = pcall(", .{ ok_r, res_r });
                try self.emitFunctionExpr(&self.mod.functions[tc.thunk_func_id]);
                try self.w.writeAll(")\n");
                try self.writeIndent();
                try self.w.print("local _t{d}\n", .{dst});
                try self.writeIndent();
                try self.w.print("if _t{d} then\n", .{ok_r});
                self.indent += 1;
                try self.writeIndent();
                try self.w.print("_t{d} = _t{d}\n", .{ dst, res_r });
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("else\n");
                self.indent += 1;
                if (tc.err_local) |el| {
                    try self.writeIndent();
                    try self.writeLocal(el);
                    try self.w.print(" = {{ message = tostring(_t{d}) }}\n", .{res_r});
                }
                for (tc.catch_stmts) |cs| try self.emitStmt(cs);
                if (self.mod.types[tc.catch_val.ty] != .never) {
                    const cr = try self.emitExpr(tc.catch_val);
                    try self.writeIndent();
                    try self.w.print("_t{d} = _t{d}\n", .{ dst, cr });
                }
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .call, .extern_call, .extern_method_call, .store_action_call => {
                try self.emitCallAssign(e, dst, null, e.line);
            },
            .store_get => |sg| {
                try self.writeIndent();
                try self.w.print("local _t{d} = _M[", .{dst});
                try writeLuaString(self.w, sg.store_name);
                try self.w.writeAll("][");
                try writeLuaString(self.w, sg.field);
                try self.w.writeAll("]\n");
            },
            .editor_read => |ek| {
                try self.writeIndent();
                try self.w.print("local _t{d} = _M.__rt.editor_read(\"{s}\")\n", .{ dst, @tagName(ek) });
            },
            .editor_action => |ea| {
                var arg_regs: [8]u32 = undefined;
                for (ea.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                try self.w.print("local _t{d} = _M.__rt.editor_action(\"{s}\"", .{ dst, @tagName(ea.kind) });
                for (0..ea.args.len) |i| try self.w.print(", _t{d}", .{arg_regs[i]});
                try self.w.writeAll(")\n");
            },
            .view_call => |vc| {
                const pr = self.freshTmp();
                try self.writeIndent();
                try self.w.print("local _t{d} = {{}}\n", .{pr});
                for (vc.props) |p| {
                    const vr = try self.emitExpr(p.value);
                    try self.writeIndent();
                    try self.w.print("_t{d}[", .{pr});
                    try writeLuaString(self.w, p.name);
                    try self.w.print("] = _t{d}\n", .{vr});
                }
                try self.writeIndent();
                try self.w.print("local _t{d} = _M[", .{dst});
                try writeLuaString(self.w, vc.view_name);
                try self.w.print("].render(nil, _t{d})\n", .{pr});
            },
            .builtin_call => |bc| {
                var arg_regs: [16]u32 = undefined;
                for (bc.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                switch (bc.builtin) {
                    .byte_len, .len => try self.w.print("local _t{d} = #_t{d}\n", .{ dst, arg_regs[0] }),
                    .make_error => try self.w.print("local _t{d} = {{ message = _t{d} }}\n", .{ dst, arg_regs[0] }),
                    .div => try self.w.print("local _t{d} = math.floor(_t{d} / _t{d})\n", .{ dst, arg_regs[0], arg_regs[1] }),
                    .lower => try self.w.print("local _t{d} = string.lower(_t{d})\n", .{ dst, arg_regs[0] }),
                    .upper => try self.w.print("local _t{d} = string.upper(_t{d})\n", .{ dst, arg_regs[0] }),
                    .contains => try self.w.print("local _t{d} = string.find(_t{d}, _t{d}, 1, true) ~= nil\n", .{ dst, arg_regs[0], arg_regs[1] }),
                    .list_pop => try self.w.print("local _t{d} = table.remove(_t{d})\n", .{ dst, arg_regs[0] }),
                    .list_slice => try self.w.print("local _t{d} = _v_slice(_t{d}, _t{d}, _t{d})\n", .{ dst, arg_regs[0], arg_regs[1], arg_regs[2] }),
                    .tostring => try self.w.print("local _t{d} = tostring(_t{d})\n", .{ dst, arg_regs[0] }),
                    .concat => {
                        try self.w.print("local _t{d} = ", .{dst});
                        for (arg_regs[0..bc.args.len], 0..) |arg, i| {
                            if (i != 0) try self.w.writeAll(" .. ");
                            try self.w.print("_t{d}", .{arg});
                        }
                        try self.w.writeByte('\n');
                    },
                    .format => {
                        try self.w.print("local _t{d} = string.format(", .{dst});
                        for (0..bc.args.len) |i| {
                            if (i > 0) try self.w.writeAll(", ");
                            try self.w.print("_t{d}", .{arg_regs[i]});
                        }
                        try self.w.writeAll(")\n");
                    },
                }
            },
            .field_get => |fg| {
                const obj = try self.emitExpr(fg.object);
                try self.writeIndent();
                try self.w.print("local _t{d} = _t{d}[", .{ dst, obj });
                try writeLuaString(self.w, fg.field);
                try self.w.writeAll("]\n");
            },
            .list_get_checked => |lg| {
                const lst = try self.emitExpr(lg.list);
                const idx = try self.emitExpr(lg.index);
                try self.writeIndent();
                try self.w.print("local _t{d} = _v_get(_t{d}, _t{d}, ", .{ dst, lst, idx });
                try self.writeLocString(e.line);
                try self.w.writeAll(")\n");
            },
            .list_get_opt => |lg| {
                const lst = try self.emitExpr(lg.list);
                const idx = try self.emitExpr(lg.index);
                try self.writeIndent();
                try self.w.print("local _t{d} = _v_opt(_t{d}, _t{d})\n", .{ dst, lst, idx });
            },
            .list_len => |lst_e| {
                const lst = try self.emitExpr(lst_e);
                try self.writeIndent();
                try self.w.print("local _t{d} = #_t{d}\n", .{ dst, lst });
            },
            .map_get => |mg| {
                const mp = try self.emitExpr(mg.map);
                const k = try self.emitExpr(mg.key);
                try self.writeIndent();
                try self.w.print("local _t{d} = _t{d}[_t{d}]\n", .{ dst, mp, k });
            },
            .list_lit => |items| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {{}}\n", .{dst});
                for (items, 0..) |it, i| {
                    const r = try self.emitExpr(it);
                    try self.writeIndent();
                    try self.w.print("_t{d}[{d}] = _t{d}\n", .{ dst, i + 1, r });
                }
            },
            .map_lit => |ml| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {{}}\n", .{dst});
                for (ml.keys, ml.vals) |ke, ve| {
                    const kr = try self.emitExpr(ke);
                    const vr = try self.emitExpr(ve);
                    try self.writeIndent();
                    try self.w.print("_v_map_set(_t{d}, _t{d}, _t{d}, {s}, ", .{
                        dst,
                        kr,
                        vr,
                        if (ml.key_is_number) "true" else "false",
                    });
                    try self.writeLocString(e.line);
                    try self.w.writeAll(")\n");
                }
            },
            .struct_lit => |fields| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {{}}\n", .{dst});
                for (fields) |f| {
                    const r = try self.emitExpr(f.value);
                    try self.writeIndent();
                    try self.w.print("_t{d}[", .{dst});
                    try writeLuaString(self.w, f.name);
                    try self.w.print("] = _t{d}\n", .{r});
                }
            },
            .tagged_variant => |tv| {
                try self.writeIndent();
                try self.w.print("local _t{d} = {{ _tag = {d} }}\n", .{ dst, tv.tag });
                for (tv.fields) |f| {
                    const r = try self.emitExpr(f.value);
                    try self.writeIndent();
                    try self.w.print("_t{d}[", .{dst});
                    try writeLuaString(self.w, f.name);
                    try self.w.print("] = _t{d}\n", .{r});
                }
            },
            .tagged_is => |ti| {
                const v = try self.emitExpr(ti.value);
                try self.writeIndent();
                try self.w.print("local _t{d} = (type(_t{d}) == 'table' and _t{d}._tag == {d})\n", .{ dst, v, v, ti.tag });
            },
            .closure => |fid| {
                try self.writeIndent();
                try self.w.print("local _t{d} = ", .{dst});
                try self.emitFunctionExpr(&self.mod.functions[fid]);
                try self.w.writeAll("\n");
            },
            .block_expr => |be| {
                try self.writeIndent();
                try self.w.print("local _t{d}\n", .{dst});
                try self.writeIndent();
                try self.w.writeAll("do\n");
                self.indent += 1;
                for (be.stmts) |bs| try self.emitStmt(bs);
                const r = try self.emitExpr(be.result);
                try self.writeIndent();
                try self.w.print("_t{d} = _t{d}\n", .{ dst, r });
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .if_expr => |ie| {
                const cr = try self.emitExpr(ie.cond);
                try self.writeIndent();
                try self.w.print("local _t{d}\n", .{dst});
                try self.writeIndent();
                try self.w.print("if _t{d} then\n", .{cr});
                self.indent += 1;
                for (ie.then_stmts) |ts| try self.emitStmt(ts);
                const tr = try self.emitExpr(ie.then_val);
                try self.writeIndent();
                try self.w.print("_t{d} = _t{d}\n", .{ dst, tr });
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("else\n");
                self.indent += 1;
                for (ie.else_stmts) |es| try self.emitStmt(es);
                const er = try self.emitExpr(ie.else_val);
                try self.writeIndent();
                try self.w.print("_t{d} = _t{d}\n", .{ dst, er });
                self.indent -= 1;
                try self.writeIndent();
                try self.w.writeAll("end\n");
            },
            .match_expr => |me| {
                const scr = try self.emitExpr(me.scrutinee);
                try self.writeIndent();
                try self.writeLocal(me.scrutinee_local);
                try self.w.print(" = _t{d}\n", .{scr});
                try self.writeIndent();
                try self.w.print("local _t{d}\n", .{dst});
                const done_r = self.freshTmp();
                try self.writeIndent();
                try self.w.print("local _t{d} = false\n", .{done_r});

                for (me.arms) |arm| {
                    try self.writeIndent();
                    try self.w.print("if not _t{d} then\n", .{done_r});
                    self.indent += 1;
                    if (arm.cond) |c| {
                        const cr = try self.emitExpr(c);
                        try self.writeIndent();
                        try self.w.print("if _t{d} then\n", .{cr});
                        self.indent += 1;
                        for (arm.binds) |bs| try self.emitStmt(bs);
                        const br = try self.emitExpr(arm.body);
                        try self.writeIndent();
                        try self.w.print("_t{d} = _t{d}\n", .{ dst, br });
                        try self.writeIndent();
                        try self.w.print("_t{d} = true\n", .{done_r});
                        self.indent -= 1;
                        try self.writeIndent();
                        try self.w.writeAll("end\n");
                    } else {
                        for (arm.binds) |bs| try self.emitStmt(bs);
                        const br = try self.emitExpr(arm.body);
                        try self.writeIndent();
                        try self.w.print("_t{d} = _t{d}\n", .{ dst, br });
                        try self.writeIndent();
                        try self.w.print("_t{d} = true\n", .{done_r});
                    }
                    self.indent -= 1;
                    try self.writeIndent();
                    try self.w.writeAll("end\n");
                }
            },
        }
        return dst;
    }

    fn emitCallAssign(self: *LuaEmitter, e: *const ir.Expr, r1: u32, r2: ?u32, line: u32) anyerror!void {
        switch (e.kind) {
            .call => |c| {
                const callee_r = try self.emitExpr(c.callee);
                var arg_regs: [32]u32 = undefined;
                for (c.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                if (r2) |b| {
                    try self.w.print("local _t{d}, _t{d} = _t{d}(", .{ r1, b, callee_r });
                } else {
                    try self.w.print("local _t{d} = _t{d}(", .{ r1, callee_r });
                }
                for (0..c.args.len) |i| {
                    if (i > 0) try self.w.writeAll(", ");
                    try self.w.print("_t{d}", .{arg_regs[i]});
                }
                try self.w.writeAll(")\n");
            },
            .store_action_call => |sc| {
                var arg_regs: [32]u32 = undefined;
                for (sc.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                if (r2) |b| {
                    try self.w.print("local _t{d}, _t{d} = _M[", .{ r1, b });
                } else {
                    try self.w.print("local _t{d} = _M[", .{r1});
                }
                try writeLuaString(self.w, sc.store_name);
                try self.w.writeAll("][");
                try writeLuaString(self.w, sc.action);
                try self.w.writeAll("](");
                for (0..sc.args.len) |i| {
                    if (i > 0) try self.w.writeAll(", ");
                    try self.w.print("_t{d}", .{arg_regs[i]});
                }
                try self.w.writeAll(")\n");
            },
            .extern_call => |ec| {
                var arg_regs: [32]u32 = undefined;
                for (ec.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                if (ec.binding) |index| {
                    try self.w.print("local _t{d} = _v_bind{d}(", .{ r1, index });
                    for (arg_regs[0..ec.args.len], 0..) |reg, i| {
                        if (i > 0) try self.w.writeAll(", ");
                        try self.w.print("_t{d}", .{reg});
                    }
                    try self.w.writeAll(")\n");
                    return;
                }
                if (r2) |b| {
                    try self.w.print("local _t{d}, _t{d} = _M.__rt.extern_call({d}, {d}, {s}, ", .{
                        r1,
                        b,
                        ec.extern_id,
                        ec.fn_idx,
                        if (ec.check_boundary) "true" else "false",
                    });
                } else {
                    try self.w.print("local _t{d} = _M.__rt.extern_call({d}, {d}, {s}, ", .{
                        r1,
                        ec.extern_id,
                        ec.fn_idx,
                        if (ec.check_boundary) "true" else "false",
                    });
                }
                try self.writeLocString(line);
                for (0..ec.args.len) |i| try self.w.print(", _t{d}", .{arg_regs[i]});
                try self.w.writeAll(")\n");
            },
            .extern_method_call => |em| {
                const recv_r = try self.emitExpr(em.receiver);
                var arg_regs: [32]u32 = undefined;
                for (em.args, 0..) |a, i| arg_regs[i] = try self.emitExpr(a);
                try self.writeIndent();
                if (r2) |b| {
                    try self.w.print("local _t{d}, _t{d} = _t{d}[", .{ r1, b, recv_r });
                } else {
                    try self.w.print("local _t{d} = _t{d}[", .{ r1, recv_r });
                }
                try writeLuaString(self.w, em.symbol);
                try self.w.print("](_t{d}", .{recv_r});
                for (0..em.args.len) |i| try self.w.print(", _t{d}", .{arg_regs[i]});
                try self.w.writeAll(")\n");
            },
            else => unreachable,
        }
    }

    fn writeLocString(self: *LuaEmitter, line: u32) !void {
        try self.w.writeByte('"');
        for (self.mod.filename) |ch| {
            if (ch == '"' or ch == '\\') try self.w.writeByte('\\');
            try self.w.writeByte(ch);
        }
        try self.w.print(":{d}\"", .{line});
    }
};

fn fnContainsClosure(stmts: []const ir.Stmt, target_id: u32) bool {
    for (stmts) |s| {
        switch (s.kind) {
            .let_local => |ll| if (exprContainsClosure(ll.value, target_id)) return true,
            .let_pair => |lp| if (exprContainsClosure(lp.call, target_id)) return true,
            .set_local => |sl| if (exprContainsClosure(sl.value, target_id)) return true,
            .set_upval => |su| if (exprContainsClosure(su.value, target_id)) return true,
            .set_field => |sf| if (exprContainsClosure(sf.object, target_id) or exprContainsClosure(sf.value, target_id)) return true,
            .set_list_idx => |sli| if (exprContainsClosure(sli.list, target_id) or exprContainsClosure(sli.index, target_id) or exprContainsClosure(sli.value, target_id)) return true,
            .set_map_idx => |smi| if (exprContainsClosure(smi.map, target_id) or exprContainsClosure(smi.key, target_id) or exprContainsClosure(smi.value, target_id)) return true,
            .list_push => |lp| if (exprContainsClosure(lp.list, target_id) or exprContainsClosure(lp.value, target_id)) return true,
            .store_set => |ss| if (exprContainsClosure(ss.value, target_id)) return true,
            .view_state_set => |vs| if (exprContainsClosure(vs.state_obj, target_id) or exprContainsClosure(vs.value, target_id)) return true,
            .expr_stmt => |e| if (exprContainsClosure(e, target_id)) return true,
            .return_one => |e| if (exprContainsClosure(e, target_id)) return true,
            .return_pair => |rp| if (exprContainsClosure(rp.first, target_id) or exprContainsClosure(rp.second, target_id)) return true,
            .if_stmt => |ifs| if (exprContainsClosure(ifs.cond, target_id) or fnContainsClosure(ifs.then_stmts, target_id) or fnContainsClosure(ifs.else_stmts, target_id)) return true,
            .while_stmt => |ws| if (exprContainsClosure(ws.cond, target_id) or fnContainsClosure(ws.body, target_id)) return true,
            .for_range => |fr| if (exprContainsClosure(fr.start, target_id) or exprContainsClosure(fr.end_val, target_id) or fnContainsClosure(fr.body, target_id)) return true,
            .for_list => |fl| if (exprContainsClosure(fl.list, target_id) or fnContainsClosure(fl.body, target_id)) return true,
            .for_map => |fm| if (exprContainsClosure(fm.map, target_id) or fnContainsClosure(fm.body, target_id)) return true,
            .block => |b| if (fnContainsClosure(b.stmts, target_id)) return true,
            .return_void, .break_stmt, .continue_stmt => {},
        }
    }
    return false;
}

fn exprContainsClosure(e: *const ir.Expr, target_id: u32) bool {
    return switch (e.kind) {
        .closure => |fid| fid == target_id,
        .unary => |u| exprContainsClosure(u.operand, target_id),
        .binary => |b| exprContainsClosure(b.lhs, target_id) or exprContainsClosure(b.rhs, target_id),
        .struct_eq => |se| exprContainsClosure(se.lhs, target_id) or exprContainsClosure(se.rhs, target_id),
        .enum_eq => |ee| exprContainsClosure(ee.lhs, target_id) or exprContainsClosure(ee.rhs, target_id),
        .coalesce => |c| exprContainsClosure(c.lhs, target_id) or exprContainsClosure(c.rhs, target_id),
        .try_expr => |te| exprContainsClosure(te.call, target_id) or fnContainsClosure(te.defers, target_id),
        .try_catch => |tc| tc.thunk_func_id == target_id or fnContainsClosure(tc.catch_stmts, target_id) or exprContainsClosure(tc.catch_val, target_id),
        .call => |c| blk: {
            if (exprContainsClosure(c.callee, target_id)) break :blk true;
            for (c.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .extern_call => |ec| blk: {
            for (ec.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .extern_method_call => |em| blk: {
            if (exprContainsClosure(em.receiver, target_id)) break :blk true;
            for (em.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .store_action_call => |sc| blk: {
            for (sc.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .editor_action => |ea| blk: {
            for (ea.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .view_call => |vc| blk: {
            for (vc.props) |p| if (exprContainsClosure(p.value, target_id)) break :blk true;
            break :blk false;
        },
        .builtin_call => |bc| blk: {
            for (bc.args) |a| if (exprContainsClosure(a, target_id)) break :blk true;
            break :blk false;
        },
        .field_get => |fg| exprContainsClosure(fg.object, target_id),
        .list_get_checked => |lg| exprContainsClosure(lg.list, target_id) or exprContainsClosure(lg.index, target_id),
        .list_get_opt => |lg| exprContainsClosure(lg.list, target_id) or exprContainsClosure(lg.index, target_id),
        .list_len => |l| exprContainsClosure(l, target_id),
        .map_get => |mg| exprContainsClosure(mg.map, target_id) or exprContainsClosure(mg.key, target_id),
        .list_lit => |items| blk: {
            for (items) |it| if (exprContainsClosure(it, target_id)) break :blk true;
            break :blk false;
        },
        .map_lit => |ml| blk: {
            for (ml.keys) |k| if (exprContainsClosure(k, target_id)) break :blk true;
            for (ml.vals) |v| if (exprContainsClosure(v, target_id)) break :blk true;
            break :blk false;
        },
        .struct_lit => |fields| blk: {
            for (fields) |f| if (exprContainsClosure(f.value, target_id)) break :blk true;
            break :blk false;
        },
        .tagged_variant => |tv| blk: {
            for (tv.fields) |f| if (exprContainsClosure(f.value, target_id)) break :blk true;
            break :blk false;
        },
        .tagged_is => |ti| exprContainsClosure(ti.value, target_id),
        .block_expr => |be| fnContainsClosure(be.stmts, target_id) or exprContainsClosure(be.result, target_id),
        .if_expr => |ie| exprContainsClosure(ie.cond, target_id) or fnContainsClosure(ie.then_stmts, target_id) or exprContainsClosure(ie.then_val, target_id) or fnContainsClosure(ie.else_stmts, target_id) or exprContainsClosure(ie.else_val, target_id),
        .match_expr => |me| blk: {
            if (exprContainsClosure(me.scrutinee, target_id)) break :blk true;
            for (me.arms) |arm| {
                if (arm.cond) |c| if (exprContainsClosure(c, target_id)) break :blk true;
                if (fnContainsClosure(arm.binds, target_id)) break :blk true;
                if (exprContainsClosure(arm.body, target_id)) break :blk true;
            }
            break :blk false;
        },
        .number, .string, .bool_lit, .none_lit, .local, .upval, .module_get, .store_get, .editor_read => false,
    };
}

fn writeLuaString(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |ch| {
        switch (ch) {
            '\\' => try w.writeAll("\\\\"),
            '"' => try w.writeAll("\\\""),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            0 => try w.writeAll("\\0"),
            else => {
                if (ch < 0x20 or ch == 0x7f) {
                    try w.print("\\{d:0>3}", .{ch});
                } else {
                    try w.writeByte(ch);
                }
            },
        }
    }
    try w.writeByte('"');
}
