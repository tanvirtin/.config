const std = @import("std");
const router = @import("router.zig");
const output = @import("foundation").output;
const runtime = @import("foundation").runtime;

pub fn main(init: std.process.Init) void {
    runtime.init(init);
    const allocator = init.arena.allocator();

    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();

    var arg_list: std.ArrayListUnmanaged([]const u8) = .empty;
    while (args.next()) |arg| {
        arg_list.append(allocator, arg) catch {
            output.err("out of memory while reading arguments", .{});
            std.process.exit(output.ExitCode.failure);
        };
    }

    const code = router.dispatch(allocator, arg_list.items);
    if (code != 0) std.process.exit(code);
}

test {
    _ = @import("router.zig");
    _ = @import("foundation").output;
    _ = @import("foundation").fs;
    _ = @import("foundation").runtime;
    _ = @import("foundation").process;
    _ = @import("foundation").template;
    _ = @import("foundation").utils;
    _ = @import("yaml");
    _ = @import("commands/shared.zig");
    _ = @import("commands/help.zig");
    _ = @import("commands/link.zig");
    _ = @import("commands/unlink.zig");
    _ = @import("commands/heal.zig");
    _ = @import("commands/fonts.zig");
    _ = @import("commands/recipe.zig");
    _ = @import("commands/artifact.zig");
    _ = @import("commands/config.zig");
    _ = @import("commands/status.zig");
    _ = @import("commands/init.zig");
    _ = @import("commands/mcp.zig");
    _ = @import("commands/validate.zig");
    _ = @import("commands/schema.zig");
    _ = @import("commands/install.zig");
    _ = @import("commands/upgrade.zig");
    _ = @import("core/symlink.zig");
    _ = @import("core/environment.zig");
    _ = @import("core/environment/paths.zig");
    _ = @import("core/environment/config.zig");
    _ = @import("core/environment/recipe_manager.zig");
    _ = @import("core/recipe.zig");
    _ = @import("core/artifact.zig");
    _ = @import("core/inspection.zig");
    _ = @import("core/upgrade.zig");
    _ = @import("core/mcp.zig");
    _ = @import("foundation").platform;
    _ = @import("schemalang").ir;
    _ = @import("schemalang").diagnostic;
    _ = @import("schemalang").bootstrap;
    _ = @import("schemalang").compile_core;
    _ = @import("schemalang").core;
    _ = @import("schemalang").engine;
    _ = @import("schemalang").dogfood_test;
}
