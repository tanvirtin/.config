const core = @import("lower.zig");
const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const Span = core.Span;
const TypeId = core.TypeId;
const LowerError = core.LowerError;
const LowerCtx = core.LowerCtx;

pub fn resolveViewSpecial(self: *LowerCtx, name: []const u8, sp: Span, line: u32) LowerError!*const ir.Expr {
    const res = try self.resolveIdent(name, sp);
    return switch (res) {
        .local => |l| self.makeExpr(line, l.ty, .{ .local = l.id }),
        .upval => |u| self.makeExpr(line, u.ty, .{ .upval = u.idx }),
        else => self.failFmt(sp, "internal view binding '{s}' unavailable", .{name}),
    };
}

pub fn lowerSvgElement(self: *LowerCtx, se: ast.SvgElement, sp: Span, line: u32) LowerError!*const ir.Expr {
    // Composable user-defined view component: `<RuleRow rule={r} />` or `<Card title="Hi">...</Card>`
    if (self.view_map.getPtr(se.tag)) |target_vm| {
        if (self.cur_fn) |fb| fb.uses_module = true;
        var accepts_children = false;
        for (target_vm.decl.params) |p| {
            if (std.mem.eql(u8, p.name, "children")) {
                accepts_children = true;
                break;
            }
        }
        if (se.children.len > 0 and !accepts_children) {
            return self.failFmt(sp, "component '<{s}>' does not accept children (declare a 'children: Children' parameter)", .{se.tag});
        }

        var props: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
        for (target_vm.decl.params, target_vm.param_types) |p, pty| {
            var supplied: ?ast.SvgAttr = null;
            for (se.attrs) |a| {
                if (std.mem.eql(u8, a.name, p.name)) {
                    supplied = a;
                    break;
                }
            }
            const val_ir = if (supplied) |att| switch (att.value) {
                .string => |s| try self.makeExpr(line, types_mod.ty_text, .{ .string = s }),
                .bool_true => try self.makeExpr(line, types_mod.ty_bool, .{ .bool_lit = true }),
                .expr => |ex| try self.lowerExpr(ex, pty),
                .handler => |blk| try self.lowerSvgHandlerClosure(blk, null, line),
            } else if (std.mem.eql(u8, p.name, "children"))
                try self.lowerSvgChildrenFragment(se.children, line)
            else if (p.default) |def|
                try self.lowerExpr(def, pty)
            else
                return self.failFmt(sp, "missing required prop '{s}' on <{s}>", .{ p.name, se.tag });

            if (!self.types.canAssign(pty, val_ir.ty)) {
                return self.failFmt(sp, "prop '{s}' type mismatch on <{s}>", .{ p.name, se.tag });
            }
            try props.append(self.arena, .{ .name = p.name, .value = val_ir });
        }
        return self.makeExpr(line, self.ty_svg_node, .{ .view_call = .{
            .view_name = se.tag,
            .props = try props.toOwnedSlice(self.arena),
        } });
    }

    const is_input = std.mem.eql(u8, se.tag, "input");
    if (is_input) self.cur_view_has_input = true;

    var attr_vals: std.ArrayListUnmanaged(ir.FieldVal) = .empty;
    for (se.attrs) |att| {
        const val_ir: *const ir.Expr = switch (att.value) {
            .string => |s| try self.makeExpr(line, types_mod.ty_text, .{ .string = s }),
            .bool_true => try self.makeExpr(line, types_mod.ty_bool, .{ .bool_lit = true }),
            .expr => |ex| blk: {
                const exp: ?TypeId = if (is_input and (std.mem.eql(u8, att.name, "value") or
                    std.mem.eql(u8, att.name, "placeholder") or
                    std.mem.eql(u8, att.name, "prompt")))
                    types_mod.ty_text
                else if (is_input and std.mem.eql(u8, att.name, "debounce"))
                    types_mod.ty_number
                else
                    null;
                const lowered = try self.lowerExpr(ex, exp);
                if (exp) |et| {
                    if (!self.types.canAssign(et, lowered.ty)) {
                        return self.failFmt(att.span, "attribute '{s}' on <{s}> has wrong type", .{ att.name, se.tag });
                    }
                }
                break :blk lowered;
            },
            .handler => |blk| blk2: {
                const param_name: ?[]const u8 = if (is_input and (std.mem.eql(u8, att.name, "on:change") or std.mem.eql(u8, att.name, "on:submit")))
                    "value"
                else
                    null;
                break :blk2 try self.lowerSvgHandlerClosure(blk, param_name, line);
            },
        };
        try attr_vals.append(self.arena, .{ .name = att.name, .value = val_ir });
    }

    const fb = self.cur_fn.?;
    const ch_lid = try fb.allocLocal(self.arena, "$ch", false);
    const list_ty = try self.types.makeList(self.arena, self.ty_svg_node);
    const empty_list = try self.makeExpr(line, list_ty, .{ .list_lit = &.{} });
    var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    try stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = ch_lid, .value = empty_list } } });
    const ch_ref = try self.makeExpr(line, list_ty, .{ .local = ch_lid });

    for (se.children) |ch| {
        try self.lowerSvgChild(ch, ch_ref, &stmts);
    }

    const tag_e = try self.makeExpr(line, types_mod.ty_text, .{ .string = se.tag });
    const attrs_e = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = try attr_vals.toOwnedSlice(self.arena) });
    const fields = try self.arena.dupe(ir.FieldVal, &.{
        .{ .name = "tag", .value = tag_e },
        .{ .name = "attrs", .value = attrs_e },
        .{ .name = "children", .value = ch_ref },
    });
    const node_lit = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = fields });
    return self.makeExpr(line, self.ty_svg_node, .{ .block_expr = .{
        .stmts = try stmts.toOwnedSlice(self.arena),
        .result = node_lit,
    } });
}

pub fn lowerSvgChildrenFragment(self: *LowerCtx, children: []const ast.SvgChild, line: u32) LowerError!*const ir.Expr {
    const fb = self.cur_fn.?;
    const ch_lid = try fb.allocLocal(self.arena, "$ch", false);
    const list_ty = try self.types.makeList(self.arena, self.ty_svg_node);
    const empty_list = try self.makeExpr(line, list_ty, .{ .list_lit = &.{} });
    var stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
    try stmts.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = ch_lid, .value = empty_list } } });
    const ch_ref = try self.makeExpr(line, list_ty, .{ .local = ch_lid });

    for (children) |ch| {
        try self.lowerSvgChild(ch, ch_ref, &stmts);
    }

    const tag_e = try self.makeExpr(line, types_mod.ty_text, .{ .string = "fragment" });
    const attrs_e = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = &.{} });
    const fields = try self.arena.dupe(ir.FieldVal, &.{
        .{ .name = "tag", .value = tag_e },
        .{ .name = "attrs", .value = attrs_e },
        .{ .name = "children", .value = ch_ref },
    });
    const node_lit = try self.makeExpr(line, self.ty_svg_node, .{ .struct_lit = fields });
    return self.makeExpr(line, self.ty_svg_node, .{ .block_expr = .{
        .stmts = try stmts.toOwnedSlice(self.arena),
        .result = node_lit,
    } });
}

pub fn lowerSvgHandlerClosure(self: *LowerCtx, blk: ast.Block, param_name: ?[]const u8, line: u32) LowerError!*const ir.Expr {
    const fid = self.next_func_id;
    self.next_func_id += 1;
    try self.functions.resize(self.arena, self.next_func_id);

    var params: []const ast.Param = &.{};
    var ptypes: []const TypeId = &.{};
    if (param_name) |pn| {
        params = try self.arena.dupe(ast.Param, &.{.{
            .span = blk.span,
            .name = pn,
            .type_expr = .{ .span = blk.span, .kind = .{ .named = "Text" } },
            .default = null,
        }});
        ptypes = try self.arena.dupe(TypeId, &.{types_mod.ty_text});
    }

    const prev_mut = self.allow_view_mutation;
    self.allow_view_mutation = true;
    defer self.allow_view_mutation = prev_mut;

    const ir_fn = try self.lowerFn(fid, "$handler", params, ptypes, .void_ret, blk, false, self.cur_fn);
    self.functions.items[fid] = ir_fn;
    if (ir_fn.uses_module) {
        if (self.cur_fn) |p| p.uses_module = true;
    }
    const fn_tid = try self.types.intern(self.arena, .{ .fn_ty = .{ .params = ptypes, .ret = .void_ret } });
    return self.makeExpr(line, fn_tid, .{ .closure = fid });
}

pub fn lowerSvgChild(self: *LowerCtx, ch: ast.SvgChild, ch_ref: *const ir.Expr, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
    const line = self.lineOf(ch.span);
    const fb = self.cur_fn.?;
    switch (ch.kind) {
        .node => |n| {
            const ne = try self.lowerExpr(n, self.ty_svg_node);
            try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = ne } } });
        },
        .text => |t| {
            const te = try self.makeExpr(line, types_mod.ty_text, .{ .string = t });
            try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = te } } });
        },
        .expr => |ex| {
            const e = try self.lowerExpr(ex, null);
            const is_opt_svg = if (self.types.unwrapOptional(e.ty)) |inner| inner == self.ty_svg_node else false;
            const val = if (e.ty == types_mod.ty_text or e.ty == self.ty_svg_node or is_opt_svg)
                e
            else
                try self.makeExpr(line, types_mod.ty_text, .{ .builtin_call = .{
                    .builtin = .tostring,
                    .args = try self.arena.dupe(*const ir.Expr, &.{e}),
                } });
            try out.append(self.arena, .{ .line = line, .kind = .{ .list_push = .{ .list = ch_ref, .value = val } } });
        },
        .svg_if => |si| {
            switch (si.cond) {
                .expr => |ce| {
                    const cond_ir = try self.lowerExpr(ce, types_mod.ty_bool);
                    if (cond_ir.ty != types_mod.ty_bool) return self.fail(ce.span, "SVG 'if' condition must be Bool");
                    var then_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                    for (si.then_children) |tc| try self.lowerSvgChild(tc, ch_ref, &then_s);
                    var else_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                    for (si.else_children) |ec| try self.lowerSvgChild(ec, ch_ref, &else_s);
                    try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                        .cond = cond_ir,
                        .then_stmts = try then_s.toOwnedSlice(self.arena),
                        .else_stmts = try else_s.toOwnedSlice(self.arena),
                    } } });
                },
                .let_bind => |lb| {
                    const val_ir = try self.lowerExpr(lb.value, null);
                    const inner = self.types.unwrapOptional(val_ir.ty) orelse {
                        return self.fail(lb.value.span, "SVG 'if let' requires optional `T?`");
                    };
                    const lid = try fb.allocLocal(self.arena, lb.name, true);
                    try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = lid, .value = val_ir } } });
                    const ref = try self.makeExpr(line, val_ir.ty, .{ .local = lid });
                    const none_e = try self.makeExpr(line, types_mod.ty_none_lit, .none_lit);
                    const cond_ir = try self.makeExpr(line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = ref, .rhs = none_e } });

                    try fb.pushScope(self.arena, false);
                    try fb.currentScope().vars.append(self.arena, .{ .name = lb.name, .local_id = lid, .ty = inner, .is_const = true });
                    var then_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                    for (si.then_children) |tc| try self.lowerSvgChild(tc, ch_ref, &then_s);
                    _ = fb.popScope();

                    var else_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                    for (si.else_children) |ec| try self.lowerSvgChild(ec, ch_ref, &else_s);

                    try out.append(self.arena, .{ .line = line, .kind = .{ .if_stmt = .{
                        .cond = cond_ir,
                        .then_stmts = try then_s.toOwnedSlice(self.arena),
                        .else_stmts = try else_s.toOwnedSlice(self.arena),
                    } } });
                },
            }
        },
        .svg_for => |sf| {
            const iter_ir = try self.lowerExpr(sf.iter, null);
            const elem_ty = switch (self.types.get(iter_ir.ty)) {
                .list => |et| et,
                else => return self.fail(sf.iter.span, "SVG 'for' expects a List<T>"),
            };
            try fb.pushScope(self.arena, true);
            var idx_lid: ?u32 = null;
            var item_lid: u32 = undefined;
            if (sf.var_b) |iname| {
                idx_lid = try fb.allocLocal(self.arena, sf.var_a, true);
                item_lid = try fb.allocLocal(self.arena, iname, true);
                try fb.currentScope().vars.append(self.arena, .{ .name = sf.var_a, .local_id = idx_lid.?, .ty = types_mod.ty_number, .is_const = true });
                try fb.currentScope().vars.append(self.arena, .{ .name = iname, .local_id = item_lid, .ty = elem_ty, .is_const = true });
            } else {
                item_lid = try fb.allocLocal(self.arena, sf.var_a, true);
                try fb.currentScope().vars.append(self.arena, .{ .name = sf.var_a, .local_id = item_lid, .ty = elem_ty, .is_const = true });
            }
            // Validate key expression if provided
            if (sf.key_expr) |ke| {
                _ = try self.lowerExpr(ke, null);
            }
            var body_s: std.ArrayListUnmanaged(ir.Stmt) = .empty;
            for (sf.children) |bc| try self.lowerSvgChild(bc, ch_ref, &body_s);
            const close_id = self.firstCapturedLocalFrom(fb.scopes.items.len - 1);
            _ = fb.popScope();
            try out.append(self.arena, .{ .line = line, .kind = .{ .for_list = .{
                .idx_local = idx_lid,
                .item_local = item_lid,
                .locals_end = @intCast(fb.locals.items.len),
                .list = iter_ir,
                .close_from_local = close_id,
                .body = try body_s.toOwnedSlice(self.arena),
            } } });
        },
        .svg_match => |sm| {
            // Build an AST MatchExpr whose arms push into `ch_ref` via block expressions
            const scr_ir = try self.lowerExpr(sm.scrutinee, null);
            const scr_lid = try fb.allocLocal(self.arena, "$smatch", true);
            try out.append(self.arena, .{ .line = line, .kind = .{ .let_local = .{ .local_id = scr_lid, .value = scr_ir } } });
            const scr_ref = try self.makeExpr(line, scr_ir.ty, .{ .local = scr_lid });

            var cur_else: []const ir.Stmt = &.{};
            var ai: usize = sm.arms.len;
            while (ai > 0) {
                ai -= 1;
                const arm = sm.arms[ai];
                const arm_line = self.lineOf(arm.span);
                try fb.pushScope(self.arena, false);
                var arm_stmts: std.ArrayListUnmanaged(ir.Stmt) = .empty;
                var cond: ?*const ir.Expr = null;

                switch (arm.pattern.kind) {
                    .wildcard => cond = null,
                    .none_lit => {
                        const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                        cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
                    },
                    .some_bind => |bname| {
                        const inner = self.types.unwrapOptional(scr_ir.ty) orelse return self.fail(arm.pattern.span, "'some(x)' requires optional scrutinee");
                        const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
                        cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = scr_ref, .rhs = lit } });
                        const blid = try fb.allocLocal(self.arena, bname, true);
                        try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = inner, .is_const = true });
                        try arm_stmts.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = scr_ref } } });
                    },
                    .enum_variant => |ev| {
                        const eidx = switch (self.types.get(scr_ir.ty)) {
                            .enum_ty => |idx| idx,
                            else => return self.fail(arm.pattern.span, "enum pattern requires enum scrutinee"),
                        };
                        const edef = &self.types.enums.items[eidx];
                        const vidx = edef.findVariant(ev.variant) orelse return self.failFmt(arm.pattern.span, "unknown variant '{s}'", .{ev.variant});
                        const v = &edef.variants[vidx];
                        if (v.fields.len == 0) {
                            const tlit = if (edef.backing == .text)
                                try self.makeExpr(arm_line, scr_ir.ty, .{ .string = v.text_val.? })
                            else
                                try self.makeExpr(arm_line, scr_ir.ty, .{ .number = @floatFromInt(v.tag) });
                            cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = tlit } });
                        } else {
                            cond = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .tagged_is = .{ .value = scr_ref, .tag = v.tag } });
                            for (ev.bindings, v.fields) |bname, vf| {
                                if (std.mem.eql(u8, bname, "_")) continue;
                                const blid = try fb.allocLocal(self.arena, bname, true);
                                try fb.currentScope().vars.append(self.arena, .{ .name = bname, .local_id = blid, .ty = vf.ty, .is_const = true });
                                const fg = try self.makeExpr(arm_line, vf.ty, .{ .field_get = .{ .object = scr_ref, .field = vf.name } });
                                try arm_stmts.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = fg } } });
                            }
                        }
                    },
                    else => return self.fail(arm.pattern.span, "unsupported SVG match pattern"),
                }

                for (arm.children) |ac| try self.lowerSvgChild(ac, ch_ref, &arm_stmts);
                _ = fb.popScope();

                const then_slice = try arm_stmts.toOwnedSlice(self.arena);
                if (cond) |c| {
                    cur_else = try self.arena.dupe(ir.Stmt, &.{.{
                        .line = arm_line,
                        .kind = .{ .if_stmt = .{
                            .cond = c,
                            .then_stmts = then_slice,
                            .else_stmts = cur_else,
                        } },
                    }});
                } else {
                    cur_else = then_slice;
                }
            }
            for (cur_else) |s| try out.append(self.arena, s);
        },
    }
}
