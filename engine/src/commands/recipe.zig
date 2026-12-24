const std = @import("std");
const runtime = @import("../lib/runtime.zig");
const fs = @import("../lib/fs.zig");
const output = @import("../lib/output.zig");
const Lock = @import("../core/lock.zig");
const lock = @import("lock.zig");
const shared = @import("shared.zig");
const Recipe = @import("../core/recipe.zig");
const Engine = @import("../schemalang/engine.zig").Engine;
const diag = @import("../schemalang/diagnostic.zig");

pub const meta = .{
    .name = "recipe",
    .description = "Run a named recipe (scans environment/recipes/ directory)",
};

pub fn execute(allocator: std.mem.Allocator, args: []const []const u8) u8 {
    const paths = shared.paths(allocator) orelse return 1;

    var search = paths.recipeSearch(allocator) catch {
        output.err("could not resolve recipes directories", .{});
        return 1;
    };
    defer search.deinit(allocator);

    if (args.len == 0) {
        listRecipes(allocator, search);
        return 0;
    }

    const locked = args.len == 2 and std.mem.eql(u8, args[1], "--locked");
    if ((!locked and args.len != 1) or std.mem.startsWith(u8, args[0], "--")) return output.ExitCode.usage;
    if (locked or lock.present(allocator, paths)) {
        const snapshot = lock.prepare(allocator, paths, true) orelse return 1;
        return runLocked(allocator, snapshot, args[0]);
    }
    const name = args[0];
    const found = search.resolve(allocator, name) catch {
        output.err("allocation failed", .{});
        return 1;
    } orelse {
        output.err("recipe not found: {s}", .{name});
        output.plain("Run 'tin recipe' to see available recipes.", .{});
        return 1;
    };
    defer allocator.free(found.path);

    const content = fs.readFileAlloc(allocator, found.path) catch {
        output.err("could not read recipe: {s}", .{name});
        return 1;
    };
    defer allocator.free(content);

    if (validateRecipe(allocator, &paths, found.path)) return 1;

    const recipe = Recipe.parse(allocator, content) catch {
        output.err("failed to parse recipe: {s}", .{name});
        return 1;
    };

    return run(allocator, recipe);
}

pub fn runLocked(allocator: std.mem.Allocator, snapshot: *const Lock, name: []const u8) u8 {
    const recipe = snapshot.catalog.get(name) orelse {
        output.err("recipe is not locked: {s}", .{name});
        return 1;
    };
    return run(allocator, recipe);
}

fn run(allocator: std.mem.Allocator, recipe: Recipe) u8 {
    output.record(.info, .{ .action = "recipe", .target = recipe.name, .status = "start" }, "running recipe: {s}", .{recipe.name});
    recipe.execute(allocator) catch {
        output.record(.err, .{ .action = "recipe", .target = recipe.name, .status = "failed" }, "recipe failed: {s}", .{recipe.name});
        return 1;
    };
    output.record(.success, .{ .action = "recipe", .target = recipe.name, .status = "complete" }, "recipe complete: {s}", .{recipe.name});
    return 0;
}

fn validateRecipe(allocator: std.mem.Allocator, paths: anytype, recipe_path: []const u8) bool {
    const schemas_dir = paths.schemasDir(allocator) catch {
        output.err("could not resolve schemas directory", .{});
        return true;
    };
    defer allocator.free(schemas_dir);

    var engine = Engine.initWithSchemasDir(allocator, schemas_dir) catch {
        output.err("could not initialize schema engine", .{});
        return true;
    };
    defer engine.deinit();

    const diagnostics = engine.validateFile(allocator, schemas_dir, "recipe.yaml", recipe_path) catch {
        output.err("internal validation error", .{});
        return true;
    };

    if (diagnostics.len > 0) {
        output.err("recipe failed validation: {s}", .{recipe_path});
        diag.printDiagnostics(diagnostics);
        return true;
    }
    return false;
}

fn listRecipes(allocator: std.mem.Allocator, search: anytype) void {
    output.info("available recipes:", .{});

    var total: usize = 0;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer {
        var it = seen.keyIterator();
        while (it.next()) |k| allocator.free(k.*);
        seen.deinit(allocator);
    }

    for (search.layers[0..search.count]) |layer| {
        var dir = std.Io.Dir.openDirAbsolute(runtime.io(), layer.dir, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io());

        var iter = dir.iterate();
        while (iter.next(runtime.io()) catch null) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.endsWith(u8, entry.name, ".yml")) continue;

            const name = allocator.dupe(u8, entry.name[0 .. entry.name.len - 4]) catch continue;
            if (seen.contains(name)) {
                allocator.free(name);
                continue;
            }

            const path = std.fmt.allocPrint(allocator, "{s}/{s}", .{ layer.dir, entry.name }) catch {
                allocator.free(name);
                continue;
            };
            defer allocator.free(path);
            const content = fs.readFileAlloc(allocator, path) catch {
                allocator.free(name);
                continue;
            };
            defer allocator.free(content);
            const recipe = Recipe.parse(allocator, content) catch {
                allocator.free(name);
                continue;
            };

            seen.put(allocator, name, {}) catch {
                allocator.free(name);
                continue;
            };
            output.plain("  {s:<12} [{s}] {s}", .{ recipe.name, layer.origin, recipe.description orelse "" });
            total += 1;
        }
    }

    if (total == 0) {
        output.plain("  (none)", .{});
    }
}
