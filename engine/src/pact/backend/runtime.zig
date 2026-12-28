const std = @import("std");
const ast = @import("lua_ast.zig");

pub const Helper = enum {
    sanitize,
    display_width,
    ensure_line,
    append,
    ensure_hl,
    patch_buffer,
    sync_timers,
    sync_input,
    read_buffer,
    read_cursor,
    read_diagnostics,
    read_editor,
    editor_action,

    fn dependencies(self: Helper) []const Helper {
        return switch (self) {
            .sanitize, .display_width, .ensure_line, .ensure_hl, .sync_timers, .sync_input, .read_buffer, .read_cursor, .read_diagnostics, .read_editor, .editor_action => &.{},
            .append => &.{ .sanitize, .ensure_line },
            .patch_buffer => &.{.ensure_hl},
        };
    }

    fn source(self: Helper) []const u8 {
        return switch (self) {
            inline else => |id| @embedFile("../runtime/" ++ @tagName(id) ++ ".lua"),
        };
    }

    fn symbol(self: Helper) []const u8 {
        return switch (self) {
            inline else => |id| "_" ++ @tagName(id),
        };
    }
};

pub const Registry = struct {
    emitted: std.EnumSet(Helper) = .empty,
    visiting: std.EnumSet(Helper) = .empty,

    pub fn requireUsed(self: *Registry, b: ast.Builder, out: *std.ArrayListUnmanaged(ast.Stmt), usage: *const ast.UsageSet) !void {
        inline for (@typeInfo(Helper).@"enum".field_values) |value| {
            const id: Helper = @fromBackingInt(@intCast(value));
            if (usage.usesIdent(id.symbol())) try self.require(b, out, id);
        }
    }

    pub fn require(self: *Registry, b: ast.Builder, out: *std.ArrayListUnmanaged(ast.Stmt), id: Helper) (error{CyclicHelper} || std.mem.Allocator.Error)!void {
        if (self.emitted.contains(id)) return;
        if (self.visiting.contains(id)) return error.CyclicHelper;
        self.visiting.insert(id);
        defer self.visiting.remove(id);

        var deps: std.ArrayListUnmanaged(ast.TableField) = .empty;
        for (id.dependencies()) |dep| {
            try self.require(b, out, dep);
            try deps.append(b.alloc, .{
                .key = .{ .ident = @tagName(dep) },
                .value = try b.ident(dep.symbol()),
            });
        }
        const chunk = try b.funcExpr(&.{}, &.{.{ .raw_block = id.source() }});
        const factory = try b.call(chunk, &.{});
        const exports = try b.call(factory, &.{try b.table(deps.items)});
        try out.append(b.alloc, .{ .local_decl = .{
            .name = id.symbol(),
            .init = try b.field(exports, @tagName(id)),
        } });
        self.emitted.insert(id);
    }
};

test "text dependencies precede their users and stay unique across roots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const b = ast.Builder.init(arena.allocator());
    var out: std.ArrayListUnmanaged(ast.Stmt) = .empty;
    var registry: Registry = .{};
    try registry.require(b, &out, .append);
    try registry.require(b, &out, .sanitize);
    try registry.require(b, &out, .append);
    try std.testing.expectEqual(3, out.items.len);
    try std.testing.expectEqualStrings("_sanitize", out.items[0].local_decl.name);
    try std.testing.expectEqualStrings("_ensure_line", out.items[1].local_decl.name);
    try std.testing.expectEqualStrings("_append", out.items[2].local_decl.name);
    try registry.require(b, &out, .patch_buffer);
    try std.testing.expectEqual(5, out.items.len);
    try std.testing.expectEqualStrings("_ensure_hl", out.items[3].local_decl.name);
    try std.testing.expectEqualStrings("_patch_buffer", out.items[4].local_decl.name);
    registry.visiting.insert(.display_width);
    try std.testing.expectError(error.CyclicHelper, registry.require(b, &out, .display_width));
}
