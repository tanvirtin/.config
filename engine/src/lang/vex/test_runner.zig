const std = @import("std");
const compiler = @import("compiler.zig");
const diag_mod = @import("diagnostic.zig");

const max_source_bytes: usize = 4 * 1024 * 1024;

pub const Options = struct {
    root_dir: ?[]const u8 = null,
    filter: ?[]const u8 = null,
    pure_only: bool = false,
    differential: bool = false,
    rattle: u32 = 0,
    first_seed: u32 = 1,
    inputs: []const []const u8 = &.{},
};

const CompiledArtifact = struct {
    source_path: []const u8,
    artifact_path: []u8,
    target_label: []const u8,
    is_bytecode: bool,
    needs_host: bool,
};

const runner_lua = @embedFile("rattle.lua") ++ "\n" ++
    \\local manifest_path = arg[1]
    \\local filter = arg[2] or ""
    \\local mode = arg[3] or "pure"
    \\local is_host = (mode == "host")
    \\local f = assert(io.open(manifest_path, "rb"))
    \\local lines = {}
    \\for line in f:lines() do
    \\  if #line > 0 then lines[#lines + 1] = line end
    \\end
    \\f:close()
    \\
    \\local function now_ms()
    \\  if vim and vim.uv and vim.uv.hrtime then return vim.uv.hrtime() / 1e6 end
    \\  return os.clock() * 1000
    \\end
    \\
    \\local saved_statusline = is_host and vim.o.statusline or nil
    \\local function teardown_host()
    \\  if not is_host then return end
    \\  if _G.__VEX_POPUP_OWNERS then
    \\    for _, o in pairs(_G.__VEX_POPUP_OWNERS) do
    \\      if type(o) == "table" and type(o.deactivate) == "function" then pcall(o.deactivate) end
    \\    end
    \\    _G.__VEX_POPUP_OWNERS = nil
    \\  end
    \\  if _G.__VEX_STATUSLINE_OWNERS then
    \\    for _, o in pairs(_G.__VEX_STATUSLINE_OWNERS) do
    \\      if type(o) == "table" and type(o.deactivate) == "function" then pcall(o.deactivate) end
    \\    end
    \\    _G.__VEX_STATUSLINE_OWNERS = nil
    \\  end
    \\  _G.__VEX_STATUSLINES = nil
    \\  if _G.__VEX_VIEWPORTS and _G.__VEX_VIEWPORTS.ns then
    \\    pcall(vim.api.nvim_set_decoration_provider, _G.__VEX_VIEWPORTS.ns, {})
    \\  end
    \\  _G.__VEX_VIEWPORTS = nil
    \\  local wins = vim.api.nvim_list_wins()
    \\  for i = #wins, 2, -1 do
    \\    if vim.api.nvim_win_is_valid(wins[i]) then pcall(vim.api.nvim_win_close, wins[i], true) end
    \\  end
    \\  local cur_buf = vim.api.nvim_get_current_buf()
    \\  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    \\    if b ~= cur_buf and vim.api.nvim_buf_is_valid(b) then
    \\      pcall(vim.api.nvim_buf_delete, b, { force = true })
    \\    end
    \\  end
    \\  if saved_statusline ~= nil then pcall(function() vim.o.statusline = saved_statusline end) end
    \\end
    \\
    \\local passed, failed = 0, 0
    \\for _, entry in ipairs(lines) do
    \\  local src_path, art_path, label, fmt_mode = entry:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
    \\  local af = assert(io.open(art_path, "rb"))
    \\  local bytes = af:read("*a")
    \\  af:close()
    \\  local chunk, lerr = load(bytes, "@" .. src_path, fmt_mode)
    \\  if not chunk then
    \\    failed = failed + 1
    \\    io.stderr:write(string.format("FAIL [%s/%s] %s :: <load>\n  %s\n", mode, label, src_path, tostring(lerr)))
    \\  else
    \\    local ok_m, mod = pcall(chunk)
    \\    if not ok_m then
    \\      failed = failed + 1
    \\      io.stderr:write(string.format("FAIL [%s/%s] %s :: <init>\n  %s\n", mode, label, src_path, tostring(mod)))
    \\    else
    \\      local tests = type(mod) == "table" and mod.__vex_tests or {}
    \\      for index, t in ipairs(tests) do
    \\        local full = src_path .. " :: " .. t.name
    \\        if filter == "" or full:find(filter, 1, true) then
    \\          local t0 = now_ms()
    \\          local count = tonumber(arg[4]) or 0
    \\          local ok_t, terr
    \\          if count > 0 and t.async then
    \\            ok_t, terr = pcall(Rattle.run, chunk, index, tonumber(arg[5]), count, teardown_host)
    \\            if ok_t then io.stdout:write("RATTLE " .. full .. " " .. terr .. "\n") end
    \\          else
    \\            ok_t, terr = pcall(t.fn)
    \\          end
    \\          local dt = now_ms() - t0
    \\          teardown_host()
    \\          if ok_t then
    \\            passed = passed + 1
    \\            io.stdout:write(string.format("PASS [%s/%s] %s :: %s (%.2f ms)\n", mode, label, src_path, t.name, dt))
    \\          else
    \\            failed = failed + 1
    \\            io.stderr:write(string.format("FAIL [%s/%s] %s:%d :: %s\n  %s\n", mode, label, src_path, t.line or 0, t.name, tostring(terr)))
    \\          end
    \\        end
    \\      end
    \\    end
    \\  end
    \\end
    \\io.stdout:write(string.format("SUMMARY %s %d %d\n", mode, passed, failed))
    \\if failed > 0 then os.exit(1) end
;

pub fn run(allocator: std.mem.Allocator, io: std.Io, opts: Options) !bool {
    var files: std.ArrayListUnmanaged([]u8) = .empty;
    defer {
        for (files.items) |p| allocator.free(p);
        files.deinit(allocator);
    }

    if (opts.inputs.len == 0) {
        const root = opts.root_dir orelse ".";
        try collectVexFiles(allocator, io, root, &files);
    } else {
        for (opts.inputs) |inp| {
            if (std.mem.endsWith(u8, inp, ".vex")) {
                try files.append(allocator, try allocator.dupe(u8, inp));
            } else {
                try collectVexFiles(allocator, io, inp, &files);
            }
        }
    }
    std.mem.sort([]u8, files.items, {}, lessThanOwnedPath);

    if (files.items.len == 0) {
        try writeErr(io, "vex test: no .vex files found\n");
        return false;
    }

    var nonce: [16]u8 = undefined;
    io.random(&nonce);
    const tmp_dir = try std.fmt.allocPrint(allocator, "/tmp/vex_test_{s}", .{std.fmt.bytesToHex(nonce, .lower)});
    defer allocator.free(tmp_dir);
    try std.Io.Dir.createDirAbsolute(io, tmp_dir, .default_dir);
    defer removeTmpTree(io, tmp_dir);

    const runner_path = try std.fs.path.join(allocator, &.{ tmp_dir, "runner.lua" });
    defer allocator.free(runner_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = runner_path, .data = runner_lua });

    const targets: []const compiler.EmitTarget = if (opts.differential)
        &.{ .ljbc, .nvim }
    else
        &.{.ljbc};

    var artifacts: std.ArrayListUnmanaged(CompiledArtifact) = .empty;
    defer {
        for (artifacts.items) |a| allocator.free(a.artifact_path);
        artifacts.deinit(allocator);
    }

    var compile_failed = false;
    var seq: usize = 0;
    for (files.items) |path| {
        const src = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_source_bytes)) catch |err| {
            const msg = try std.fmt.allocPrint(allocator, "vex test: cannot read '{s}': {s}\n", .{ path, @errorName(err) });
            defer allocator.free(msg);
            try writeErr(io, msg);
            compile_failed = true;
            continue;
        };
        defer allocator.free(src);
        if (std.mem.indexOf(u8, src, "test \"") == null) continue;

        for (targets) |target| {
            var diags = diag_mod.Bag{};
            defer diags.deinit(allocator);
            var res = compiler.compileFileForTest(allocator, io, path, target, &diags) catch {
                const fpath = diags.failed_import orelse path;
                const fsrc = std.Io.Dir.cwd().readFileAlloc(io, fpath, allocator, .limited(max_source_bytes)) catch "";
                defer if (fsrc.len > 0) allocator.free(fsrc);
                const formatted = try diags.formatAll(allocator, fpath, fsrc);
                defer allocator.free(formatted);
                try writeErr(io, formatted);
                compile_failed = true;
                continue;
            };
            defer res.deinit();
            if (res.test_count == 0) continue;
            if (opts.pure_only and res.needs_host) continue;

            const ext = if (target == .ljbc) "ljbc" else "lua";
            const art_name = try std.fmt.allocPrint(allocator, "m_{d}.{s}", .{ seq, ext });
            defer allocator.free(art_name);
            seq += 1;
            const art_path = try std.fs.path.join(allocator, &.{ tmp_dir, art_name });
            errdefer allocator.free(art_path);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = art_path, .data = res.output });
            try artifacts.append(allocator, .{
                .source_path = path,
                .artifact_path = art_path,
                .target_label = if (target == .ljbc) "ljbc" else "nvim",
                .is_bytecode = target == .ljbc,
                .needs_host = res.needs_host,
            });
        }
    }

    if (compile_failed) return false;

    var total_passed: usize = 0;
    var total_failed: usize = 0;
    var pure_passed: usize = 0;
    var host_passed: usize = 0;

    for ([_]bool{ false, true }) |want_host| {
        var manifest: std.Io.Writer.Allocating = .init(allocator);
        defer manifest.deinit();
        var count: usize = 0;
        for (artifacts.items) |a| {
            if (a.needs_host != want_host) continue;
            count += 1;
            try manifest.writer.print("{s}\t{s}\t{s}\t{s}\n", .{
                a.source_path,
                a.artifact_path,
                a.target_label,
                if (a.is_bytecode) "b" else "t",
            });
        }
        if (count == 0) continue;

        const mname = if (want_host) "host.manifest" else "pure.manifest";
        const mpath = try std.fs.path.join(allocator, &.{ tmp_dir, mname });
        defer allocator.free(mpath);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mpath, .data = manifest.written() });

        const filter_arg = opts.filter orelse "";
        const mode_arg = if (want_host) "host" else "pure";
        var count_buf: [12]u8 = undefined;
        var seed_buf: [12]u8 = undefined;
        const runs = try std.fmt.bufPrint(&count_buf, "{d}", .{opts.rattle});
        const first = try std.fmt.bufPrint(&seed_buf, "{d}", .{opts.first_seed});
        const result = if (want_host)
            try std.process.run(allocator, io, .{
                .argv = &.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", runner_path, mpath, filter_arg, mode_arg, runs, first },
            })
        else
            try std.process.run(allocator, io, .{
                .argv = &.{ "luajit", runner_path, mpath, filter_arg, mode_arg, runs, first },
            });
        defer allocator.free(result.stdout);
        defer allocator.free(result.stderr);

        var line_it = std.mem.splitScalar(u8, result.stdout, '\n');
        while (line_it.next()) |line| {
            if (line.len == 0) continue;
            if (std.mem.startsWith(u8, line, "SUMMARY ")) {
                var tok = std.mem.tokenizeScalar(u8, line, ' ');
                _ = tok.next(); // SUMMARY
                _ = tok.next(); // mode
                const p = std.fmt.parseInt(usize, tok.next() orelse "0", 10) catch 0;
                const fl = std.fmt.parseInt(usize, tok.next() orelse "0", 10) catch 0;
                total_passed += p;
                total_failed += fl;
                if (want_host) host_passed += p else pure_passed += p;
                continue;
            }
            try std.Io.File.stdout().writeStreamingAll(io, line);
            try std.Io.File.stdout().writeStreamingAll(io, "\n");
        }
        if (result.stderr.len > 0) try writeErr(io, result.stderr);
        if (result.term != .exited or result.term.exited != 0) {
            if (total_failed == 0) total_failed = 1;
        }
    }

    const summary = try std.fmt.allocPrint(
        allocator,
        "vex test: {d} passed, {d} failed ({d} pure, {d} host)\n",
        .{ total_passed, total_failed, pure_passed, host_passed },
    );
    defer allocator.free(summary);
    try std.Io.File.stdout().writeStreamingAll(io, summary);
    return total_failed == 0;
}

fn collectVexFiles(allocator: std.mem.Allocator, io: std.Io, root: []const u8, out: *std.ArrayListUnmanaged([]u8)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".vex")) continue;
        try out.ensureUnusedCapacity(allocator, 1);
        out.appendAssumeCapacity(try std.fs.path.join(allocator, &.{ root, entry.path }));
    }
}

fn lessThanOwnedPath(_: void, lhs: []u8, rhs: []u8) bool {
    return std.mem.lessThan(u8, lhs, rhs);
}

fn removeTmpTree(io: std.Io, path: []const u8) void {
    if (std.Io.Dir.cwd().deleteTree(io, path)) |_| {} else |_| {}
}

fn writeErr(io: std.Io, msg: []const u8) !void {
    try std.Io.File.stderr().writeStreamingAll(io, msg);
}
