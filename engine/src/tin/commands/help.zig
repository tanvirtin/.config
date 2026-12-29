const std = @import("std");
const runtime = @import("foundation").runtime;
const router = @import("../router.zig");
const output = @import("foundation").output;
const shared = @import("shared.zig");
const fs = @import("foundation").fs;
const RecipeSearch = @import("../core/environment/paths.zig").RecipeSearch;

pub const meta = .{
    .name = "help",
    .description = "Show runtime command reference and discovery index",
};

const Topic = struct {
    name: []const u8,
    description: []const u8,
    children: []const []const u8,
    usage: []const u8,
};

const artifact_children = [_][]const u8{ "list", "validate", "export", "inspect" };
const mcp_children = [_][]const u8{ "list", "diff", "apply" };
const topics = [_]Topic{
    .{ .name = "lock", .description = "Snapshot recipes and workstation inputs or verify them without writing", .children = &.{}, .usage = "tin lock [--check|--capture]" },
    .{ .name = "install", .description = "Apply the install plan, optionally requiring a matching lock", .children = &.{}, .usage = "tin install [--locked]" },
    .{ .name = "recipe", .description = "Run a recipe, optionally from the verified snapshot", .children = &.{}, .usage = "tin recipe NAME [--locked]" },
    .{ .name = "artifact", .description = "Validate, inspect, and export skills and rules", .children = &artifact_children, .usage = "tin artifact <list|validate|inspect|export> [...]" },
    .{ .name = "mcp", .description = "Project MCP server artifacts into configured runtimes", .children = &mcp_children, .usage = "tin mcp <list|diff|apply> [runtime]" },
};

pub fn execute(allocator: std.mem.Allocator, args: []const []const u8) u8 {
    if (args.len > 0 and std.mem.eql(u8, args[0], "--index")) {
        printIndex();
        return 0;
    }
    if (args.len == 0) {
        printOverview();
        return 0;
    }
    printTopic(allocator, args);
    return 0;
}

pub fn printOverview() void {
    output.plain("tin — developer environment manager\n", .{});
    output.plain("Usage: tin <command> [args...]\n", .{});
    output.plain("Discover: tin help --index | tin help <topic> [detail]\n", .{});
    output.plain("Global: --json (NDJSON output)   Exit: 0 ok | 1 failure | 2 usage | 3 partial\n", .{});
    output.plain("\nCommands:", .{});
    inline for (router.command_entries) |entry| output.plain("  {s:<14} {s}", .{ entry.name, entry.description });
    output.plain("", .{});
}

fn printIndex() void {
    var buf: [4096]u8 = undefined;
    var file_writer = std.Io.File.stdout().writerStreaming(runtime.io(), &buf);
    const writer = &file_writer.interface;
    writer.writeAll("{\"version\":1,\"commands\":{") catch return;
    var first = true;
    inline for (router.command_entries) |entry| {
        if (!first) writer.writeAll(",") catch return;
        first = false;
        output.writeJsonString(writer, entry.name) catch return;
        writer.writeAll(":{\"description\":") catch return;
        output.writeJsonString(writer, entry.description) catch return;
        writer.writeAll("}") catch return;
    }
    writer.writeAll("},\"topics\":[") catch return;
    for (topics, 0..) |topic, i| {
        if (i > 0) writer.writeAll(",") catch return;
        writer.writeAll("{\"name\":") catch return;
        output.writeJsonString(writer, topic.name) catch return;
        writer.writeAll(",\"description\":") catch return;
        output.writeJsonString(writer, topic.description) catch return;
        writer.writeAll(",\"children\":[") catch return;
        for (topic.children, 0..) |child, j| {
            if (j > 0) writer.writeAll(",") catch return;
            output.writeJsonString(writer, child) catch return;
        }
        writer.writeAll("],\"usage\":") catch return;
        output.writeJsonString(writer, topic.usage) catch return;
        writer.writeAll("}") catch return;
    }
    writer.writeAll("],\"resources\":[\"skill-catalog\"]}\n") catch return;
    writer.flush() catch return;
}

fn printTopic(allocator: std.mem.Allocator, args: []const []const u8) void {
    const name = args[0];
    if (std.mem.eql(u8, name, "schema") and args.len > 1) {
        printSchema(allocator, args[1]);
        return;
    }
    for (topics) |topic| {
        if (std.mem.eql(u8, topic.name, name)) {
            output.plain("{s}\n", .{topic.description});
            output.plain("Usage: {s}", .{topic.usage});
            if (topic.children.len != 0) output.plain("\nSubcommands:", .{});
            for (topic.children) |child| output.plain("  {s}", .{child});
            if (args.len > 1) printDetail(topic.name, args[1]);
            return;
        }
    }
    output.err("unknown help topic: {s}", .{name});
    output.plain("Run 'tin help --index' to list discoverable topics.", .{});
}

fn printDetail(topic: []const u8, detail: []const u8) void {
    if (std.mem.eql(u8, topic, "artifact") and std.mem.eql(u8, detail, "export")) {
        output.plain("Export Agent Skills: tin artifact export [<target>] (default: all configured)", .{});
    }
}

fn printSchema(allocator: std.mem.Allocator, filename: []const u8) void {
    if (!RecipeSearch.isSafeName(filename)) {
        output.err("invalid schema name: {s}", .{filename});
        return;
    }
    const paths = shared.paths(allocator) orelse return;
    const path = std.fmt.allocPrint(allocator, "{s}/engine/src/lang/schema/schemas/{s}", .{ paths.tin_dir, filename }) catch return;
    defer allocator.free(path);
    const content = fs.readFileAlloc(allocator, path) catch {
        output.err("schema not found: {s}", .{filename});
        return;
    };
    defer allocator.free(content);
    output.plain("{s}", .{content});
}
