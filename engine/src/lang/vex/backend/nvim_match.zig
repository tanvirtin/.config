const ir = @import("../ir.zig");
const nvim = @import("nvim.zig");

const LuaEmitter = nvim.LuaEmitter;

pub fn emitMatchExpr(self: *LuaEmitter, dst: u32, me: anytype) anyerror!void {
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
            try emitArmBody(self, dst, done_r, arm);
            self.indent -= 1;
            try self.writeIndent();
            try self.w.writeAll("end\n");
        } else {
            try emitArmBody(self, dst, done_r, arm);
        }
        self.indent -= 1;
        try self.writeIndent();
        try self.w.writeAll("end\n");
    }
}

fn emitArmBody(self: *LuaEmitter, dst: u32, done_r: u32, arm: ir.MatchArm) anyerror!void {
    for (arm.binds) |bs| try self.emitStmt(bs);
    if (arm.guard) |g| {
        const gr = try self.emitExpr(g);
        try self.writeIndent();
        try self.w.print("if _t{d} then\n", .{gr});
        self.indent += 1;
        try emitArmResult(self, dst, done_r, arm.body);
        self.indent -= 1;
        try self.writeIndent();
        try self.w.writeAll("end\n");
    } else {
        try emitArmResult(self, dst, done_r, arm.body);
    }
}

fn emitArmResult(self: *LuaEmitter, dst: u32, done_r: u32, body: *const ir.Expr) anyerror!void {
    const br = try self.emitExpr(body);
    try self.writeIndent();
    try self.w.print("_t{d} = _t{d}\n", .{ dst, br });
    try self.writeIndent();
    try self.w.print("_t{d} = true\n", .{done_r});
}
