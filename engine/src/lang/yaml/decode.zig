const std = @import("std");
const value_mod = @import("value.zig");

const Value = value_mod.Value;

pub const DecodeError = error{
    InvalidYaml,
    OutOfMemory,
    TypeMismatch,
    MissingField,
};

pub fn decode(comptime T: type, allocator: std.mem.Allocator, val: Value) DecodeError!T {
    const info = @typeInfo(T);

    if (info == .optional) {
        if (val.tree.nodes.items[val.idx].tag == .null) return null;
        return try decode(info.optional.child, allocator, val);
    }

    if (T == []const u8) {
        const s = val.getString() orelse return DecodeError.TypeMismatch;
        return allocator.dupe(u8, s) catch return DecodeError.OutOfMemory;
    }

    if (T == bool) return val.getBool() orelse DecodeError.TypeMismatch;

    if (info == .int) {
        const s = val.getString() orelse return DecodeError.TypeMismatch;
        return std.fmt.parseInt(T, s, 10) catch return DecodeError.TypeMismatch;
    }

    if (info == .float) {
        const s = val.getString() orelse return DecodeError.TypeMismatch;
        return std.fmt.parseFloat(T, s) catch return DecodeError.TypeMismatch;
    }

    if (info == .@"enum") {
        const s = val.getString() orelse return DecodeError.TypeMismatch;
        return std.meta.stringToEnum(T, s) orelse return DecodeError.TypeMismatch;
    }

    if (info == .pointer and info.pointer.size == .slice and info.pointer.attrs.@"const") {
        const Child = info.pointer.child;

        const seq = try val.getSequence() orelse return DecodeError.TypeMismatch;
        var items: std.ArrayListUnmanaged(Child) = .empty;
        defer items.deinit(allocator);

        for (seq) |item| {
            const decoded = try decode(Child, allocator, item);
            try items.append(allocator, decoded);
        }
        return items.toOwnedSlice(allocator) catch return DecodeError.OutOfMemory;
    }

    if (info == .@"struct") {
        var result: T = undefined;

        const fields = info.@"struct";
        inline for (fields.field_names, fields.field_types, fields.field_attrs) |name, FieldType, attrs| {
            const field_val = val.getMapping(name);

            if (field_val) |fv| {
                @field(result, name) = try decode(FieldType, allocator, fv);
            } else if (@typeInfo(FieldType) == .optional) {
                @field(result, name) = null;
            } else if (attrs.defaultValue(FieldType)) |default| {
                @field(result, name) = default;
            } else {
                return DecodeError.MissingField;
            }
        }

        return result;
    }

    return DecodeError.TypeMismatch;
}
