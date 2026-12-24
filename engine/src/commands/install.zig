const std = @import("std");
const output = @import("../lib/output.zig");
const shared = @import("shared.zig");
const link = @import("../commands/link.zig");
const fonts = @import("../commands/fonts.zig");
const lock = @import("lock.zig");
const recipe = @import("../commands/recipe.zig");
const Environment = @import("../core/environment.zig");

pub const meta = .{
    .name = "install",
    .description = "Full environment bootstrap from tinrc.yml",
};

pub fn execute(allocator: std.mem.Allocator, args: []const []const u8) u8 {
    const paths = shared.paths(allocator) orelse return output.ExitCode.failure;

    const locked = args.len == 1 and std.mem.eql(u8, args[0], "--locked");
    if (!locked and args.len != 0) return output.ExitCode.usage;
    const snapshot = if (locked or lock.present(allocator, paths)) lock.prepare(allocator, paths, true) orelse return 1 else null;

    const loaded_config = Environment.Config.load(allocator, paths) catch {
        output.err("install aborted: configuration could not be loaded", .{});
        return output.ExitCode.failure;
    };
    const config = loaded_config orelse {
        output.warn("no tinrc.yml found — nothing to install", .{});
        return output.ExitCode.success;
    };

    const steps = Environment.RecipeManager.getInstallSteps(allocator, config) catch {
        output.err("could not read install steps from tinrc.yml", .{});
        return output.ExitCode.failure;
    };

    if (snapshot) |verified| {
        for (steps) |step| {
            if (step != .recipes) continue;
            for (step.recipes) |name| {
                if (!verified.catalog.contains(name)) {
                    output.err("recipe is not locked: {s}", .{name});
                    return 1;
                }
            }
        }
    }

    if (steps.len == 0) {
        output.warn("no install steps defined in tinrc.yml", .{});
        return output.ExitCode.success;
    }

    output.info("installing .tin environment...\n", .{});

    var hard_failures: usize = 0;
    var partial_failures: usize = 0;
    for (steps) |step| {
        switch (step) {
            .link => accountStep(link.execute(allocator, &.{}), &hard_failures, &partial_failures),
            .fonts => accountStep(fonts.execute(allocator, &.{}), &hard_failures, &partial_failures),
            .recipes => |names| {
                for (names) |name| {
                    const code = if (snapshot) |verified| recipe.runLocked(allocator, verified, name) else recipe.execute(allocator, &.{name});
                    accountStep(code, &hard_failures, &partial_failures);
                }
            },
        }
        output.plain("", .{});
    }

    if (hard_failures > 0) {
        output.err("install finished with {d} failure{s}", .{ hard_failures, if (hard_failures == 1) "" else "s" });
        return output.ExitCode.failure;
    }
    if (partial_failures > 0) {
        output.err("install finished with {d} partial step{s}", .{ partial_failures, if (partial_failures == 1) "" else "s" });
        return output.ExitCode.partial;
    }

    output.success("install complete", .{});
    return output.ExitCode.success;
}

fn accountStep(code: u8, hard_failures: *usize, partial_failures: *usize) void {
    if (code == output.ExitCode.failure) hard_failures.* += 1;
    if (code == output.ExitCode.partial) partial_failures.* += 1;
}
