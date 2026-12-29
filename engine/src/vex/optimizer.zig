const std = @import("std");
const ir = @import("ir.zig");

pub const all = std.math.maxInt(u32);

pub fn maskOf(states: []const ir.StoreState, derives: []const ir.StoreDerive, name: []const u8) u32 {
    for (states) |st| if (std.mem.eql(u8, st.name, name)) return st.mask;
    for (derives) |d| if (std.mem.eql(u8, d.name, name)) return d.read_mask;
    return all;
}

/// Unknown calls, aliases and unclassified operations retain full rollback.
pub const Analysis = struct {
    states: []const ir.StoreState,
    derives: []const ir.StoreDerive,
    reads: u32 = 0,
    writes: u32 = 0,
    can_throw: bool = false,

    pub fn analyze(states: []const ir.StoreState, derives: []const ir.StoreDerive, f: ir.Function) Analysis {
        var result = Analysis{ .states = states, .derives = derives, .can_throw = f.ret_is_fallible };
        result.scan(f.body);
        return result;
    }

    fn unknown(self: *Analysis) void {
        self.reads = all;
        self.writes = all;
        self.can_throw = true;
    }

    fn scan(self: *Analysis, body: []const ir.Stmt) void {
        for (body) |stmt| switch (stmt.kind) {
            .return_void => {},
            .return_one, .expr_stmt => |e| self.visit(e),
            .let_local => |l| self.visit(l.value),
            .return_pair => |pair| {
                self.visit(pair.first);
                self.visit(pair.second);
            },
            .if_stmt => |branch| {
                self.visit(branch.cond);
                self.scan(branch.then_stmts);
                self.scan(branch.else_stmts);
            },
            .store_set => |assignment| {
                self.writes |= maskOf(self.states, &.{}, assignment.field);
                self.visit(assignment.value);
            },
            .list_push => |push| {
                // Mutating through an alias could affect several fields on rollback.
                self.writes = all;
                if (push.list.kind != .store_get) self.unknown();
                self.visit(push.value);
            },
            else => self.unknown(),
        };
    }

    fn visit(self: *Analysis, e: *const ir.Expr) void {
        switch (e.kind) {
            .number, .string, .bool_lit, .none_lit, .local => {},
            .store_get => |s| self.reads |= maskOf(self.states, self.derives, s.field),
            .binary => |bin| {
                self.visit(bin.lhs);
                self.visit(bin.rhs);
                self.can_throw = true;
            },
            .list_len => |list| {
                self.visit(list);
                self.can_throw = true;
            },
            .list_get_checked => |get| {
                self.visit(get.list);
                self.visit(get.index);
                self.can_throw = true;
            },
            .block_expr => |block| {
                self.scan(block.stmts);
                self.visit(block.result);
            },
            else => self.unknown(),
        }
    }
};

const types = @import("types.zig");
const E = *const ir.Expr;
const Str = []const u8;
const Stmts = std.ArrayListUnmanaged(ir.Stmt);
const Failure = error{ Unsupported, OutOfMemory };

fn eq(a: Str, b: Str) bool {
    return std.mem.eql(u8, a, b);
}

const Node = struct {
    tag: Str,
    attrs: E,
    children: []const ir.Stmt,
    local: u32,

    fn parse(e: E) Failure!Node {
        if (e.kind != .block_expr) return error.Unsupported;
        const block = e.kind.block_expr;
        if (block.result.kind != .struct_lit or block.stmts.len == 0 or block.stmts[0].kind != .let_local) return error.Unsupported;
        const fields = block.result.kind.struct_lit;
        if (fields.len != 3 or !eq(fields[0].name, "tag") or fields[0].value.kind != .string or
            !eq(fields[1].name, "attrs") or fields[1].value.kind != .struct_lit or !eq(fields[2].name, "children")) return error.Unsupported;
        return .{ .tag = fields[0].value.kind.string, .attrs = fields[1].value, .children = block.stmts[1..], .local = block.stmts[0].kind.let_local.local_id };
    }

    fn attr(self: Node, name: Str) ?E {
        for (self.attrs.kind.struct_lit) |field| if (eq(field.name, name)) return field.value;
        return null;
    }

    fn literal(self: Node, name: Str) Failure!?Str {
        const val = self.attr(name) orelse return null;
        return if (val.kind == .string) val.kind.string else error.Unsupported;
    }
};

/// Keep the original render function for components and callers inspecting SVG.
/// Only substitute a projection when the entire root has a known shape.
pub fn project(
    a: std.mem.Allocator,
    functions: []const ir.Function,
    f: ir.Function,
    host: ir.HostKind,
) error{OutOfMemory}!?ir.Projection {
    if (host == .view) return null;
    var builder = Builder{
        .a = a,
        .functions = functions,
        .view_name = f.name,
        .status = host == .statusline,
    };
    return builder.lower(f) catch |err| switch (err) {
        error.Unsupported => null,
        error.OutOfMemory => return error.OutOfMemory,
    };
}

const RowItem = union(enum) {
    span: struct { value: E, hl: E },
    gap,
};

fn sameHl(a: E, b: E) bool {
    if (a.kind == .none_lit and b.kind == .none_lit) return true;
    if (a.kind == .string and b.kind == .string) return eq(a.kind.string, b.kind.string);
    if (a.kind == .local and b.kind == .local) return a.kind.local == b.kind.local;
    return false;
}

const Builder = struct {
    a: std.mem.Allocator,
    functions: []const ir.Function,
    view_name: Str,
    status: bool,
    plan: E = undefined,
    parts: std.ArrayListUnmanaged(E) = .empty,
    row_items: std.ArrayListUnmanaged(RowItem) = .empty,
    colors: std.ArrayListUnmanaged(ir.Projection.Color) = .empty,
    handlers: std.ArrayListUnmanaged(ir.Function) = .empty,
    symbols: std.StringHashMapUnmanaged(Str) = .empty,
    line: u32 = 1,

    fn expr(self: *Builder, kind: ir.Expr.Kind) Failure!E {
        const e = try self.a.create(ir.Expr);
        e.* = .{ .kind = kind, .ty = types.ty_text, .line = self.line };
        return e;
    }

    fn string(self: *Builder, s: Str) Failure!E {
        return self.expr(.{ .string = s });
    }

    fn call(self: *Builder, name: Str, args: []const E) Failure!E {
        const rt = try self.expr(.{ .module_get = "__rt" });
        const fn_ref = try self.expr(.{ .field_get = .{ .object = rt, .field = name } });
        return self.expr(.{ .call = .{ .callee = fn_ref, .args = try self.a.dupe(E, args), .ret_count = 1 } });
    }

    fn emit(self: *Builder, out: *Stmts, name: Str, args: []const E) Failure!void {
        try out.append(self.a, .{ .line = self.line, .kind = .{ .expr_stmt = try self.call(name, args) } });
    }

    fn highlight(self: *Builder, fill: Str, bold: bool) Failure!Str {
        if (!bold and !std.mem.startsWith(u8, fill, "#")) return fill;
        var clean: std.ArrayListUnmanaged(u8) = .empty;
        for (fill) |c| if (std.ascii.isAlphanumeric(c)) {
            try clean.append(self.a, c);
        };
        const name = try std.fmt.allocPrint(self.a, "VexHl_{s}{s}", .{ if (fill.len == 0) "none" else clean.items, if (bold) "_b" else "" });
        for (self.colors.items) |entry| if (entry.bold == bold and eq(entry.fill, fill)) return name;
        try self.colors.append(self.a, .{ .fill = fill, .bold = bold });
        return name;
    }

    fn group(self: *Builder, node: Node, inherited: E, out: *Stmts) Failure!E {
        const weight = try node.literal("font-weight");
        const bold = eq(weight orelse "", "bold");
        const fill = node.attr("fill") orelse {
            if (weight == null) return inherited;
            if (inherited.kind != .none_lit or !bold) return error.Unsupported;
            return self.string(try self.highlight("", true));
        };
        if (inherited.kind != .none_lit) return error.Unsupported;
        if (fill.kind == .string) return self.string(try self.highlight(fill.kind.string, bold));
        if (self.status or weight != null) return error.Unsupported;
        const resolved = try self.call("resolve_fill", &.{fill});
        try out.append(self.a, .{ .line = self.line, .kind = .{ .let_local = .{ .local_id = node.local, .value = resolved } } });
        return self.expr(.{ .local = node.local });
    }

    fn span(self: *Builder, out: *Stmts, value: E, hl: E) Failure!void {
        _ = out;
        if (!self.status) {
            try self.row_items.append(self.a, .{ .span = .{ .value = value, .hl = hl } });
            return;
        }
        const part = if (hl.kind == .string)
            try self.call("status_part", &.{ value, try self.string(try std.fmt.allocPrint(self.a, "%#{s}#", .{hl.kind.string})) })
        else
            value;
        try self.parts.append(self.a, part);
    }

    const HoistedAction = struct {
        fn_expr: E,
        arg_expr: ?E,
    };

    fn hoistAction(self: *Builder, action: E) Failure!HoistedAction {
        if (action.kind != .closure) return .{ .fn_expr = action, .arg_expr = null };
        const cf = self.functions[action.kind.closure];
        if (cf.param_count != 0 or cf.upvalues.len != 1 or !cf.upvalues[0].is_local) {
            return .{ .fn_expr = action, .arg_expr = null };
        }
        const shifted_body = hoistActionStmts(self.a, cf.body) catch |err| switch (err) {
            error.Unsupported => return .{ .fn_expr = action, .arg_expr = null },
            error.OutOfMemory => return error.OutOfMemory,
        };
        const hname = try std.fmt.allocPrint(self.a, "$dh_{s}_{d}", .{ self.view_name, self.handlers.items.len });
        var locals = try self.a.alloc(ir.LocalInfo, cf.locals.len + 1);
        locals[0] = .{
            .id = 0,
            .name = cf.upvalues[0].name,
            .is_const = true,
            .is_captured = false,
        };
        for (cf.locals, 0..) |loc, i| {
            locals[i + 1] = .{
                .id = loc.id + 1,
                .name = loc.name,
                .is_const = loc.is_const,
                .is_captured = false,
            };
        }
        try self.handlers.append(self.a, .{
            .id = cf.id,
            .name = hname,
            .line = cf.line,
            .end_line = cf.end_line,
            .param_count = 1,
            .locals = locals,
            .upvalues = &.{},
            .uses_module = cf.uses_module,
            .is_top_level = true,
            .ret_is_fallible = cf.ret_is_fallible,
            .ret_has_value = cf.ret_has_value,
            .body = shifted_body,
        });
        return .{
            .fn_expr = try self.expr(.{ .module_get = hname }),
            .arg_expr = try self.expr(.{ .local = cf.upvalues[0].index }),
        };
    }

    fn flushRow(self: *Builder, out: *Stmts, action: E) Failure!void {
        // Coalesce adjacent spans sharing the same highlight into a single concat (`CAT`).
        var merged: std.ArrayListUnmanaged(RowItem) = .empty;
        var i: usize = 0;
        const items = self.row_items.items;
        while (i < items.len) {
            switch (items[i]) {
                .gap => {
                    try merged.append(self.a, .gap);
                    i += 1;
                },
                .span => |first| {
                    var run: std.ArrayListUnmanaged(E) = .empty;
                    try run.append(self.a, first.value);
                    var j = i + 1;
                    while (j < items.len and run.items.len < 16) : (j += 1) {
                        switch (items[j]) {
                            .span => |next| if (sameHl(first.hl, next.hl)) {
                                try run.append(self.a, next.value);
                            } else break,
                            .gap => break,
                        }
                    }
                    const combined = if (run.items.len == 1)
                        run.items[0]
                    else
                        try self.expr(.{ .builtin_call = .{ .builtin = .concat, .args = run.items } });
                    try merged.append(self.a, .{ .span = .{ .value = combined, .hl = first.hl } });
                    i = j;
                },
            }
        }
        self.row_items.clearRetainingCapacity();

        const act = try self.hoistAction(action);
        if (merged.items.len == 1 and merged.items[0] == .span) {
            const sp = merged.items[0].span;
            if (act.arg_expr) |arg| {
                return self.emit(out, "emit_text_line", &.{ self.plan, sp.value, sp.hl, act.fn_expr, arg });
            }
            return self.emit(out, "emit_text_line", &.{ self.plan, sp.value, sp.hl, act.fn_expr });
        }
        if (act.arg_expr) |arg| {
            try self.emit(out, "emit_line", &.{ self.plan, act.fn_expr, arg });
        } else {
            try self.emit(out, "emit_line", &.{ self.plan, act.fn_expr });
        }
        for (merged.items) |it| switch (it) {
            .gap => try self.emit(out, "emit_gap", &.{self.plan}),
            .span => |sp| try self.emit(out, "emit_span", &.{ self.plan, sp.value, sp.hl }),
        };
    }

    fn inlineNode(self: *Builder, out: *Stmts, e: E, inherited: E) Failure!void {
        if (e.ty == types.ty_text) return self.span(out, e, inherited);
        const n = try Node.parse(e);
        for (n.attrs.kind.struct_lit) |attr| {
            if (!eq(attr.name, "fill") and !eq(attr.name, "font-weight") and !eq(attr.name, "href")) return error.Unsupported;
        }
        const hl = try self.group(n, inherited, out);
        if (eq(n.tag, "use")) {
            const href = try n.literal("href") orelse return error.Unsupported;
            if (href.len < 2 or href[0] != '#' or n.children.len != 0) return error.Unsupported;
            const symbol = self.symbols.get(href[1..]) orelse return error.Unsupported;
            return self.span(out, try self.string(symbol), hl);
        }
        if (!eq(n.tag, "text") and !eq(n.tag, "tspan")) return error.Unsupported;
        for (n.children) |s| {
            if (s.kind != .list_push) return error.Unsupported;
            try self.inlineNode(out, s.kind.list_push.value, hl);
        }
    }

    fn row(self: *Builder, out: *Stmts, e: E) Failure!void {
        const n = try Node.parse(e);
        if (eq(n.tag, "input")) {
            if (self.status or n.children.len > 0) return error.Unsupported;
            return self.emit(out, "emit_input", &.{ self.plan, n.attrs });
        }
        const group_row = eq(n.tag, "g") and eq(try n.literal("direction") orelse "", "row");
        if (!group_row and !eq(n.tag, "text")) return error.Unsupported;
        for (n.attrs.kind.struct_lit) |attr| {
            if (!eq(attr.name, "on:activate") and !eq(attr.name, "direction") and !eq(attr.name, "fill") and !eq(attr.name, "font-weight")) return error.Unsupported;
        }
        const none = try self.expr(.none_lit);
        if (self.status) {
            if (group_row or n.attr("on:activate") != null) return error.Unsupported;
        }
        const action = n.attr("on:activate") orelse none;
        const hl = try self.group(n, none, out);
        self.row_items.clearRetainingCapacity();
        for (n.children, 0..) |s, i| {
            if (s.kind != .list_push) return error.Unsupported;
            if (group_row and i > 0) try self.row_items.append(self.a, .gap);
            try self.inlineNode(out, s.kind.list_push.value, hl);
        }
        if (!self.status) try self.flushRow(out, action);
    }

    fn rows(self: *Builder, stmts: []const ir.Stmt) Failure![]const ir.Stmt {
        var out: Stmts = .empty;
        for (stmts) |s| {
            self.line = s.line;
            var item = s;
            switch (s.kind) {
                .list_push => |push| {
                    try self.row(&out, push.value);
                    continue;
                },
                .let_local => {},
                .if_stmt => |branch| {
                    item.kind.if_stmt.then_stmts = try self.rows(branch.then_stmts);
                    item.kind.if_stmt.else_stmts = try self.rows(branch.else_stmts);
                },
                .for_list => |loop| item.kind.for_list.body = try self.rows(loop.body),
                else => return error.Unsupported,
            }
            try out.append(self.a, item);
        }
        return out.items;
    }

    fn lower(self: *Builder, f: ir.Function) Failure!ir.Projection {
        var result = f;
        if (f.body.len == 0) return error.Unsupported;
        const last = f.body[f.body.len - 1];
        if (last.kind != .return_one) return error.Unsupported;
        self.line = last.line;
        const root = try Node.parse(last.kind.return_one);
        if (!eq(root.tag, "svg") or root.attrs.kind.struct_lit.len != 0) return error.Unsupported;
        var body: Stmts = .empty;
        try body.appendSlice(self.a, f.body[0 .. f.body.len - 1]);
        var children = root.children;
        if (children.len > 0 and children[0].kind == .list_push) {
            const first = try Node.parse(children[0].kind.list_push.value);
            if (eq(first.tag, "defs")) {
                if (first.attrs.kind.struct_lit.len != 0) return error.Unsupported;
                for (first.children) |s| {
                    if (s.kind != .list_push) return error.Unsupported;
                    const def = try Node.parse(s.kind.list_push.value);
                    if (def.children.len > 0) return error.Unsupported;
                    for (def.attrs.kind.struct_lit) |attr| if (attr.value.kind != .string) return error.Unsupported;
                    const id = try def.literal("id") orelse return error.Unsupported;
                    try self.symbols.put(self.a, id, if (eq(def.tag, "circle")) "●" else "▪");
                }
                children = children[1..];
            }
        }
        if (self.status) {
            if (children.len != 1 or children[0].kind != .list_push) return error.Unsupported;
            try self.row(&body, children[0].kind.list_push.value);
            if (self.parts.items.len == 0 or self.parts.items.len > 16) return error.Unsupported;
            const parts = self.parts.items;
            const text = if (parts.len == 1) parts[0] else try self.expr(.{ .builtin_call = .{ .builtin = .concat, .args = parts } });
            try body.append(self.a, .{ .line = last.line, .kind = .{ .return_one = text } });
        } else {
            self.plan = try self.expr(.{ .local = root.local });
            try body.append(self.a, .{ .line = last.line, .kind = .{ .let_local = .{ .local_id = root.local, .value = try self.call("new_plan", &.{}) } } });
            try body.appendSlice(self.a, try self.rows(children));
            try body.append(self.a, .{ .line = last.line, .kind = .{ .return_one = self.plan } });
        }
        result.body = try cseEditorReadsAndFormat(self.a, &result, body.items, last.line);
        if (self.handlers.items.len > 0) {
            result.body = try refreshCapturedFlags(self.a, self.functions, &result, result.body);
        }
        return .{ .function = result, .colors = self.colors.items, .handlers = self.handlers.items };
    }
};

fn hoistActionStmts(a: std.mem.Allocator, stmts: []const ir.Stmt) Failure![]const ir.Stmt {
    var out = try a.alloc(ir.Stmt, stmts.len);
    for (stmts, 0..) |s, i| {
        var ns = s;
        switch (s.kind) {
            .return_void => {},
            .expr_stmt => |e| ns.kind.expr_stmt = try hoistActionExpr(a, e),
            .return_one => |e| ns.kind.return_one = try hoistActionExpr(a, e),
            .let_local => |ll| {
                ns.kind.let_local = .{ .local_id = ll.local_id + 1, .value = try hoistActionExpr(a, ll.value) };
            },
            .set_local => |sl| {
                ns.kind.set_local = .{ .local_id = sl.local_id + 1, .value = try hoistActionExpr(a, sl.value) };
            },
            .store_set => |ss| {
                ns.kind.store_set = .{ .store_name = ss.store_name, .field = ss.field, .value = try hoistActionExpr(a, ss.value) };
            },
            else => return error.Unsupported,
        }
        out[i] = ns;
    }
    return out;
}

fn hoistActionExpr(a: std.mem.Allocator, e: E) Failure!E {
    switch (e.kind) {
        .number, .string, .bool_lit, .none_lit, .module_get, .store_get, .editor_read => return e,
        .local => |lid| {
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .local = lid + 1 } };
            return ne;
        },
        .upval => |uid| {
            if (uid != 0) return error.Unsupported;
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .local = 0 } };
            return ne;
        },
        .field_get => |fg| {
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .field_get = .{
                .object = try hoistActionExpr(a, fg.object),
                .field = fg.field,
            } } };
            return ne;
        },
        .unary => |u| {
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .unary = .{
                .op = u.op,
                .operand = try hoistActionExpr(a, u.operand),
            } } };
            return ne;
        },
        .binary => |b| {
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .binary = .{
                .op = b.op,
                .lhs = try hoistActionExpr(a, b.lhs),
                .rhs = try hoistActionExpr(a, b.rhs),
            } } };
            return ne;
        },
        .call => |c| {
            var args = try a.alloc(E, c.args.len);
            for (c.args, 0..) |arg, i| args[i] = try hoistActionExpr(a, arg);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .call = .{
                .callee = try hoistActionExpr(a, c.callee),
                .args = args,
                .ret_count = c.ret_count,
            } } };
            return ne;
        },
        .store_action_call => |sc| {
            var args = try a.alloc(E, sc.args.len);
            for (sc.args, 0..) |arg, i| args[i] = try hoistActionExpr(a, arg);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .store_action_call = .{
                .store_name = sc.store_name,
                .action = sc.action,
                .args = args,
                .ret_count = sc.ret_count,
            } } };
            return ne;
        },
        .editor_action => |ea| {
            var args = try a.alloc(E, ea.args.len);
            for (ea.args, 0..) |arg, i| args[i] = try hoistActionExpr(a, arg);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .editor_action = .{
                .kind = ea.kind,
                .args = args,
            } } };
            return ne;
        },
        .builtin_call => |bc| {
            var args = try a.alloc(E, bc.args.len);
            for (bc.args, 0..) |arg, i| args[i] = try hoistActionExpr(a, arg);
            const ne = try a.create(ir.Expr);
            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .builtin_call = .{
                .builtin = bc.builtin,
                .args = args,
            } } };
            return ne;
        },
        else => return error.Unsupported,
    }
}

fn markCapturedStmts(functions: []const ir.Function, captured: []bool, stmts: []const ir.Stmt) void {
    for (stmts) |s| switch (s.kind) {
        .let_local => |ll| markCapturedExpr(functions, captured, ll.value),
        .expr_stmt => |e| markCapturedExpr(functions, captured, e),
        .return_one => |e| markCapturedExpr(functions, captured, e),
        .if_stmt => |ifs| {
            markCapturedExpr(functions, captured, ifs.cond);
            markCapturedStmts(functions, captured, ifs.then_stmts);
            markCapturedStmts(functions, captured, ifs.else_stmts);
        },
        .for_list => |fl| {
            markCapturedExpr(functions, captured, fl.list);
            markCapturedStmts(functions, captured, fl.body);
        },
        else => {},
    };
}

fn markCapturedExpr(functions: []const ir.Function, captured: []bool, e: E) void {
    switch (e.kind) {
        .closure => |cid| {
            for (functions[cid].upvalues) |uv| {
                if (uv.is_local and uv.index < captured.len) captured[uv.index] = true;
            }
        },
        .struct_lit => |fields| for (fields) |fl| markCapturedExpr(functions, captured, fl.value),
        .call => |c| {
            markCapturedExpr(functions, captured, c.callee);
            for (c.args) |arg| markCapturedExpr(functions, captured, arg);
        },
        .builtin_call => |bc| for (bc.args) |arg| markCapturedExpr(functions, captured, arg),
        .field_get => |fg| markCapturedExpr(functions, captured, fg.object),
        .unary => |u| markCapturedExpr(functions, captured, u.operand),
        .binary => |b| {
            markCapturedExpr(functions, captured, b.lhs);
            markCapturedExpr(functions, captured, b.rhs);
        },
        .if_expr => |ie| {
            markCapturedExpr(functions, captured, ie.cond);
            markCapturedStmts(functions, captured, ie.then_stmts);
            markCapturedExpr(functions, captured, ie.then_val);
            markCapturedStmts(functions, captured, ie.else_stmts);
            markCapturedExpr(functions, captured, ie.else_val);
        },
        .block_expr => |be| {
            markCapturedStmts(functions, captured, be.stmts);
            markCapturedExpr(functions, captured, be.result);
        },
        else => {},
    }
}

fn updateForListCaptures(a: std.mem.Allocator, captured: []const bool, stmts: []const ir.Stmt) error{OutOfMemory}![]const ir.Stmt {
    var out = try a.alloc(ir.Stmt, stmts.len);
    for (stmts, 0..) |s, i| {
        var ns = s;
        switch (s.kind) {
            .if_stmt => |ifs| {
                ns.kind.if_stmt.then_stmts = try updateForListCaptures(a, captured, ifs.then_stmts);
                ns.kind.if_stmt.else_stmts = try updateForListCaptures(a, captured, ifs.else_stmts);
            },
            .for_list => |fl| {
                const start = fl.idx_local orelse fl.item_local;
                const offset = std.mem.indexOfScalar(bool, captured[start..fl.locals_end], true);
                ns.kind.for_list.close_from_local = if (offset) |delta| start + @as(u32, @intCast(delta)) else null;
                ns.kind.for_list.body = try updateForListCaptures(a, captured, fl.body);
            },
            else => {},
        }
        out[i] = ns;
    }
    return out;
}

fn refreshCapturedFlags(
    a: std.mem.Allocator,
    functions: []const ir.Function,
    f: *ir.Function,
    body: []const ir.Stmt,
) error{OutOfMemory}![]const ir.Stmt {
    const captured = try a.alloc(bool, f.locals.len);
    @memset(captured, false);
    markCapturedStmts(functions, captured, body);
    var locals = try a.alloc(ir.LocalInfo, f.locals.len);
    for (f.locals, 0..) |loc, i| {
        locals[i] = loc;
        locals[i].is_captured = captured[i];
    }
    f.locals = locals;
    return updateForListCaptures(a, captured, body);
}

const EditorCse = struct {
    a: std.mem.Allocator,
    buf_id: ?u32 = null,
    cur_id: ?u32 = null,
    buf_count: usize = 0,
    cur_count: usize = 0,

    fn countStmts(self: *EditorCse, stmts: []const ir.Stmt) void {
        for (stmts) |s| switch (s.kind) {
            .let_local => |ll| self.countExpr(ll.value),
            .expr_stmt => |e| self.countExpr(e),
            .return_one => |e| self.countExpr(e),
            .if_stmt => |ifs| {
                self.countExpr(ifs.cond);
                self.countStmts(ifs.then_stmts);
                self.countStmts(ifs.else_stmts);
            },
            .for_list => |fl| {
                self.countExpr(fl.list);
                self.countStmts(fl.body);
            },
            else => {},
        };
    }

    fn countExpr(self: *EditorCse, e: E) void {
        switch (e.kind) {
            .editor_read => |rk| {
                if (rk == .buffer) self.buf_count += 1;
                if (rk == .cursor) self.cur_count += 1;
            },
            .field_get => |fg| self.countExpr(fg.object),
            .unary => |u| self.countExpr(u.operand),
            .binary => |b| {
                self.countExpr(b.lhs);
                self.countExpr(b.rhs);
            },
            .call => |c| {
                self.countExpr(c.callee);
                for (c.args) |arg| self.countExpr(arg);
            },
            .builtin_call => |bc| for (bc.args) |arg| self.countExpr(arg),
            .if_expr => |ie| {
                self.countExpr(ie.cond);
                self.countStmts(ie.then_stmts);
                self.countExpr(ie.then_val);
                self.countStmts(ie.else_stmts);
                self.countExpr(ie.else_val);
            },
            .block_expr => |be| {
                self.countStmts(be.stmts);
                self.countExpr(be.result);
            },
            .list_len => |l| self.countExpr(l),
            else => {},
        }
    }

    fn rewriteStmts(self: *EditorCse, stmts: []const ir.Stmt) error{OutOfMemory}![]const ir.Stmt {
        var out = try self.a.alloc(ir.Stmt, stmts.len);
        for (stmts, 0..) |s, i| {
            var ns = s;
            switch (s.kind) {
                .let_local => |ll| ns.kind.let_local.value = try self.rewriteExpr(ll.value),
                .expr_stmt => |e| ns.kind.expr_stmt = try self.rewriteExpr(e),
                .return_one => |e| ns.kind.return_one = try self.rewriteExpr(e),
                .if_stmt => |ifs| {
                    ns.kind.if_stmt.cond = try self.rewriteExpr(ifs.cond);
                    ns.kind.if_stmt.then_stmts = try self.rewriteStmts(ifs.then_stmts);
                    ns.kind.if_stmt.else_stmts = try self.rewriteStmts(ifs.else_stmts);
                },
                .for_list => |fl| {
                    ns.kind.for_list.list = try self.rewriteExpr(fl.list);
                    ns.kind.for_list.body = try self.rewriteStmts(fl.body);
                },
                else => {},
            }
            out[i] = ns;
        }
        return out;
    }

    fn rewriteExpr(self: *EditorCse, e: E) error{OutOfMemory}!E {
        switch (e.kind) {
            .editor_read => |rk| {
                if (rk == .buffer) if (self.buf_id) |bid| {
                    const ne = try self.a.create(ir.Expr);
                    ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .local = bid } };
                    return ne;
                };
                if (rk == .cursor) if (self.cur_id) |cid| {
                    const ne = try self.a.create(ir.Expr);
                    ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .local = cid } };
                    return ne;
                };
                return e;
            },
            .field_get => |fg| {
                const obj = try self.rewriteExpr(fg.object);
                if (obj == fg.object) return e;
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .field_get = .{ .object = obj, .field = fg.field } } };
                return ne;
            },
            .unary => |u| {
                const op = try self.rewriteExpr(u.operand);
                if (op == u.operand) return e;
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .unary = .{ .op = u.op, .operand = op } } };
                return ne;
            },
            .binary => |b| {
                const l = try self.rewriteExpr(b.lhs);
                const r = try self.rewriteExpr(b.rhs);
                if (l == b.lhs and r == b.rhs) return e;
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .binary = .{ .op = b.op, .lhs = l, .rhs = r } } };
                return ne;
            },
            .call => |c| {
                const callee = try self.rewriteExpr(c.callee);
                var args = try self.a.alloc(E, c.args.len);
                for (c.args, 0..) |arg, i| args[i] = try self.rewriteExpr(arg);
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .call = .{ .callee = callee, .args = args, .ret_count = c.ret_count } } };
                return ne;
            },
            .builtin_call => |bc| {
                var args = try self.a.alloc(E, bc.args.len);
                for (bc.args, 0..) |arg, i| args[i] = try self.rewriteExpr(arg);
                // Lower trivial `format("<pre>%s<suf>", x)` to multi-operand `CAT` (avoids C string.format call).
                if (bc.builtin == .format and args.len == 2 and args[0].kind == .string) {
                    const fmt = args[0].kind.string;
                    if (std.mem.indexOf(u8, fmt, "%s")) |pos| {
                        const pre = fmt[0..pos];
                        const suf = fmt[pos + 2 ..];
                        if (std.mem.indexOfScalar(u8, pre, '%') == null and std.mem.indexOfScalar(u8, suf, '%') == null) {
                            var parts: std.ArrayListUnmanaged(E) = .empty;
                            if (pre.len > 0) {
                                const pe = try self.a.create(ir.Expr);
                                pe.* = .{ .line = e.line, .ty = types.ty_text, .kind = .{ .string = pre } };
                                try parts.append(self.a, pe);
                            }
                            try parts.append(self.a, args[1]);
                            if (suf.len > 0) {
                                const se = try self.a.create(ir.Expr);
                                se.* = .{ .line = e.line, .ty = types.ty_text, .kind = .{ .string = suf } };
                                try parts.append(self.a, se);
                            }
                            if (parts.items.len == 1) return parts.items[0];
                            const ne = try self.a.create(ir.Expr);
                            ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .builtin_call = .{ .builtin = .concat, .args = parts.items } } };
                            return ne;
                        }
                    }
                }
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .builtin_call = .{ .builtin = bc.builtin, .args = args } } };
                return ne;
            },
            .if_expr => |ie| {
                const cond = try self.rewriteExpr(ie.cond);
                const ts = try self.rewriteStmts(ie.then_stmts);
                const tv = try self.rewriteExpr(ie.then_val);
                const es = try self.rewriteStmts(ie.else_stmts);
                const ev = try self.rewriteExpr(ie.else_val);
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .if_expr = .{
                    .cond = cond,
                    .then_stmts = ts,
                    .then_val = tv,
                    .else_stmts = es,
                    .else_val = ev,
                } } };
                return ne;
            },
            .block_expr => |be| {
                const stmts = try self.rewriteStmts(be.stmts);
                const res = try self.rewriteExpr(be.result);
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .block_expr = .{ .stmts = stmts, .result = res } } };
                return ne;
            },
            .list_len => |l| {
                const nl = try self.rewriteExpr(l);
                if (nl == l) return e;
                const ne = try self.a.create(ir.Expr);
                ne.* = .{ .line = e.line, .ty = e.ty, .kind = .{ .list_len = nl } };
                return ne;
            },
            else => return e,
        }
    }
};

fn cseEditorReadsAndFormat(
    a: std.mem.Allocator,
    f: *ir.Function,
    body: []const ir.Stmt,
    line: u32,
) error{OutOfMemory}![]const ir.Stmt {
    var cse = EditorCse{ .a = a };
    cse.countStmts(body);

    var locals: std.ArrayListUnmanaged(ir.LocalInfo) = .empty;
    try locals.appendSlice(a, f.locals);
    var prefix: Stmts = .empty;

    if (cse.buf_count >= 2) {
        const bid: u32 = @intCast(locals.items.len);
        try locals.append(a, .{ .id = bid, .name = "$ed_buf", .is_const = true, .is_captured = false });
        cse.buf_id = bid;
        const init_e = try a.create(ir.Expr);
        init_e.* = .{ .line = line, .ty = types.ty_text, .kind = .{ .editor_read = .buffer } };
        try prefix.append(a, .{ .line = line, .kind = .{ .let_local = .{ .local_id = bid, .value = init_e } } });
    }
    if (cse.cur_count >= 2) {
        const cid: u32 = @intCast(locals.items.len);
        try locals.append(a, .{ .id = cid, .name = "$ed_cur", .is_const = true, .is_captured = false });
        cse.cur_id = cid;
        const init_e = try a.create(ir.Expr);
        init_e.* = .{ .line = line, .ty = types.ty_text, .kind = .{ .editor_read = .cursor } };
        try prefix.append(a, .{ .line = line, .kind = .{ .let_local = .{ .local_id = cid, .value = init_e } } });
    }

    f.locals = locals.items;
    const rewritten = try cse.rewriteStmts(body);
    if (prefix.items.len == 0) return rewritten;
    try prefix.appendSlice(a, rewritten);
    return prefix.items;
}
