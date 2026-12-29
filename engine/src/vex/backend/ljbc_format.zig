const std = @import("std");

pub const bcdump_head1: u8 = 0x1b;
pub const bcdump_head2: u8 = 'L';
pub const bcdump_head3: u8 = 'J';
pub const bcdump_version: u8 = 0x02;

pub const flag_be: u8 = 0x01;
pub const flag_strip: u8 = 0x02;
pub const flag_ffi: u8 = 0x04;
pub const flag_fr2: u8 = 0x08;

pub const proto_child: u8 = 0x01;
pub const proto_vararg: u8 = 0x02;

pub const uv_local: u16 = 0x8000;
pub const uv_immutable: u16 = 0x4000;

pub const kgc_child: u32 = 0;
pub const kgc_tab: u32 = 1;
pub const kgc_str: u32 = 5;

pub const pri_nil: u16 = 0;
pub const pri_false: u16 = 1;
pub const pri_true: u16 = 2;

pub const jump_bias: i32 = 0x8000;

/// Exact LuaJIT 2.1 bytecode opcode numbering (ISLT..JMP).
pub const Op = enum(u8) {
    islt = 0,
    isge = 1,
    isle = 2,
    isgt = 3,
    iseqv = 4,
    isnev = 5,
    iseqs = 6,
    isnes = 7,
    iseqn = 8,
    isnen = 9,
    iseqp = 10,
    isnep = 11,
    istc = 12,
    isfc = 13,
    ist = 14,
    isf = 15,
    istype = 16,
    isnum = 17,
    mov = 18,
    not = 19,
    unm = 20,
    len = 21,
    addvn = 22,
    subvn = 23,
    mulvn = 24,
    divvn = 25,
    modvn = 26,
    addnv = 27,
    subnv = 28,
    mulnv = 29,
    divnv = 30,
    modnv = 31,
    addvv = 32,
    subvv = 33,
    mulvv = 34,
    divvv = 35,
    modvv = 36,
    pow = 37,
    cat = 38,
    kstr = 39,
    kcdata = 40,
    kshort = 41,
    knum = 42,
    kpri = 43,
    knil = 44,
    uget = 45,
    usetv = 46,
    usets = 47,
    usetn = 48,
    usetp = 49,
    uclo = 50,
    fnew = 51,
    tnew = 52,
    tdup = 53,
    gget = 54,
    gset = 55,
    tgetv = 56,
    tgets = 57,
    tgetb = 58,
    tgetr = 59,
    tsetv = 60,
    tsets = 61,
    tsetb = 62,
    tsetm = 63,
    tsetr = 64,
    callm = 65,
    call = 66,
    callmt = 67,
    callt = 68,
    iterc = 69,
    itern = 70,
    varg = 71,
    isnext = 72,
    retm = 73,
    ret = 74,
    ret0 = 75,
    ret1 = 76,
    fori = 77,
    jfori = 78,
    forl = 79,
    iforl = 80,
    jforl = 81,
    iterl = 82,
    iiterl = 83,
    jiterl = 84,
    loop = 85,
    iloop = 86,
    jloop = 87,
    jmp = 88,
};

pub fn encodeAbc(op: Op, a: u8, b: u8, c: u8) u32 {
    return @as(u32, @backingInt(op)) |
        (@as(u32, a) << 8) |
        (@as(u32, c) << 16) |
        (@as(u32, b) << 24);
}

pub fn encodeAd(op: Op, a: u8, d: u16) u32 {
    return @as(u32, @backingInt(op)) |
        (@as(u32, a) << 8) |
        (@as(u32, d) << 16);
}

pub fn encodeAj(op: Op, a: u8, offset: i32) u32 {
    const biased: u16 = @intCast(offset + jump_bias);
    return encodeAd(op, a, biased);
}

pub fn tnewSize(narr: u16, nhash: u16) u16 {
    const a: u16 = @min(narr, 0x7ff);
    const hbits: u16 = hsize2hbits(nhash);
    return a | (hbits << 11);
}

fn hsize2hbits(s: u16) u16 {
    if (s == 0) return 0;
    if (s == 1) return 1;
    var v: u16 = s - 1;
    var c: u16 = 0;
    while (v > 0) : (v >>= 1) {
        c += 1;
    }
    return c;
}

pub const UpvalDesc = struct {
    slot: u16,
    is_local: bool,
    is_immutable: bool,
    name: []const u8,
};

pub const KgcConst = union(enum) {
    string: []const u8,
    child: *Proto,
    linked: []const u8,
};

pub const Proto = struct {
    flags: u8 = 0,
    numparams: u8 = 0,
    framesize: u8 = 2,
    firstline: u32 = 1,
    lastline: u32 = 1,
    code: std.ArrayListUnmanaged(u32) = .empty,
    lines: std.ArrayListUnmanaged(u32) = .empty,
    upvalues: std.ArrayListUnmanaged(UpvalDesc) = .empty,
    kgc: std.ArrayListUnmanaged(KgcConst) = .empty,
    knum: std.ArrayListUnmanaged(f64) = .empty,

    pub fn emitAbc(self: *Proto, a: std.mem.Allocator, op: Op, ra: u8, rb: u8, rc: u8, line: u32) !u32 {
        const pc: u32 = @intCast(self.code.items.len);
        try self.code.append(a, encodeAbc(op, ra, rb, rc));
        try self.recordLine(a, line);
        return pc;
    }

    pub fn emitAd(self: *Proto, a: std.mem.Allocator, op: Op, ra: u8, d: u16, line: u32) !u32 {
        const pc: u32 = @intCast(self.code.items.len);
        try self.code.append(a, encodeAd(op, ra, d));
        try self.recordLine(a, line);
        return pc;
    }

    pub fn emitAj(self: *Proto, a: std.mem.Allocator, op: Op, ra: u8, offset: i32, line: u32) !u32 {
        const pc: u32 = @intCast(self.code.items.len);
        try self.code.append(a, encodeAj(op, ra, offset));
        try self.recordLine(a, line);
        return pc;
    }

    pub fn patchJump(self: *Proto, pc: u32, target_pc: u32) void {
        const offset: i32 = @as(i32, @intCast(target_pc)) - @as(i32, @intCast(pc)) - 1;
        const biased: u16 = @intCast(offset + jump_bias);
        self.code.items[pc] = (self.code.items[pc] & 0x0000_ffff) | (@as(u32, biased) << 16);
    }

    pub fn patchJumpHere(self: *Proto, pc: u32) void {
        self.patchJump(pc, self.curPc());
    }

    pub fn curPc(self: *const Proto) u32 {
        return @intCast(self.code.items.len);
    }

    pub fn addStrConst(self: *Proto, a: std.mem.Allocator, text: []const u8) !u16 {
        for (self.kgc.items, 0..) |c, i| {
            switch (c) {
                .string => |s| if (std.mem.eql(u8, s, text)) return @intCast(i),
                else => {},
            }
        }
        const idx: u16 = @intCast(self.kgc.items.len);
        try self.kgc.append(a, .{ .string = text });
        return idx;
    }

    pub fn addChildConst(self: *Proto, a: std.mem.Allocator, child: *Proto) !u16 {
        self.flags |= proto_child;
        const idx: u16 = @intCast(self.kgc.items.len);
        try self.kgc.append(a, .{ .child = child });
        return idx;
    }

    pub fn addNumConst(self: *Proto, a: std.mem.Allocator, val: f64) !u16 {
        const bits: u64 = @bitCast(val);
        for (self.knum.items, 0..) |n, i| {
            if (@as(u64, @bitCast(n)) == bits) return @intCast(i);
        }
        const idx: u16 = @intCast(self.knum.items.len);
        try self.knum.append(a, val);
        return idx;
    }

    fn recordLine(self: *Proto, a: std.mem.Allocator, line: u32) !void {
        const ln = if (line == 0) self.firstline else line;
        if (self.lines.items.len == 0) {
            self.firstline = ln;
            self.lastline = ln;
        } else {
            if (ln < self.firstline) self.firstline = ln;
            if (ln > self.lastline) self.lastline = ln;
        }
        try self.lines.append(a, ln);
    }
};

pub fn serializeDump(
    allocator: std.mem.Allocator,
    chunkname: []const u8,
    root: *const Proto,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    // Header: ESC 'L' 'J' version flags [namelen name*]
    try out.appendSlice(allocator, &.{ bcdump_head1, bcdump_head2, bcdump_head3, bcdump_version, flag_fr2 });
    try writeUleb128(&out, allocator, @intCast(chunkname.len));
    try out.appendSlice(allocator, chunkname);

    try writeProto(&out, allocator, root);

    // Footer: 0x00
    try out.append(allocator, 0x00);
    return out.toOwnedSlice(allocator);
}

fn writeProto(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, pt: *const Proto) !void {
    // Emit child prototypes in ascending KGC index order (0..sizekgc-1).
    // The reader pushes each child onto the stack and pops in reverse KGC stream order.
    for (pt.kgc.items) |k| {
        switch (k) {
            .child => |child| try writeProto(out, allocator, child),
            .linked => |protos| try out.appendSlice(allocator, protos),
            .string => {},
        }
    }

    var body: std.ArrayListUnmanaged(u8) = .empty;
    defer body.deinit(allocator);

    const numbc: u32 = @intCast(pt.code.items.len);
    const numline: u32 = if (pt.lastline >= pt.firstline) pt.lastline - pt.firstline else 0;

    // Build debug block first so we know exact debuglen
    var dbg: std.ArrayListUnmanaged(u8) = .empty;
    defer dbg.deinit(allocator);

    if (numbc > 0) {
        if (numline < 256) {
            for (pt.lines.items) |ln| {
                const delta: u8 = @intCast(ln - pt.firstline);
                try dbg.append(allocator, delta);
            }
        } else if (numline < 65536) {
            for (pt.lines.items) |ln| {
                const delta: u16 = @intCast(ln - pt.firstline);
                try writeU16Le(&dbg, allocator, delta);
            }
        } else {
            for (pt.lines.items) |ln| {
                const delta: u32 = ln - pt.firstline;
                try writeU32Le(&dbg, allocator, delta);
            }
        }
        // uvinfo: NUL-terminated name per upvalue
        for (pt.upvalues.items) |uv| {
            try dbg.appendSlice(allocator, uv.name);
            try dbg.append(allocator, 0);
        }
        // varinfo terminator
        try dbg.append(allocator, 0);
    }

    // Prototype header
    try body.append(allocator, pt.flags);
    try body.append(allocator, pt.numparams);
    try body.append(allocator, pt.framesize);
    try body.append(allocator, @intCast(pt.upvalues.items.len));
    try writeUleb128(&body, allocator, @intCast(pt.kgc.items.len));
    try writeUleb128(&body, allocator, @intCast(pt.knum.items.len));
    try writeUleb128(&body, allocator, numbc);
    try writeUleb128(&body, allocator, @intCast(dbg.items.len));
    if (dbg.items.len > 0) {
        try writeUleb128(&body, allocator, pt.firstline);
        try writeUleb128(&body, allocator, numline);
    }

    // Bytecode words
    for (pt.code.items) |ins| {
        try writeU32Le(&body, allocator, ins);
    }

    // Upvalue descriptors: PROTO_UV_IMMUTABLE is only encoded when PROTO_UV_LOCAL is set;
    // non-local upvalues index parent->uvptr[v] directly without masking.
    for (pt.upvalues.items) |uv| {
        const word: u16 = if (uv.is_local)
            (uv.slot & 0x00ff) | uv_local | (if (uv.is_immutable) uv_immutable else 0)
        else
            uv.slot;
        try writeU16Le(&body, allocator, word);
    }

    // KGC constants in REVERSE index order (sizekgc-1 down to 0)
    var ki: usize = pt.kgc.items.len;
    while (ki > 0) {
        ki -= 1;
        switch (pt.kgc.items[ki]) {
            .child, .linked => try writeUleb128(&body, allocator, kgc_child),
            .string => |s| {
                try writeUleb128(&body, allocator, kgc_str + @as(u32, @intCast(s.len)));
                try body.appendSlice(allocator, s);
            },
        }
    }

    // KNUM constants (33-bit ULEB128)
    for (pt.knum.items) |val| {
        try writeKnum(&body, allocator, val);
    }

    // Debug block
    try body.appendSlice(allocator, dbg.items);

    // Emit lengthU + body
    try writeUleb128(out, allocator, @intCast(body.items.len));
    try out.appendSlice(allocator, body.items);
}

fn writeKnum(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, val: f64) !void {
    const bits: u64 = @bitCast(val);
    // Avoid encoding -0.0 as int32 0
    if (bits != 0x8000_0000_0000_0000 and val >= -2147483648.0 and val <= 2147483647.0) {
        const iv: i32 = @intFromFloat(val);
        if (@as(f64, @floatFromInt(iv)) == val) {
            try writeUleb128Bit33(out, allocator, @bitCast(iv), 0);
            return;
        }
    }
    const lo: u32 = @truncate(bits);
    const hi: u32 = @truncate(bits >> 32);
    try writeUleb128Bit33(out, allocator, lo, 1);
    try writeUleb128(out, allocator, hi);
}

fn writeUleb128(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, value: u32) !void {
    var v = value;
    while (true) {
        var b: u8 = @intCast(v & 0x7f);
        v >>= 7;
        if (v != 0) b |= 0x80;
        try out.append(allocator, b);
        if (v == 0) break;
    }
}

fn writeUleb128Bit33(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, value: u32, lsb: u1) !void {
    var b: u8 = @intCast(((value & 0x3f) << 1) | @as(u32, lsb));
    var v: u32 = value >> 6;
    if (v != 0) b |= 0x80;
    try out.append(allocator, b);
    while (v != 0) {
        b = @intCast(v & 0x7f);
        v >>= 7;
        if (v != 0) b |= 0x80;
        try out.append(allocator, b);
    }
}

fn writeU16Le(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, v: u16) !void {
    try out.appendSlice(allocator, &.{ @truncate(v), @truncate(v >> 8) });
}

fn writeU32Le(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, v: u32) !void {
    try out.appendSlice(allocator, &.{
        @truncate(v),
        @truncate(v >> 8),
        @truncate(v >> 16),
        @truncate(v >> 24),
    });
}
