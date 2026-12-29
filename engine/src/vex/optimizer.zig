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
pub fn project(a: std.mem.Allocator, f: ir.Function, host: ir.HostKind) error{OutOfMemory}!?ir.Projection {
    if (host == .view) return null;
    var builder = Builder{ .a = a, .status = host == .statusline };
    return builder.lower(f) catch |err| switch (err) {
        error.Unsupported => null,
        error.OutOfMemory => return error.OutOfMemory,
    };
}

const Builder = struct {
    a: std.mem.Allocator,
    status: bool,
    plan: E = undefined,
    parts: std.ArrayListUnmanaged(E) = .empty,
    colors: std.ArrayListUnmanaged(ir.Projection.Color) = .empty,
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
        if (!self.status) return self.emit(out, "emit_span", &.{ self.plan, value, hl });
        const part = if (hl.kind == .string)
            try self.call("status_part", &.{ value, try self.string(try std.fmt.allocPrint(self.a, "%#{s}#", .{hl.kind.string})) })
        else
            value;
        try self.parts.append(self.a, part);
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
        } else try self.emit(out, "emit_line", &.{ self.plan, n.attr("on:activate") orelse none });
        const hl = try self.group(n, none, out);
        for (n.children, 0..) |s, i| {
            if (s.kind != .list_push) return error.Unsupported;
            if (group_row and i > 0) try self.emit(out, "emit_gap", &.{self.plan});
            try self.inlineNode(out, s.kind.list_push.value, hl);
        }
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
        result.body = body.items;
        return .{ .function = result, .colors = self.colors.items };
    }
};
