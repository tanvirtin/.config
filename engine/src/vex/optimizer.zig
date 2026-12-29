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
