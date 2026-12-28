const std = @import("std");
const output = @import("lib/output.zig");
const runtime = @import("lib/runtime.zig");
const tui = @import("pact_tui");
const agent_feed = @import("agent_feed");

const IntentLog = struct {
    call_id: []const u8 = "",
    path: []const u8 = "",
    count: usize = 0,
};

fn onInspectDiff(raw_ctx: ?*anyopaque, call_id: []const u8, path: []const u8) void {
    const ctx: *IntentLog = @ptrCast(@alignCast(raw_ctx orelse return));
    ctx.call_id = call_id;
    ctx.path = path;
    ctx.count += 1;
}

fn sampleProps(log: *IntentLog) agent_feed.LiveTranscript.Props {
    const diffs_a = &[_]agent_feed.Diff{
        .{ .path = "engine/src/lib/raster/bitmap.zig" },
        .{ .path = "engine/src/pact/backend/zig.zig" },
    };
    const diffs_b = &[_]agent_feed.Diff{
        .{ .path = "engine/src/lib/tui/frame.zig" },
    };
    const tools = &[_]agent_feed.ToolCall{
        .{
            .id = "t1",
            .title = "Compile agent_feed.pact -> Native Zig",
            .status = "completed",
            .diffs = diffs_a,
        },
        .{
            .id = "t2",
            .title = "Rasterize SVG dots via lib/raster",
            .status = "running",
            .diffs = diffs_b,
        },
        .{
            .id = "t3",
            .title = "Legacy Lua dependency check",
            .status = "failed",
            .diffs = &.{},
        },
    };
    return .{
        .session = .{
            .thread = .{
                .id = "standalone-0-lua",
                .tools = tools,
            },
            .on_inspect_diff = onInspectDiff,
            .ctx = log,
        },
    };
}

pub fn main(init: std.process.Init) !void {
    runtime.init(init);
    const allocator = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();

    var pixels = false;
    var plain = false;
    var expand_row: ?usize = null;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--pixels")) {
            pixels = true;
        } else if (std.mem.eql(u8, arg, "--plain")) {
            plain = true;
        } else if (std.mem.eql(u8, arg, "--expand")) {
            const raw = args.next() orelse "1";
            expand_row = std.fmt.parseInt(usize, raw, 10) catch 1;
        }
    }

    var log = IntentLog{};
    const props = sampleProps(&log);
    var state = agent_feed.LiveTranscript.State{};

    var frame = try agent_feed.LiveTranscript.render(allocator, props, &state, .{ .pixels = pixels });
    defer frame.deinit();

    if (expand_row) |row| {
        if (agent_feed.LiveTranscript.dispatch(props, &state, &frame, "activate", row)) {
            frame.deinit();
            frame = try agent_feed.LiveTranscript.render(allocator, props, &state, .{ .pixels = pixels });
        }
    }

    var buf = std.Io.Writer.Allocating.init(allocator);
    if (plain) {
        try frame.writePlainText(&buf.writer);
    } else {
        try frame.writeAnsi(&buf.writer);
    }
    output.plain("{s}", .{buf.written()});
}

test "compiled agent_feed.pact runs natively in Zig with zero Lua: renders SVG/Kitty, toggles state, emits typed intents" {
    const allocator = std.testing.allocator;
    var log = IntentLog{};
    const props = sampleProps(&log);
    var state = agent_feed.LiveTranscript.State{};

    var frame = try agent_feed.LiveTranscript.render(allocator, props, &state, .{ .pixels = false });
    defer frame.deinit();

    var text_buf = std.Io.Writer.Allocating.init(allocator);
    defer text_buf.deinit();
    try frame.writePlainText(&text_buf.writer);
    try std.testing.expect(std.mem.indexOf(u8, text_buf.written(), "* completed Compile agent_feed.pact -> Native Zig") != null);
    try std.testing.expect(std.mem.indexOf(u8, text_buf.written(), "x failed Legacy Lua dependency check") != null);
    try std.testing.expect(std.mem.indexOf(u8, text_buf.written(), "engine/src/pact/backend/zig.zig") == null);

    // Dispatch activate on row 1 to expand the first tool card.
    try std.testing.expect(agent_feed.LiveTranscript.dispatch(props, &state, &frame, "activate", 1));
    try std.testing.expect(state.expanded != null);
    try std.testing.expectEqualStrings("t1", state.expanded.?);

    var expanded_frame = try agent_feed.LiveTranscript.render(allocator, props, &state, .{ .pixels = true });
    defer expanded_frame.deinit();

    var exp_text = std.Io.Writer.Allocating.init(allocator);
    defer exp_text.deinit();
    try expanded_frame.writePlainText(&exp_text.writer);
    try std.testing.expect(std.mem.indexOf(u8, exp_text.written(), "engine/src/pact/backend/zig.zig") != null);

    // Verify all 3 SVG status dots were rasterized natively by engine/src/lib/raster/.
    try std.testing.expectEqual(@as(usize, 3), expanded_frame.surfaces.items.len);
    const first_dot = expanded_frame.surfaces.items[0];
    const center = (16 * first_dot.px_width + 16) * 4;
    try std.testing.expect(first_dot.pixels[center + 3] > 200);

    // Emit ANSI + Kitty graphics stream.
    var ansi = std.Io.Writer.Allocating.init(allocator);
    defer ansi.deinit();
    try expanded_frame.writeAnsi(&ansi.writer);
    try std.testing.expect(std.mem.indexOf(u8, ansi.written(), "\x1b_Ga=T,f=32,s=32,v=32,c=2,r=1") != null);

    // Dispatch typed AgentSession.inspect_diff intent on the first diff row (row 2).
    try std.testing.expect(agent_feed.LiveTranscript.dispatch(props, &state, &expanded_frame, "inspect", 2));
    try std.testing.expectEqual(@as(usize, 1), log.count);
    try std.testing.expectEqualStrings("t1", log.call_id);
    try std.testing.expectEqualStrings("engine/src/lib/raster/bitmap.zig", log.path);
}
