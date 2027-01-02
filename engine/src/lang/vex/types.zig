const std = @import("std");

pub const TypeId = u32;

pub const ty_number: TypeId = 0;
pub const ty_bool: TypeId = 1;
pub const ty_text: TypeId = 2;
pub const ty_void: TypeId = 3;
pub const ty_error: TypeId = 4;
pub const ty_never: TypeId = 5;
pub const ty_none_lit: TypeId = 6;
pub const ty_invalid: TypeId = 7;

pub const ReturnKind = union(enum) {
    void_ret,
    single: TypeId,
    fallible: ?TypeId, // null => `-> Error?`, non-null => `-> T, Error?`
};

pub const Type = union(enum) {
    number,
    bool_ty,
    text,
    void_ty,
    error_ty,
    never,
    none_lit,
    invalid,
    optional: TypeId,
    list: TypeId,
    map: struct {
        key: TypeId,
        val: TypeId,
    },
    struct_ty: u32,
    enum_ty: u32,
    opaque_ty: u32,
    fn_ty: struct {
        params: []const TypeId,
        ret: ReturnKind,
    },
    task: ReturnKind,
};

pub const OpaqueDef = struct {
    name: []const u8,
};

pub const StructFieldDef = struct {
    name: []const u8,
    ty: TypeId,
    has_default: bool,
};

pub const StructDef = struct {
    is_store: bool = false,
    name: []const u8,
    fields: []const StructFieldDef,

    pub fn findField(self: *const StructDef, name: []const u8) ?usize {
        for (self.fields, 0..) |f, i| {
            if (std.mem.eql(u8, f.name, name)) return i;
        }
        return null;
    }
};

pub const EnumBacking = enum {
    none,
    text,
    number,
};

pub const VariantField = struct {
    name: []const u8,
    ty: TypeId,
};

pub const VariantDef = struct {
    name: []const u8,
    tag: i32,
    text_val: ?[]const u8,
    num_val: ?f64,
    fields: []const VariantField,
};

pub const EnumDef = struct {
    async_value: ?TypeId = null,
    name: []const u8,
    backing: EnumBacking,
    is_tagged: bool,
    variants: []const VariantDef,

    pub fn findVariant(self: *const EnumDef, name: []const u8) ?usize {
        for (self.variants, 0..) |v, i| {
            if (std.mem.eql(u8, v.name, name)) return i;
        }
        return null;
    }
};

pub const TypeTable = struct {
    action_status: ?TypeId = null,
    types: std.ArrayListUnmanaged(Type) = .empty,
    structs: std.ArrayListUnmanaged(StructDef) = .empty,
    enums: std.ArrayListUnmanaged(EnumDef) = .empty,
    opaques: std.ArrayListUnmanaged(OpaqueDef) = .empty,

    pub fn init(allocator: std.mem.Allocator) !TypeTable {
        var self = TypeTable{};
        try self.types.appendSlice(allocator, &.{
            .number,
            .bool_ty,
            .text,
            .void_ty,
            .error_ty,
            .never,
            .none_lit,
            .invalid,
        });
        return self;
    }

    pub fn get(self: *const TypeTable, id: TypeId) Type {
        return self.types.items[id];
    }

    pub fn intern(self: *TypeTable, allocator: std.mem.Allocator, t: Type) !TypeId {
        for (self.types.items, 0..) |existing, i| {
            if (typesEql(existing, t)) return @intCast(i);
        }
        const id: TypeId = @intCast(self.types.items.len);
        try self.types.append(allocator, t);
        return id;
    }

    pub fn makeOptional(self: *TypeTable, allocator: std.mem.Allocator, inner: TypeId) !TypeId {
        return self.intern(allocator, .{ .optional = inner });
    }

    pub fn makeList(self: *TypeTable, allocator: std.mem.Allocator, elem: TypeId) !TypeId {
        return self.intern(allocator, .{ .list = elem });
    }

    pub fn makeMap(self: *TypeTable, allocator: std.mem.Allocator, key: TypeId, val: TypeId) !TypeId {
        return self.intern(allocator, .{ .map = .{ .key = key, .val = val } });
    }

    pub fn makeActionStatus(self: *TypeTable, a: std.mem.Allocator) !TypeId {
        if (self.action_status) |id| return id;
        const idx: u32 = @intCast(self.structs.items.len);
        const fields = try a.dupe(StructFieldDef, &.{
            .{ .name = "pending", .ty = ty_bool, .has_default = false },
            .{ .name = "error", .ty = try self.makeOptional(a, ty_error), .has_default = false },
        });
        try self.structs.append(a, .{ .name = "ActionStatus", .fields = fields });
        const id = try self.intern(a, .{ .struct_ty = idx });
        self.action_status = id;
        return id;
    }

    pub fn makeAsync(self: *TypeTable, a: std.mem.Allocator, value: TypeId) !TypeId {
        for (self.enums.items, 0..) |def, idx| {
            if (def.async_value == value) return self.intern(a, .{ .enum_ty = @intCast(idx) });
        }
        const idx: u32 = @intCast(self.enums.items.len);
        const fields = try a.alloc(VariantField, 3);
        fields[0] = .{ .name = "value", .ty = value };
        fields[1] = .{ .name = "err", .ty = ty_error };
        fields[2] = .{ .name = "prev", .ty = try self.makeOptional(a, value) };
        const variants = try a.alloc(VariantDef, 5);
        for ([_][]const u8{ "idle", "loading", "refreshing", "ready", "failed" }, 0..) |name, tag| {
            variants[tag] = .{
                .name = name,
                .tag = @intCast(tag),
                .text_val = null,
                .num_val = null,
                .fields = switch (tag) {
                    2, 3 => fields[0..1],
                    4 => fields[1..],
                    else => &.{},
                },
            };
        }
        try self.enums.append(a, .{ .name = "Async", .async_value = value, .backing = .none, .is_tagged = true, .variants = variants });
        return self.intern(a, .{ .enum_ty = idx });
    }

    pub fn makeTask(self: *TypeTable, allocator: std.mem.Allocator, ret: ReturnKind) !TypeId {
        return self.intern(allocator, .{ .task = ret });
    }

    pub fn isOptional(self: *const TypeTable, id: TypeId) bool {
        return switch (self.get(id)) {
            .optional => true,
            else => false,
        };
    }

    pub fn unwrapOptional(self: *const TypeTable, id: TypeId) ?TypeId {
        return switch (self.get(id)) {
            .optional => |inner| inner,
            else => null,
        };
    }

    pub fn isValidMapKey(self: *const TypeTable, id: TypeId) bool {
        return switch (self.get(id)) {
            .text, .number => true,
            .enum_ty => |eidx| !self.enums.items[eidx].is_tagged,
            else => false,
        };
    }

    pub fn canAssign(self: *const TypeTable, expected: TypeId, actual: TypeId) bool {
        if (expected == ty_invalid or actual == ty_invalid) return true;
        if (actual == ty_never) return true;
        if (expected == actual) return true;
        return switch (self.get(expected)) {
            .optional => |inner| actual == ty_none_lit or self.canAssign(inner, actual),
            else => false,
        };
    }

    pub fn canEquate(self: *const TypeTable, a: TypeId, b: TypeId) bool {
        if (a == ty_invalid or b == ty_invalid) return true;
        if (a == ty_never or b == ty_never) return true;
        if (a == b) {
            return switch (self.get(a)) {
                .fn_ty, .list, .map, .void_ty, .opaque_ty, .task => false,
                else => true,
            };
        }
        if (self.isOptional(a) and b == ty_none_lit) return true;
        if (self.isOptional(b) and a == ty_none_lit) return true;
        if (self.unwrapOptional(a)) |inner| return self.canEquate(inner, b);
        if (self.unwrapOptional(b)) |inner| return self.canEquate(a, inner);
        return false;
    }
};

fn typesEql(a: Type, b: Type) bool {
    const Tag = std.meta.Tag(Type);
    if (@as(Tag, a) != @as(Tag, b)) return false;
    return switch (a) {
        .number, .bool_ty, .text, .void_ty, .error_ty, .never, .none_lit, .invalid => true,
        .optional => |x| x == b.optional,
        .list => |x| x == b.list,
        .map => |m| m.key == b.map.key and m.val == b.map.val,
        .struct_ty => |s| s == b.struct_ty,
        .enum_ty => |e| e == b.enum_ty,
        .opaque_ty => |o| o == b.opaque_ty,
        .task => |ra| blk: {
            const rb = b.task;
            const RTag = std.meta.Tag(ReturnKind);
            if (@as(RTag, ra) != @as(RTag, rb)) break :blk false;
            break :blk switch (ra) {
                .void_ret => true,
                .single => |sa| sa == rb.single,
                .fallible => |oa| oa == rb.fallible,
            };
        },
        .fn_ty => |fa| blk: {
            const fb = b.fn_ty;
            if (fa.params.len != fb.params.len) break :blk false;
            for (fa.params, fb.params) |pa, pb| {
                if (pa != pb) break :blk false;
            }
            const RTag = std.meta.Tag(ReturnKind);
            if (@as(RTag, fa.ret) != @as(RTag, fb.ret)) break :blk false;
            break :blk switch (fa.ret) {
                .void_ret => true,
                .single => |sa| sa == fb.ret.single,
                .fallible => |oa| oa == fb.ret.fallible,
            };
        },
    };
}

pub fn writeType(table: *const TypeTable, writer: *std.Io.Writer, tid: TypeId) std.Io.Writer.Error!void {
    if (tid >= table.types.items.len) {
        try writer.writeAll("<invalid>");
        return;
    }
    switch (table.types.items[tid]) {
        .number => try writer.writeAll("Number"),
        .bool_ty => try writer.writeAll("Bool"),
        .text => try writer.writeAll("Text"),
        .void_ty => try writer.writeAll("Void"),
        .error_ty => try writer.writeAll("Error"),
        .never => try writer.writeAll("Never"),
        .none_lit => try writer.writeAll("none"),
        .invalid => try writer.writeAll("<invalid>"),
        .struct_ty => |idx| try writer.writeAll(table.structs.items[idx].name),
        .enum_ty => |idx| {
            const def = table.enums.items[idx];
            try writer.writeAll(def.name);
            if (def.async_value) |value| {
                try writer.writeByte('<');
                try writeType(table, writer, value);
                try writer.writeByte('>');
            }
        },
        .opaque_ty => |idx| try writer.writeAll(table.opaques.items[idx].name),
        .optional => |inner| {
            try writeType(table, writer, inner);
            try writer.writeByte('?');
        },
        .list => |inner| {
            try writer.writeAll("List<");
            try writeType(table, writer, inner);
            try writer.writeByte('>');
        },
        .map => |pair| {
            try writer.writeAll("Map<");
            try writeType(table, writer, pair.key);
            try writer.writeAll(", ");
            try writeType(table, writer, pair.val);
            try writer.writeByte('>');
        },
        .task => try writer.writeAll("Task"),
        .fn_ty => |func| {
            try writer.writeAll("function(");
            for (func.params, 0..) |param, idx| {
                if (idx > 0) try writer.writeAll(", ");
                try writeType(table, writer, param);
            }
            try writer.writeByte(')');
            if (func.ret != .void_ret) try writer.writeAll(" -> ");
            switch (func.ret) {
                .void_ret => {},
                .single => |ty| try writeType(table, writer, ty),
                .fallible => |val| {
                    if (val) |ty| {
                        try writeType(table, writer, ty);
                        try writer.writeAll(", ");
                    }
                    try writer.writeAll("Error?");
                },
            }
        },
    }
}

pub fn formatType(allocator: std.mem.Allocator, table: *const TypeTable, tid: TypeId) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    try writeType(table, &out.writer, tid);
    return out.toOwnedSlice();
}
