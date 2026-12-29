const std = @import("std");
const runtime = @import("foundation").runtime;
const fs = @import("foundation").fs;
const output = @import("foundation").output;
const Paths = @import("../core/environment/paths.zig").Paths;

pub const meta = .{
    .name = "schema",
    .description = "Browse built-in YAML validation schemas",
};

pub fn schemasDir(allocator: std.mem.Allocator) ?[]const u8 {
    const paths = Paths.init(allocator) catch return null;
    return paths.schemasDir(allocator) catch null;
}

pub fn resolveSchemaRef(allocator: std.mem.Allocator, schemas_dir: []const u8, ref: []const u8) ?[]u8 {
    if (std.mem.indexOfScalar(u8, ref, '/') != null or
        std.mem.endsWith(u8, ref, ".yaml") or
        std.mem.endsWith(u8, ref, ".yml"))
    {
        return allocator.dupe(u8, ref) catch return null;
    }
    const candidate = std.fmt.allocPrint(allocator, "{s}/{s}.yaml", .{ schemas_dir, ref }) catch return null;
    std.Io.Dir.cwd().access(runtime.io(), candidate, .{}) catch {
        allocator.free(candidate);
        return null;
    };
    return candidate;
}

fn listSchemas(allocator: std.mem.Allocator, dir_path: []const u8) u8 {
    var dir = std.Io.Dir.cwd().openDir(runtime.io(), dir_path, .{ .iterate = true }) catch {
        output.err("could not open schemas directory: {s}", .{dir_path});
        return 2;
    };
    defer dir.close(runtime.io());

    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer {
        for (names.items) |n| allocator.free(n);
        names.deinit(allocator);
    }
    var it = dir.iterate();
    while (it.next(runtime.io()) catch null) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".yaml")) continue;
        const name = allocator.dupe(u8, entry.name[0 .. entry.name.len - 5]) catch continue;
        names.append(allocator, name) catch {
            allocator.free(name);
            continue;
        };
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    for (names.items) |n| output.plain("{s}", .{n});
    return 0;
}

pub fn execute(allocator: std.mem.Allocator, args: []const []const u8) u8 {
    const sub = if (args.len > 0) args[0] else "list";

    const dir_path = schemasDir(allocator) orelse {
        output.err("could not resolve schemas directory", .{});
        return 2;
    };
    defer allocator.free(dir_path);

    if (std.mem.eql(u8, sub, "list")) {
        return listSchemas(allocator, dir_path);
    }

    if (args.len < 2) {
        output.err("usage: tin schema <list|show|path> [name]", .{});
        return 2;
    }
    const name = args[1];

    const resolved = resolveSchemaRef(allocator, dir_path, name) orelse {
        output.err("unknown schema: {s}", .{name});
        return 2;
    };
    defer allocator.free(resolved);

    if (std.mem.eql(u8, sub, "path")) {
        const abs = fs.realPathAlloc(allocator, std.Io.Dir.cwd(), resolved) catch {
            output.err("could not resolve schema file: {s}", .{resolved});
            return 2;
        };
        defer allocator.free(abs);
        output.plain("{s}", .{abs});
        return 0;
    }

    if (std.mem.eql(u8, sub, "show")) {
        const content = fs.readFileAlloc(allocator, resolved) catch {
            output.err("could not read schema file: {s}", .{resolved});
            return 2;
        };
        defer allocator.free(content);
        output.plain("{s}", .{content});
        return 0;
    }

    output.err("unknown subcommand: {s} (expected list|show|path)", .{sub});
    return 2;
}

test "resolveSchemaRef always returns caller-owned paths without leaking" {
    const allocator = std.testing.allocator;

    const direct = resolveSchemaRef(allocator, "src/lang/schema/schemas", "custom/my.yaml").?;
    defer allocator.free(direct);
    try std.testing.expectEqualStrings("custom/my.yaml", direct);

    const builtin = resolveSchemaRef(allocator, "src/lang/schema/schemas", "recipe").?;
    defer allocator.free(builtin);
    try std.testing.expectEqualStrings("src/lang/schema/schemas/recipe.yaml", builtin);

    try std.testing.expect(resolveSchemaRef(allocator, "src/lang/schema/schemas", "nonexistent_schema_xyz") == null);
}
