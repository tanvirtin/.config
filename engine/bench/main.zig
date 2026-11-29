const std = @import("std");
const yaml = @import("yaml");

const ParserCmd = struct {
    name: []const u8,
    cmd: []const u8,
};

const Dataset = struct {
    name: []const u8,
    path: []const u8,
    generate: ?*const fn (std.mem.Allocator) anyerror![]u8 = null,
};

fn generateLargeList(allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "items:\n");
    for (0..50_000) |i| try out.print(allocator, "  - item_{d}\n", .{i});
    return out.toOwnedSlice(allocator);
}

fn generateLargeMap(allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    for (0..50_000) |i| try out.print(allocator, "key_{d}: value_{d}\n", .{ i, i });
    return out.toOwnedSlice(allocator);
}

fn generateDeeplyNested(allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    for (0..1000) |i| {
        try out.appendNTimes(allocator, ' ', 2 * i);
        try out.print(allocator, "level_{d}:\n", .{i});
    }
    try out.appendNTimes(allocator, ' ', 2000);
    try out.appendSlice(allocator, "leaf: value\n");
    return out.toOwnedSlice(allocator);
}

fn generateLargeRecipe(allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "name: large-recipe\ndescription: A very large recipe for benchmarking\n\nsteps:\n");
    for (0..5000) |i| {
        try out.print(allocator, "  - name: Step {d}\n    run: echo \"running step {d}\"\n    if: os == 'linux'\n", .{ i, i });
    }
    return out.toOwnedSlice(allocator);
}

fn ensureDataset(allocator: std.mem.Allocator, io: std.Io, ds: Dataset) !void {
    const generate = ds.generate orelse return;
    const cwd = std.Io.Dir.cwd();
    if (cwd.access(io, ds.path, .{})) |_| return else |err| if (err != error.FileNotFound) return err;

    const content = try generate(allocator);
    defer allocator.free(content);

    if (std.fs.path.dirname(ds.path)) |dir| try cwd.createDirPath(io, dir);
    try cwd.writeFile(io, .{ .sub_path = ds.path, .data = content });
}

const Options = struct {
    is_parser_mode: bool,
    file_path: ?[]const u8,
    iterations: usize,
    parsers: []const ParserCmd,
};

fn parseArgs(args: []const []const u8) Options {
    var is_parser_mode = false;
    var file_path: ?[]const u8 = null;
    var iterations: usize = 100;
    var parser_store: [32]ParserCmd = undefined;
    var parsers_len: usize = 0;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--parser-mode")) {
            is_parser_mode = true;
        } else if (std.mem.eql(u8, args[i], "-f")) {
            i += 1;
            if (i < args.len) file_path = args[i];
        } else if (std.mem.eql(u8, args[i], "-i")) {
            i += 1;
            if (i < args.len) {
                iterations = std.fmt.parseInt(usize, args[i], 10) catch 100;
            }
        } else if (std.mem.eql(u8, args[i], "--parsers")) {
            i += 1;
            if (i < args.len) {
                var it = std.mem.splitScalar(u8, args[i], ',');
                while (it.next()) |parser_str| {
                    if (parser_str.len == 0) continue;
                    var parts = std.mem.splitScalar(u8, parser_str, '=');
                    const name = parts.next() orelse continue;
                    const cmd = parts.next() orelse continue;
                    if (parsers_len < parser_store.len) {
                        parser_store[parsers_len] = .{ .name = name, .cmd = cmd };
                        parsers_len += 1;
                    }
                }
            }
        }
    }

    return .{
        .is_parser_mode = is_parser_mode,
        .file_path = file_path,
        .iterations = iterations,
        .parsers = parser_store[0..parsers_len],
    };
}

fn runParserMode(allocator: std.mem.Allocator, io: std.Io, path: []const u8, iterations: usize) !void {
    const content = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(50 * 1024 * 1024)) catch |err| {
        std.debug.print("Failed to read file: {}\n", .{err});
        std.process.exit(1);
    };
    defer allocator.free(content);

    if (iterations == 0) {
        std.debug.print("0\n", .{});
        return;
    }

    var warmup_arena = std.heap.ArenaAllocator.init(allocator);
    defer warmup_arena.deinit();
    _ = yaml.parse(warmup_arena.allocator(), content) catch {};

    const start = std.Io.Timestamp.now(io, .awake);
    var it: usize = 0;
    while (it < iterations) : (it += 1) {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        _ = yaml.parse(arena.allocator(), content) catch {};
    }
    const total_time: u64 = @intCast(start.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds);
    const avg_ns = total_time / iterations;
    std.debug.print("{d}\n", .{avg_ns});
}

fn buildSelfParserCmd(allocator: std.mem.Allocator, io: std.Io) !ParserCmd {
    const self_exe = try std.process.executablePathAlloc(io, allocator);
    defer allocator.free(self_exe);
    const cmd = try std.fmt.allocPrint(allocator, "{s} --parser-mode", .{self_exe});
    return .{ .name = "tin", .cmd = cmd };
}

fn runChildParser(allocator: std.mem.Allocator, io: std.Io, cmd_str: []const u8, path: []const u8) !u64 {
    var cmd_list: [32][]const u8 = undefined;
    var cmd_list_len: usize = 0;

    var cmd_it = std.mem.splitScalar(u8, cmd_str, ' ');
    while (cmd_it.next()) |part| {
        if (part.len > 0 and cmd_list_len < cmd_list.len) {
            cmd_list[cmd_list_len] = part;
            cmd_list_len += 1;
        }
    }
    if (cmd_list_len + 4 <= cmd_list.len) {
        cmd_list[cmd_list_len] = "-f";
        cmd_list[cmd_list_len + 1] = path;
        cmd_list[cmd_list_len + 2] = "-i";
        cmd_list[cmd_list_len + 3] = "100";
        cmd_list_len += 4;
    }

    const result = try std.process.run(allocator, io, .{
        .argv = cmd_list[0..cmd_list_len],
        .stdout_limit = .limited(4096),
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    const trimmed = std.mem.trim(u8, result.stderr, " \r\n\t");
    if (trimmed.len == 0) return error.EmptyOutput;
    return std.fmt.parseInt(u64, trimmed, 10);
}

fn printTableHeader(parsers: []const ParserCmd) void {
    std.debug.print("{s:<20}", .{"Dataset"});
    for (parsers) |p| {
        std.debug.print(" | {s:^21}", .{p.name});
    }
    std.debug.print("\n", .{});
    std.debug.print("{s:-<20}", .{""});
    for (parsers) |_| {
        std.debug.print("-|-{s:-<21}", .{""});
    }
    std.debug.print("\n", .{});
}

fn printTableFooter(parsers: []const ParserCmd, total_ns: []const u64) void {
    std.debug.print("{s:-<20}", .{""});
    for (parsers) |_| {
        std.debug.print("-|-{s:-<21}", .{""});
    }
    std.debug.print("\n", .{});
    std.debug.print("{s:<20}", .{"TOTAL SCORE"});
    for (parsers, 0..) |_, i| {
        const total_s = @as(f64, @floatFromInt(total_ns[i])) / 1_000_000_000.0;
        std.debug.print(" | {d:>18.3} s ", .{total_s});
    }
    std.debug.print("\n\n", .{});
    std.debug.print("To compare with other parsers, use: bench --parsers tin=\"bench --parser-mode\",other=\"./other_bench\"\n", .{});
}

fn runOrchestrator(allocator: std.mem.Allocator, io: std.Io, user_parsers: []const ParserCmd) !void {
    var owned_self_cmd: ?[]const u8 = null;
    defer if (owned_self_cmd) |c| allocator.free(c);

    var parsers_list: std.ArrayListUnmanaged(ParserCmd) = .empty;
    defer parsers_list.deinit(allocator);

    if (user_parsers.len == 0) {
        const self_cmd = try buildSelfParserCmd(allocator, io);
        owned_self_cmd = self_cmd.cmd;
        try parsers_list.append(allocator, self_cmd);
    } else {
        try parsers_list.appendSlice(allocator, user_parsers);
    }
    const parsers = parsers_list.items;

    const datasets = [_]Dataset{
        .{ .name = "large_list.yml", .path = "bench/data/large_list.yml", .generate = generateLargeList },
        .{ .name = "large_map.yml", .path = "bench/data/large_map.yml", .generate = generateLargeMap },
        .{ .name = "deeply_nested.yml", .path = "bench/data/deeply_nested.yml", .generate = generateDeeplyNested },
        .{ .name = "large_recipe.yml", .path = "bench/data/large_recipe.yml", .generate = generateLargeRecipe },
        .{ .name = "chaos.yml", .path = "bench/data/chaos.yml" },
    };

    for (datasets) |ds| try ensureDataset(allocator, io, ds);

    std.debug.print("Running Benchmarks...\n\n", .{});

    printTableHeader(parsers);

    const total_ns_per_parser = try allocator.alloc(u64, parsers.len);
    defer allocator.free(total_ns_per_parser);
    @memset(total_ns_per_parser, 0);

    for (datasets) |ds| {
        const stat = std.Io.Dir.cwd().statFile(io, ds.path, .{}) catch |err| switch (err) {
            error.FileNotFound => {
                std.debug.print("{s:<20} | [Missing]\n", .{ds.name});
                continue;
            },
            else => {
                std.debug.print("{s:<20} | stat error: {}\n", .{ ds.name, err });
                continue;
            },
        };

        const size_mb = @as(f64, @floatFromInt(stat.size)) / (1024.0 * 1024.0);

        std.debug.print("{s:<20}", .{ds.name});

        for (parsers, 0..) |p, p_idx| {
            if (runChildParser(allocator, io, p.cmd, ds.path)) |avg_ns| {
                total_ns_per_parser[p_idx] += avg_ns;
                const avg_ms = @as(f64, @floatFromInt(avg_ns)) / 1_000_000.0;
                const ns_f = @as(f64, @floatFromInt(avg_ns));
                const throughput = if (ns_f <= 0.0) 0.0 else size_mb / (ns_f / 1_000_000_000.0);
                std.debug.print(" | {d:>8.2}ms {d:>6.1}MB/s", .{ avg_ms, throughput });
            } else |_| {
                std.debug.print(" | {s:>21}", .{"ERROR"});
            }
        }
        std.debug.print("\n", .{});
    }

    printTableFooter(parsers, total_ns_per_parser);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var args: std.ArrayListUnmanaged([]const u8) = .empty;
    defer args.deinit(allocator);
    var it = std.process.Args.Iterator.init(init.minimal.args);
    while (it.next()) |arg| try args.append(allocator, arg);

    const opts = parseArgs(args.items);

    if (opts.is_parser_mode) {
        if (opts.file_path) |path| {
            try runParserMode(allocator, io, path, opts.iterations);
        } else {
            std.debug.print("Error: -f <file_path> required in --parser-mode\n", .{});
            std.process.exit(1);
        }
        return;
    }

    try runOrchestrator(allocator, io, opts.parsers);
}
