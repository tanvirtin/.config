const std = @import("std");

const keywords = std.StaticStringMap(void).initComptime(.{
    .{ "and", {} },
    .{ "break", {} },
    .{ "do", {} },
    .{ "else", {} },
    .{ "elseif", {} },
    .{ "end", {} },
    .{ "false", {} },
    .{ "for", {} },
    .{ "function", {} },
    .{ "goto", {} },
    .{ "if", {} },
    .{ "in", {} },
    .{ "local", {} },
    .{ "nil", {} },
    .{ "not", {} },
    .{ "or", {} },
    .{ "repeat", {} },
    .{ "return", {} },
    .{ "then", {} },
    .{ "true", {} },
    .{ "until", {} },
    .{ "while", {} },
});

pub fn isIdentifier(name: []const u8) bool {
    if (name.len == 0 or std.ascii.isDigit(name[0]) or keywords.has(name)) return false;
    for (name) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    }
    return true;
}

pub fn componentPrefix(name: []const u8) []const u8 {
    if (name.len > 0 and std.ascii.isUpper(name[0]) and !std.mem.eql(u8, name, "MANIFEST") and
        !std.mem.eql(u8, name, "MODULE_DEFS")) return "";
    return "_pc_";
}

pub fn writeKey(writer: *std.Io.Writer, name: []const u8) std.Io.Writer.Error!void {
    if (isIdentifier(name)) return writer.writeAll(name);
    try writer.writeByte('[');
    try writeLuaString(writer, name);
    try writer.writeByte(']');
}

pub fn writeAccess(writer: *std.Io.Writer, name: []const u8) std.Io.Writer.Error!void {
    if (isIdentifier(name)) return writer.print(".{s}", .{name});
    try writeKey(writer, name);
}

pub const BinOp = enum {
    or_op,
    and_op,
    eq,
    neq,
    lt,
    lte,
    gt,
    gte,
    concat,
    add,
    sub,
    mul,
    div,

    pub fn precedence(self: BinOp) u8 {
        return switch (self) {
            .or_op => 1,
            .and_op => 2,
            .eq, .neq, .lt, .lte, .gt, .gte => 3,
            .concat => 4,
            .add, .sub => 5,
            .mul, .div => 6,
        };
    }

    pub fn isRightAssoc(self: BinOp) bool {
        return self == .concat;
    }

    pub fn symbol(self: BinOp) []const u8 {
        return switch (self) {
            .or_op => " or ",
            .and_op => " and ",
            .eq => " == ",
            .neq => " ~= ",
            .lt => " < ",
            .lte => " <= ",
            .gt => " > ",
            .gte => " >= ",
            .concat => " .. ",
            .add => " + ",
            .sub => " - ",
            .mul => " * ",
            .div => " / ",
        };
    }
};

pub const UnaryOp = enum {
    not_op,
    negate,
    len,

    pub const precedence: u8 = 7;
};

pub const FieldKey = union(enum) {
    ident: []const u8,
    expr: *const Expr,
};

pub const TableField = struct {
    key: ?FieldKey = null,
    value: *const Expr,
};

pub const Expr = union(enum) {
    nil,
    bool_lit: bool,
    number: []const u8,
    string: []const u8,
    ident: []const u8,
    field: struct {
        object: *const Expr,
        name: []const u8,
    },
    index: struct {
        object: *const Expr,
        key: *const Expr,
    },
    unary: struct {
        op: UnaryOp,
        operand: *const Expr,
    },
    binary: struct {
        op: BinOp,
        left: *const Expr,
        right: *const Expr,
    },
    call: struct {
        callee: *const Expr,
        args: []const *const Expr,
    },
    method_call: struct {
        object: *const Expr,
        name: []const u8,
        args: []const *const Expr,
    },
    table: []const TableField,
    func: struct {
        params: []const []const u8,
        body: []const Stmt,
    },
};

pub const Stmt = union(enum) {
    local_decl: struct {
        name: []const u8,
        init: ?*const Expr = null,
    },
    assign: struct {
        target: *const Expr,
        value: *const Expr,
    },
    expr_call: *const Expr,
    if_stmt: struct {
        cond: *const Expr,
        then_body: []const Stmt,
        else_body: []const Stmt = &.{},
    },
    for_ipairs: struct {
        index: []const u8,
        value: []const u8,
        iterable: *const Expr,
        body: []const Stmt,
    },
    for_pairs: struct {
        key: []const u8,
        value: []const u8,
        iterable: *const Expr,
        body: []const Stmt,
    },
    for_num: struct {
        var_name: []const u8,
        start: *const Expr,
        stop: *const Expr,
        body: []const Stmt,
    },
    do_block: []const Stmt,
    func_decl: struct {
        is_local: bool = false,
        target: []const u8,
        params: []const []const u8,
        body: []const Stmt,
    },
    return_stmt: []const *const Expr,
    blank_line,
    raw_block: []const u8,
};

pub const Builder = struct {
    alloc: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator) Builder {
        return .{ .alloc = alloc };
    }

    pub fn expr(self: Builder, value: Expr) !*const Expr {
        const ptr = try self.alloc.create(Expr);
        ptr.* = value;
        return ptr;
    }

    pub fn nil(self: Builder) !*const Expr {
        return self.expr(.nil);
    }

    pub fn boolLit(self: Builder, value: bool) !*const Expr {
        return self.expr(.{ .bool_lit = value });
    }

    pub fn num(self: Builder, raw: []const u8) !*const Expr {
        return self.expr(.{ .number = raw });
    }

    pub fn intLit(self: Builder, value: usize) !*const Expr {
        const formatted = try std.fmt.allocPrint(self.alloc, "{d}", .{value});
        return self.expr(.{ .number = formatted });
    }

    pub fn str(self: Builder, value: []const u8) !*const Expr {
        return self.expr(.{ .string = value });
    }

    pub fn ident(self: Builder, name: []const u8) !*const Expr {
        return self.expr(.{ .ident = name });
    }

    pub fn field(self: Builder, object: *const Expr, name: []const u8) !*const Expr {
        return self.expr(.{ .field = .{ .object = object, .name = name } });
    }

    pub fn index(self: Builder, object: *const Expr, key: *const Expr) !*const Expr {
        return self.expr(.{ .index = .{ .object = object, .key = key } });
    }

    pub fn unary(self: Builder, op: UnaryOp, operand: *const Expr) !*const Expr {
        if (op == .not_op and operand.* == .bool_lit) {
            return self.boolLit(!operand.bool_lit);
        }
        return self.expr(.{ .unary = .{ .op = op, .operand = operand } });
    }

    pub fn binary(self: Builder, op: BinOp, left: *const Expr, right: *const Expr) !*const Expr {
        if (op == .concat) {
            if (left.* == .string and left.string.len == 0) return right;
            if (right.* == .string and right.string.len == 0) return left;
            if (left.* == .string and right.* == .string) {
                const merged = try std.mem.concat(self.alloc, u8, &.{ left.string, right.string });
                return self.str(merged);
            }
        }
        return self.expr(.{ .binary = .{ .op = op, .left = left, .right = right } });
    }

    pub fn call(self: Builder, callee: *const Expr, args: []const *const Expr) !*const Expr {
        const owned = try self.alloc.dupe(*const Expr, args);
        return self.expr(.{ .call = .{ .callee = callee, .args = owned } });
    }

    pub fn methodCall(self: Builder, object: *const Expr, name: []const u8, args: []const *const Expr) !*const Expr {
        const owned = try self.alloc.dupe(*const Expr, args);
        return self.expr(.{ .method_call = .{ .object = object, .name = name, .args = owned } });
    }

    pub fn table(self: Builder, fields: []const TableField) !*const Expr {
        const owned = try self.alloc.dupe(TableField, fields);
        return self.expr(.{ .table = owned });
    }

    pub fn funcExpr(self: Builder, params: []const []const u8, body: []const Stmt) !*const Expr {
        const owned_params = try self.alloc.dupe([]const u8, params);
        const owned_body = try self.alloc.dupe(Stmt, body);
        return self.expr(.{ .func = .{ .params = owned_params, .body = owned_body } });
    }

    pub fn dupeStmts(self: Builder, stmts: []const Stmt) ![]const Stmt {
        return self.alloc.dupe(Stmt, stmts);
    }

    pub fn dupeExprs(self: Builder, exprs: []const *const Expr) ![]const *const Expr {
        return self.alloc.dupe(*const Expr, exprs);
    }

    pub fn dupeParams(self: Builder, params: []const []const u8) ![]const []const u8 {
        return self.alloc.dupe([]const u8, params);
    }
};

pub const UsageSet = struct {
    idents: std.StringHashMapUnmanaged(void) = .empty,
    builtins: std.StringHashMapUnmanaged(void) = .empty,

    pub fn deinit(self: *UsageSet, alloc: std.mem.Allocator) void {
        self.idents.deinit(alloc);
        self.builtins.deinit(alloc);
    }

    pub fn usesIdent(self: *const UsageSet, name: []const u8) bool {
        return self.idents.contains(name);
    }

    pub fn usesBuiltin(self: *const UsageSet, name: []const u8) bool {
        return self.builtins.contains(name);
    }

    pub fn hasAnyBuiltin(self: *const UsageSet) bool {
        return self.builtins.count() > 0;
    }

    pub fn collectStmts(self: *UsageSet, alloc: std.mem.Allocator, stmts: []const Stmt) std.mem.Allocator.Error!void {
        for (stmts) |stmt| {
            try self.collectStmt(alloc, stmt);
        }
    }

    fn collectStmt(self: *UsageSet, alloc: std.mem.Allocator, stmt: Stmt) std.mem.Allocator.Error!void {
        switch (stmt) {
            .local_decl => |decl| {
                if (decl.init) |e| try self.collectExpr(alloc, e);
            },
            .assign => |a| {
                try self.collectExpr(alloc, a.target);
                try self.collectExpr(alloc, a.value);
            },
            .expr_call => |e| try self.collectExpr(alloc, e),
            .if_stmt => |ifs| {
                try self.collectExpr(alloc, ifs.cond);
                try self.collectStmts(alloc, ifs.then_body);
                try self.collectStmts(alloc, ifs.else_body);
            },
            .for_ipairs => |f| {
                try self.collectExpr(alloc, f.iterable);
                try self.collectStmts(alloc, f.body);
            },
            .for_pairs => |f| {
                try self.collectExpr(alloc, f.iterable);
                try self.collectStmts(alloc, f.body);
            },
            .for_num => |f| {
                try self.collectExpr(alloc, f.start);
                try self.collectExpr(alloc, f.stop);
                try self.collectStmts(alloc, f.body);
            },
            .do_block => |body| try self.collectStmts(alloc, body),
            .func_decl => |f| try self.collectStmts(alloc, f.body),
            .return_stmt => |vals| {
                for (vals) |v| try self.collectExpr(alloc, v);
            },
            .blank_line, .raw_block => {},
        }
    }

    fn collectExpr(self: *UsageSet, alloc: std.mem.Allocator, expr_node: *const Expr) std.mem.Allocator.Error!void {
        switch (expr_node.*) {
            .nil, .bool_lit, .number, .string => {},
            .ident => |name| try self.idents.put(alloc, name, {}),
            .field => |f| {
                if (f.object.* == .ident and std.mem.eql(u8, f.object.ident, "_B")) {
                    try self.builtins.put(alloc, f.name, {});
                }
                try self.collectExpr(alloc, f.object);
            },
            .index => |ix| {
                if (ix.object.* == .ident and std.mem.eql(u8, ix.object.ident, "_B") and ix.key.* == .string) {
                    try self.builtins.put(alloc, ix.key.string, {});
                }
                try self.collectExpr(alloc, ix.object);
                try self.collectExpr(alloc, ix.key);
            },
            .unary => |u| try self.collectExpr(alloc, u.operand),
            .binary => |b| {
                try self.collectExpr(alloc, b.left);
                try self.collectExpr(alloc, b.right);
            },
            .call => |c| {
                try self.collectExpr(alloc, c.callee);
                for (c.args) |a| try self.collectExpr(alloc, a);
            },
            .method_call => |m| {
                try self.collectExpr(alloc, m.object);
                for (m.args) |a| try self.collectExpr(alloc, a);
            },
            .table => |fields| {
                for (fields) |tf| {
                    if (tf.key) |k| {
                        if (k == .expr) try self.collectExpr(alloc, k.expr);
                    }
                    try self.collectExpr(alloc, tf.value);
                }
            },
            .func => |fn_expr| try self.collectStmts(alloc, fn_expr.body),
        }
    }
};

pub fn maxLocalSlots(stmts: []const Stmt) usize {
    return measureBlockLocals(stmts, 0);
}

fn measureBlockLocals(stmts: []const Stmt, base: usize) usize {
    var current = base;
    var peak = base;

    for (stmts) |stmt| {
        switch (stmt) {
            .local_decl => {
                current += 1;
                if (current > peak) peak = current;
            },
            .func_decl => |f| {
                if (f.is_local) {
                    current += 1;
                    if (current > peak) peak = current;
                }
            },
            .if_stmt => |ifs| {
                peak = @max(peak, measureBlockLocals(ifs.then_body, current));
                peak = @max(peak, measureBlockLocals(ifs.else_body, current));
            },
            .for_ipairs => |f| {
                peak = @max(peak, measureBlockLocals(f.body, current + 3));
            },
            .for_pairs => |f| {
                peak = @max(peak, measureBlockLocals(f.body, current + 3));
            },
            .for_num => |f| {
                peak = @max(peak, measureBlockLocals(f.body, current + 3));
            },
            .do_block => |body| {
                peak = @max(peak, measureBlockLocals(body, current));
            },
            .assign, .expr_call, .return_stmt, .blank_line, .raw_block => {},
        }
    }

    return peak;
}

pub const Printer = struct {
    writer: *std.Io.Writer,
    indent: usize = 0,

    pub const Error = std.Io.Writer.Error;

    pub fn init(writer: *std.Io.Writer) Printer {
        return .{ .writer = writer };
    }

    pub fn printChunk(self: *Printer, stmts: []const Stmt) Error!void {
        for (stmts) |stmt| {
            try self.printStmt(stmt);
        }
    }

    pub fn printStmt(self: *Printer, stmt: Stmt) Error!void {
        switch (stmt) {
            .local_decl => |decl| {
                try self.writeIndent();
                try self.writer.print("local {s}", .{decl.name});
                if (decl.init) |e| {
                    try self.writer.writeAll(" = ");
                    try self.printExpr(e, 0);
                }
                try self.writer.writeByte('\n');
            },
            .assign => |a| {
                try self.writeIndent();
                try self.printExpr(a.target, 0);
                try self.writer.writeAll(" = ");
                try self.printExpr(a.value, 0);
                try self.writer.writeByte('\n');
            },
            .expr_call => |e| {
                try self.writeIndent();
                try self.printExpr(e, 0);
                try self.writer.writeByte('\n');
            },
            .if_stmt => |ifs| {
                try self.writeIndent();
                try self.writer.writeAll("if ");
                try self.printExpr(ifs.cond, 0);
                try self.writer.writeAll(" then\n");
                self.indent += 1;
                try self.printChunk(ifs.then_body);
                self.indent -= 1;
                if (ifs.else_body.len > 0) {
                    try self.writeIndent();
                    try self.writer.writeAll("else\n");
                    self.indent += 1;
                    try self.printChunk(ifs.else_body);
                    self.indent -= 1;
                }
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .for_ipairs => |f| {
                try self.writeIndent();
                try self.writer.print("for {s}, {s} in ipairs(", .{ f.index, f.value });
                try self.printExpr(f.iterable, 0);
                try self.writer.writeAll(") do\n");
                self.indent += 1;
                try self.printChunk(f.body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .for_pairs => |f| {
                try self.writeIndent();
                try self.writer.print("for {s}, {s} in pairs(", .{ f.key, f.value });
                try self.printExpr(f.iterable, 0);
                try self.writer.writeAll(") do\n");
                self.indent += 1;
                try self.printChunk(f.body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .for_num => |f| {
                try self.writeIndent();
                try self.writer.print("for {s} = ", .{f.var_name});
                try self.printExpr(f.start, 0);
                try self.writer.writeAll(", ");
                try self.printExpr(f.stop, 0);
                try self.writer.writeAll(" do\n");
                self.indent += 1;
                try self.printChunk(f.body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .do_block => |body| {
                if (body.len == 0) return;
                try self.writeIndent();
                try self.writer.writeAll("do\n");
                self.indent += 1;
                try self.printChunk(body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .func_decl => |f| {
                try self.writeIndent();
                if (f.is_local) try self.writer.writeAll("local ");
                try self.writer.print("function {s}(", .{f.target});
                for (f.params, 0..) |p, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writer.writeAll(p);
                }
                try self.writer.writeAll(")\n");
                self.indent += 1;
                try self.printChunk(f.body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end\n");
            },
            .return_stmt => |vals| {
                try self.writeIndent();
                try self.writer.writeAll("return");
                if (vals.len > 0) {
                    try self.writer.writeByte(' ');
                    for (vals, 0..) |v, idx| {
                        if (idx > 0) try self.writer.writeAll(", ");
                        try self.printExpr(v, 0);
                    }
                }
                try self.writer.writeByte('\n');
            },
            .blank_line => try self.writer.writeByte('\n'),
            .raw_block => |raw| {
                try self.writer.writeAll(raw);
                if (raw.len > 0 and raw[raw.len - 1] != '\n') {
                    try self.writer.writeByte('\n');
                }
            },
        }
    }

    pub fn printExpr(self: *Printer, expr_node: *const Expr, parent_prec: u8) Error!void {
        switch (expr_node.*) {
            .nil => try self.writer.writeAll("nil"),
            .bool_lit => |b| try self.writer.writeAll(if (b) "true" else "false"),
            .number => |n| try self.writer.writeAll(n),
            .string => |s| try writeLuaString(self.writer, s),
            .ident => |name| try self.writer.writeAll(name),
            .field => |f| {
                const wrap = needsPrefixParens(f.object);
                if (wrap) try self.writer.writeByte('(');
                try self.printExpr(f.object, 0);
                if (wrap) try self.writer.writeByte(')');
                try writeAccess(self.writer, f.name);
            },
            .index => |ix| {
                const wrap = needsPrefixParens(ix.object);
                if (wrap) try self.writer.writeByte('(');
                try self.printExpr(ix.object, 0);
                if (wrap) try self.writer.writeByte(')');
                try self.writer.writeByte('[');
                try self.printExpr(ix.key, 0);
                try self.writer.writeByte(']');
            },
            .unary => |u| {
                const wrap = UnaryOp.precedence < parent_prec;
                if (wrap) try self.writer.writeByte('(');
                switch (u.op) {
                    .not_op => try self.writer.writeAll("not "),
                    .negate => try self.writer.writeByte('-'),
                    .len => try self.writer.writeByte('#'),
                }
                const double_minus = u.op == .negate and switch (u.operand.*) {
                    .unary => |inner| inner.op == .negate,
                    .number => |s| std.mem.startsWith(u8, s, "-"),
                    else => false,
                };
                if (double_minus) try self.writer.writeByte('(');
                try self.printExpr(u.operand, UnaryOp.precedence);
                if (double_minus) try self.writer.writeByte(')');
                if (wrap) try self.writer.writeByte(')');
            },
            .binary => |b| {
                const prec = b.op.precedence();
                const wrap = prec < parent_prec;
                if (wrap) try self.writer.writeByte('(');
                const left_prec = if (b.op.isRightAssoc()) prec + 1 else prec;
                const right_prec = if (b.op.isRightAssoc()) prec else prec + 1;
                try self.printExpr(b.left, left_prec);
                try self.writer.writeAll(b.op.symbol());
                try self.printExpr(b.right, right_prec);
                if (wrap) try self.writer.writeByte(')');
            },
            .call => |c| {
                const wrap = needsPrefixParens(c.callee);
                if (wrap) try self.writer.writeByte('(');
                try self.printExpr(c.callee, 0);
                if (wrap) try self.writer.writeByte(')');
                try self.writer.writeByte('(');
                for (c.args, 0..) |a, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.printExpr(a, 0);
                }
                try self.writer.writeByte(')');
            },
            .method_call => |m| {
                if (isIdentifier(m.name)) {
                    const wrap = needsPrefixParens(m.object);
                    if (wrap) try self.writer.writeByte('(');
                    try self.printExpr(m.object, 0);
                    if (wrap) try self.writer.writeByte(')');
                    try self.writer.print(":{s}(", .{m.name});
                } else {
                    try self.writer.writeAll("(function(r) local f = r");
                    try writeAccess(self.writer, m.name);
                    try self.writer.writeAll(" return function(...) return f(r, ...) end end)(");
                    try self.printExpr(m.object, 0);
                    try self.writer.writeAll(")(");
                }
                for (m.args, 0..) |a, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.printExpr(a, 0);
                }
                try self.writer.writeByte(')');
            },
            .table => |fields| {
                if (fields.len == 0) {
                    try self.writer.writeAll("{}");
                    return;
                }
                try self.writer.writeAll("{ ");
                for (fields, 0..) |tf, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    if (tf.key) |k| {
                        switch (k) {
                            .ident => |name| {
                                try writeKey(self.writer, name);
                                try self.writer.writeAll(" = ");
                            },
                            .expr => |ke| {
                                try self.writer.writeByte('[');
                                try self.printExpr(ke, 0);
                                try self.writer.writeAll("] = ");
                            },
                        }
                    }
                    try self.printExpr(tf.value, 0);
                }
                try self.writer.writeAll(" }");
            },
            .func => |fn_expr| {
                try self.writer.writeAll("function(");
                for (fn_expr.params, 0..) |p, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writer.writeAll(p);
                }
                if (fn_expr.body.len == 0) {
                    try self.writer.writeAll(") end");
                    return;
                }
                try self.writer.writeAll(")\n");
                self.indent += 1;
                try self.printChunk(fn_expr.body);
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end");
            },
        }
    }

    fn writeIndent(self: *const Printer) Error!void {
        for (0..self.indent) |_| {
            try self.writer.writeAll("  ");
        }
    }
};

fn needsPrefixParens(e: *const Expr) bool {
    return switch (e.*) {
        .ident, .field, .index, .call, .method_call => false,
        else => true,
    };
}

pub fn writeLuaString(writer: *std.Io.Writer, value: []const u8) std.Io.Writer.Error!void {
    try writer.writeByte('\'');
    for (value) |c| {
        switch (c) {
            '\'' => try writer.writeAll("\\'"),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => try writer.writeByte(c),
        }
    }
    try writer.writeByte('\'');
}

test "Lua printer separates negations and quotes non-identifier keys" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const b = Builder.init(arena.allocator());
    var out = std.Io.Writer.Allocating.init(arena.allocator());
    var printer = Printer.init(&out.writer);
    const receiver = try b.call(try b.ident("get"), &.{});
    try printer.printExpr(try b.methodCall(receiver, "goto", &.{try b.intLit(1)}), 0);
    try std.testing.expectEqualStrings("(function(r) local f = r['goto'] return function(...) return f(r, ...) end end)(get())(1)", out.written());
    out.clearRetainingCapacity();
    const negative = try b.unary(.negate, try b.num("-1"));
    try printer.printExpr(try b.table(&.{.{ .key = .{ .ident = "end" }, .value = negative }}), 0);
    try std.testing.expectEqualStrings("{ ['end'] = -(-1) }", out.written());
}

test "lua_ast prints minimal parentheses from operator precedence and folds constants" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const b = Builder.init(arena.allocator());

    const a = try b.ident("a");
    const bv = try b.ident("b");
    const c = try b.ident("c");

    const sum = try b.binary(.add, a, bv);
    const prod = try b.binary(.mul, sum, c);
    const mul_rhs = try b.binary(.add, a, try b.binary(.mul, bv, c));
    const folded_not = try b.unary(.not_op, try b.boolLit(true));
    const folded_str = try b.binary(.concat, try b.str("hello "), try b.str("world"));

    var out = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer out.deinit();
    var p = Printer.init(&out.writer);

    try p.printExpr(prod, 0);
    try std.testing.expectEqualStrings("(a + b) * c", out.written());

    out.clearRetainingCapacity();
    try p.printExpr(mul_rhs, 0);
    try std.testing.expectEqualStrings("a + b * c", out.written());

    out.clearRetainingCapacity();
    try p.printExpr(folded_not, 0);
    try std.testing.expectEqualStrings("false", out.written());

    out.clearRetainingCapacity();
    try p.printExpr(folded_str, 0);
    try std.testing.expectEqualStrings("'hello world'", out.written());
}

test "lua_ast collects exact symbol and builtin usage and measures scoped local slots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const b = Builder.init(alloc);

    var blocks: std.ArrayListUnmanaged(Stmt) = .empty;
    for (0..60) |_| {
        const call_fmt = try b.call(
            try b.field(try b.ident("_B"), "format"),
            &.{ try b.str("%s"), try b.ident("x") },
        );
        const inner = try b.dupeStmts(&.{
            .{ .local_decl = .{ .name = "_t", .init = call_fmt } },
            .{ .local_decl = .{ .name = "_u", .init = try b.ident("_t") } },
            .{ .expr_call = try b.call(try b.ident("_append"), &.{ try b.ident("ctx"), try b.ident("_u") }) },
        });
        try blocks.append(alloc, .{ .do_block = inner });
    }

    try std.testing.expectEqual(@as(usize, 2), maxLocalSlots(blocks.items));

    var usage = UsageSet{};
    defer usage.deinit(alloc);
    try usage.collectStmts(alloc, blocks.items);

    try std.testing.expect(usage.usesIdent("_append"));
    try std.testing.expect(!usage.usesIdent("_open_box"));
    try std.testing.expect(usage.usesBuiltin("format"));
    try std.testing.expect(!usage.usesBuiltin("filter"));
}
