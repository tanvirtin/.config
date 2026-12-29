const std = @import("std");
const bitmap = @import("raster/bitmap.zig");
const paint = @import("raster/paint.zig");

pub const Rgb = bitmap.Rgb;
pub const Surface = bitmap.Surface;

pub const cell_px_w: u32 = 16;
pub const cell_px_h: u32 = 32;

pub const Theme = struct {
    normal: []const u8 = "#c0caf5",
    muted: []const u8 = "#565f89",
    title: []const u8 = "#7aa2f7",
    accent: []const u8 = "#7dcfff",
    success: []const u8 = "#9ece6a",
    @"error": []const u8 = "#f7768e",
    warn: []const u8 = "#e0af68",
    added: []const u8 = "#9ece6a",
    removed: []const u8 = "#f7768e",
    border: []const u8 = "#3b4261",
};

pub const RenderOptions = struct {
    pixels: bool = false,
    width: usize = 80,
    theme: Theme = .{},
};

pub const Span = struct {
    text: []const u8,
    fg: ?Rgb = null,
    bold: bool = false,
};

pub const Line = struct {
    spans: std.ArrayListUnmanaged(Span) = .empty,

    fn deinit(self: *Line, alloc: std.mem.Allocator) void {
        self.spans.deinit(alloc);
    }

    pub fn displayWidth(self: *const Line) usize {
        var total: usize = 0;
        for (self.spans.items) |sp| {
            total += displayWidthStr(sp.text);
        }
        return total;
    }
};

pub const SvgSurface = struct {
    row: usize,
    col: usize,
    cols: u32,
    rows: u32,
    px_width: u32,
    px_height: u32,
    pixels: []u8,
};

pub const HitRegion = struct {
    row_start: usize,
    row_end: usize,
    event: []const u8,
    action_id: u32,
    arg0: []const u8 = "",
    arg1: []const u8 = "",
};

const ActiveSvg = struct {
    row: usize,
    col: usize,
    cols: u32,
    rows: u32,
    vb_x: f64,
    vb_y: f64,
    vb_w: f64,
    vb_h: f64,
    px_w: u32,
    px_h: u32,
    fallback: []const u8,
    fallback_fg: ?Rgb,
    commands: std.ArrayListUnmanaged(paint.Command) = .empty,
};

pub const BoxMark = struct {
    start_row: usize,
    stroke: ?Rgb,
    rx: f64,
    padding: usize,
};

pub const Frame = struct {
    arena: std.heap.ArenaAllocator,
    lines: std.ArrayListUnmanaged(Line) = .empty,
    surfaces: std.ArrayListUnmanaged(SvgSurface) = .empty,
    hits: std.ArrayListUnmanaged(HitRegion) = .empty,
    opts: RenderOptions,
    cur_row: usize = 0,
    pending_gap: usize = 0,
    pending_gap_row: usize = 0,
    active_svg: ?ActiveSvg = null,

    pub fn init(gpa: std.mem.Allocator, opts: RenderOptions) Frame {
        return .{
            .arena = std.heap.ArenaAllocator.init(gpa),
            .opts = opts,
        };
    }

    pub fn deinit(self: *Frame) void {
        self.arena.deinit();
    }

    pub fn theme(self: *const Frame) Theme {
        return self.opts.theme;
    }

    pub fn currentRow(self: *const Frame) usize {
        return self.cur_row;
    }

    pub fn ensureLine(self: *Frame, row: usize) !void {
        const alloc = self.arena.allocator();
        while (self.lines.items.len <= row) {
            try self.lines.append(alloc, .{});
        }
    }

    pub fn newLine(self: *Frame) void {
        self.pending_gap = 0;
        self.cur_row += 1;
    }

    fn flushPendingGap(self: *Frame) !void {
        if (self.pending_gap > 0 and self.pending_gap_row == self.cur_row) {
            const count = self.pending_gap;
            self.pending_gap = 0;
            try self.appendSpaces(count);
        }
    }

    pub fn append(self: *Frame, text: []const u8, fg_hex: ?[]const u8, bold: bool) !void {
        if (text.len == 0) return;
        try self.flushPendingGap();
        const alloc = self.arena.allocator();
        try self.ensureLine(self.cur_row);
        const sanitized = try sanitizeText(alloc, text);
        try self.lines.items[self.cur_row].spans.append(alloc, .{
            .text = sanitized,
            .fg = if (fg_hex) |hex| parseColor(hex) else null,
            .bold = bold,
        });
    }

    pub fn currentCol(self: *const Frame) usize {
        if (self.cur_row >= self.lines.items.len) return 0;
        return self.lines.items[self.cur_row].displayWidth();
    }

    pub fn armGap(self: *Frame, start_col: usize, count: usize) void {
        if (count == 0) return;
        if (self.currentCol() > start_col) {
            self.pending_gap = count;
            self.pending_gap_row = self.cur_row;
        }
    }

    pub fn clearGap(self: *Frame) void {
        if (self.pending_gap_row == self.cur_row) {
            self.pending_gap = 0;
        }
    }

    pub fn appendSpaces(self: *Frame, count: usize) !void {
        if (count == 0) return;
        const alloc = self.arena.allocator();
        const buf = try alloc.alloc(u8, count);
        @memset(buf, ' ');
        try self.ensureLine(self.cur_row);
        try self.lines.items[self.cur_row].spans.append(alloc, .{
            .text = buf,
            .fg = null,
            .bold = false,
        });
    }

    pub fn openBox(self: *Frame, stroke_hex: ?[]const u8, rx: f64, padding: usize) !BoxMark {
        const start_row = self.cur_row;
        try self.ensureLine(start_row);
        return .{
            .start_row = start_row,
            .stroke = if (stroke_hex) |hex| parseColor(hex) else parseColor(self.opts.theme.border),
            .rx = rx,
            .padding = padding,
        };
    }

    pub fn closeBox(self: *Frame, mark: BoxMark) !void {
        const alloc = self.arena.allocator();
        const end_row = if (self.cur_row > mark.start_row) self.cur_row - 1 else mark.start_row;
        try self.ensureLine(end_row);

        var inner_width: usize = 0;
        var row = mark.start_row;
        while (row <= end_row) : (row += 1) {
            inner_width = @max(inner_width, self.lines.items[row].displayWidth());
        }
        const total_inner = inner_width + mark.padding * 2;
        const rounded = mark.rx > 0.0;
        const tl: []const u8 = if (rounded) "╭" else "┌";
        const tr: []const u8 = if (rounded) "╮" else "┐";
        const bl: []const u8 = if (rounded) "╰" else "└";
        const br: []const u8 = if (rounded) "╯" else "┘";
        const horiz = try repeatStr(alloc, "─", total_inner);
        const pad_str = try repeatStr(alloc, " ", mark.padding);

        var top_line = Line{};
        try top_line.spans.append(alloc, .{
            .text = try std.mem.concat(alloc, u8, &.{ tl, horiz, tr }),
            .fg = mark.stroke,
        });

        var bot_line = Line{};
        try bot_line.spans.append(alloc, .{
            .text = try std.mem.concat(alloc, u8, &.{ bl, horiz, br }),
            .fg = mark.stroke,
        });

        // Wrap each inner line with side borders and padding.
        row = mark.start_row;
        while (row <= end_row) : (row += 1) {
            const old = self.lines.items[row];
            const w = old.displayWidth();
            const trailing = inner_width - w + mark.padding;
            var wrapped = Line{};
            try wrapped.spans.append(alloc, .{ .text = "│", .fg = mark.stroke });
            if (pad_str.len > 0) {
                try wrapped.spans.append(alloc, .{ .text = pad_str });
            }
            try wrapped.spans.appendSlice(alloc, old.spans.items);
            if (trailing > 0) {
                try wrapped.spans.append(alloc, .{ .text = try repeatStr(alloc, " ", trailing) });
            }
            try wrapped.spans.append(alloc, .{ .text = "│", .fg = mark.stroke });
            self.lines.items[row] = wrapped;
        }

        // Shift SVG surfaces and hit regions inside the box down by 1 row and right by 1 + padding cols.
        const col_shift = 1 + mark.padding;
        for (self.surfaces.items) |*surf| {
            if (surf.row >= mark.start_row and surf.row <= end_row) {
                surf.row += 1;
                surf.col += col_shift;
            }
        }
        for (self.hits.items) |*hit| {
            if (hit.row_start >= mark.start_row and hit.row_start <= end_row) {
                hit.row_start += 1;
                hit.row_end += 1;
            }
        }

        try self.lines.insert(alloc, mark.start_row, top_line);
        try self.lines.insert(alloc, end_row + 2, bot_line);
        self.cur_row = end_row + 3;
    }

    pub fn registerHit(
        self: *Frame,
        row_start: usize,
        row_end: usize,
        event: []const u8,
        action_id: u32,
        arg0: []const u8,
        arg1: []const u8,
    ) !void {
        const alloc = self.arena.allocator();
        try self.hits.append(alloc, .{
            .row_start = row_start,
            .row_end = row_end,
            .event = try alloc.dupe(u8, event),
            .action_id = action_id,
            .arg0 = try alloc.dupe(u8, arg0),
            .arg1 = try alloc.dupe(u8, arg1),
        });
    }

    pub fn findHit(self: *const Frame, event: []const u8, row: usize) ?HitRegion {
        var idx = self.hits.items.len;
        while (idx > 0) {
            idx -= 1;
            const hit = self.hits.items[idx];
            if (std.mem.eql(u8, hit.event, event) and row >= hit.row_start and row <= hit.row_end) {
                return hit;
            }
        }
        return null;
    }

    pub fn beginSvg(
        self: *Frame,
        cols: u32,
        rows: u32,
        view_box: []const u8,
        fallback: []const u8,
        fg_hex: ?[]const u8,
    ) !void {
        try self.flushPendingGap();
        try self.ensureLine(self.cur_row);
        const vb = parseViewBox(view_box, @floatFromInt(cols * cell_px_w), @floatFromInt(rows * cell_px_h));
        self.active_svg = .{
            .row = self.cur_row,
            .col = self.lines.items[self.cur_row].displayWidth(),
            .cols = @max(1, cols),
            .rows = @max(1, rows),
            .vb_x = vb[0],
            .vb_y = vb[1],
            .vb_w = vb[2],
            .vb_h = vb[3],
            .px_w = @max(1, cols) * cell_px_w,
            .px_h = @max(1, rows) * cell_px_h,
            .fallback = fallback,
            .fallback_fg = if (fg_hex) |h| parseColor(h) else null,
        };
    }

    pub fn svgCircle(self: *Frame, cx: f64, cy: f64, r: f64, fill_hex: ?[]const u8, opacity: f64) !void {
        const svg = &(self.active_svg orelse return);
        const rgb = if (fill_hex) |h| parseColor(h) orelse return else return;
        const sx = @as(f64, @floatFromInt(svg.px_w)) / svg.vb_w;
        const sy = @as(f64, @floatFromInt(svg.px_h)) / svg.vb_h;
        const scale = @min(sx, sy);
        try svg.commands.append(self.arena.allocator(), .{
            .disc = .{
                .cx = (cx - svg.vb_x) * sx,
                .cy = (cy - svg.vb_y) * sy,
                .radius = r * scale,
                .color = rgb,
                .opacity = opacity,
            },
        });
    }

    pub fn svgRect(
        self: *Frame,
        x: f64,
        y: f64,
        w: f64,
        h: f64,
        rx: f64,
        fill_hex: ?[]const u8,
        stroke_hex: ?[]const u8,
        stroke_width: f64,
        opacity: f64,
    ) !void {
        const svg = &(self.active_svg orelse return);
        const sx = @as(f64, @floatFromInt(svg.px_w)) / svg.vb_w;
        const sy = @as(f64, @floatFromInt(svg.px_h)) / svg.vb_h;
        const scale = @min(sx, sy);
        if (fill_hex) |fh| {
            if (parseColor(fh)) |rgb| {
                try svg.commands.append(self.arena.allocator(), .{
                    .rectangle = .{
                        .x = (x - svg.vb_x) * sx,
                        .y = (y - svg.vb_y) * sy,
                        .w = w * sx,
                        .h = h * sy,
                        .color = rgb,
                        .opacity = opacity,
                        .radius = rx * scale,
                    },
                });
            }
        }
        if (stroke_hex) |sh| {
            if (parseColor(sh)) |rgb| {
                try svg.commands.append(self.arena.allocator(), .{
                    .border = .{
                        .x = (x - svg.vb_x) * sx,
                        .y = (y - svg.vb_y) * sy,
                        .w = w * sx,
                        .h = h * sy,
                        .width = @max(1.0, stroke_width * scale),
                        .color = rgb,
                        .opacity = opacity,
                        .radius = rx * scale,
                    },
                });
            }
        }
    }

    pub fn svgLine(
        self: *Frame,
        x1: f64,
        y1: f64,
        x2: f64,
        y2: f64,
        stroke_hex: ?[]const u8,
        stroke_width: f64,
        opacity: f64,
    ) !void {
        const svg = &(self.active_svg orelse return);
        const rgb = if (stroke_hex) |h| parseColor(h) orelse return else return;
        const sx = @as(f64, @floatFromInt(svg.px_w)) / svg.vb_w;
        const sy = @as(f64, @floatFromInt(svg.px_h)) / svg.vb_h;
        const scale = @min(sx, sy);
        try svg.commands.append(self.arena.allocator(), .{
            .line = .{
                .x0 = (x1 - svg.vb_x) * sx,
                .y0 = (y1 - svg.vb_y) * sy,
                .x1 = (x2 - svg.vb_x) * sx,
                .y1 = (y2 - svg.vb_y) * sy,
                .thickness = @max(1.0, stroke_width * scale),
                .color = rgb,
                .opacity = opacity,
            },
        });
    }

    pub fn svgPath(
        self: *Frame,
        d: []const u8,
        stroke_hex: ?[]const u8,
        stroke_width: f64,
        opacity: f64,
    ) !void {
        const svg = &(self.active_svg orelse return);
        const rgb = if (stroke_hex) |h| parseColor(h) orelse return else return;
        const sx = @as(f64, @floatFromInt(svg.px_w)) / svg.vb_w;
        const sy = @as(f64, @floatFromInt(svg.px_h)) / svg.vb_h;
        const scale = @min(sx, sy);
        try svg.commands.append(self.arena.allocator(), .{
            .path = .{
                .d = try self.arena.allocator().dupe(u8, d),
                .scale_x = sx,
                .scale_y = sy,
                .thickness = @max(1.0, stroke_width * scale),
                .color = rgb,
                .opacity = opacity,
            },
        });
    }

    pub fn endSvg(self: *Frame) !void {
        const svg = self.active_svg orelse return;
        self.active_svg = null;
        const alloc = self.arena.allocator();

        if (!self.opts.pixels) {
            if (svg.fallback.len > 0) {
                try self.ensureLine(svg.row);
                try self.lines.items[svg.row].spans.append(alloc, .{
                    .text = try alloc.dupe(u8, svg.fallback),
                    .fg = svg.fallback_fg,
                    .bold = false,
                });
            }
            return;
        }

        const byte_len = @as(usize, svg.px_w) * @as(usize, svg.px_h) * 4;
        const pixels = try alloc.alloc(u8, byte_len);
        @memset(pixels, 0);

        var surf = Surface.init(pixels, svg.px_w, svg.px_h);
        paint.run(&surf, svg.commands.items, 0, 0);

        try self.surfaces.append(alloc, .{
            .row = svg.row,
            .col = svg.col,
            .cols = svg.cols,
            .rows = svg.rows,
            .px_width = svg.px_w,
            .px_height = svg.px_h,
            .pixels = pixels,
        });

        try self.appendSpaces(svg.cols);
    }

    pub fn writePlainText(self: *const Frame, writer: *std.Io.Writer) !void {
        for (self.lines.items, 0..) |line, idx| {
            if (idx > 0) try writer.writeByte('\n');
            for (line.spans.items) |sp| {
                try writer.writeAll(sp.text);
            }
        }
    }

    pub fn writeAnsi(self: *const Frame, writer: *std.Io.Writer) !void {
        for (self.lines.items, 0..) |line, row_idx| {
            var col: usize = 0;
            for (line.spans.items) |sp| {
                if (self.opts.pixels) {
                    if (self.surfaceAt(row_idx, col)) |surf| {
                        try writeKittyImage(writer, surf);
                        col += displayWidthStr(sp.text);
                        continue;
                    }
                }
                const has_style = sp.fg != null or sp.bold;
                if (sp.bold) try writer.writeAll("\x1b[1m");
                if (sp.fg) |c| try writer.print("\x1b[38;2;{d};{d};{d}m", .{ c.r, c.g, c.b });
                try writer.writeAll(sp.text);
                if (has_style) try writer.writeAll("\x1b[0m");
                col += displayWidthStr(sp.text);
            }
            try writer.writeByte('\n');
        }
    }

    fn surfaceAt(self: *const Frame, row: usize, col: usize) ?*const SvgSurface {
        for (self.surfaces.items) |*surf| {
            if (surf.row == row and surf.col == col) return surf;
        }
        return null;
    }
};

pub fn writeKittyImage(writer: *std.Io.Writer, surf: *const SvgSurface) !void {
    const encoder = std.base64.standard.Encoder;
    const raw = surf.pixels;
    const chunk_raw_bytes: usize = 3072; // 4096 base64 chars
    var encode_buf: [4096]u8 = undefined;

    var offset: usize = 0;
    var first = true;
    while (offset < raw.len) {
        const end = @min(offset + chunk_raw_bytes, raw.len);
        const more: u8 = if (end < raw.len) 1 else 0;
        const encoded = encoder.encode(&encode_buf, raw[offset..end]);
        if (first) {
            try writer.print(
                "\x1b_Ga=T,f=32,s={d},v={d},c={d},r={d},q=2,m={d};{s}\x1b\\",
                .{ surf.px_width, surf.px_height, surf.cols, surf.rows, more, encoded },
            );
            first = false;
        } else {
            try writer.print("\x1b_Gm={d};{s}\x1b\\", .{ more, encoded });
        }
        offset = end;
    }
}

pub fn parseColor(hex: []const u8) ?Rgb {
    if (hex.len == 7 and hex[0] == '#') {
        const r = std.fmt.parseInt(u8, hex[1..3], 16) catch return null;
        const g = std.fmt.parseInt(u8, hex[3..5], 16) catch return null;
        const b = std.fmt.parseInt(u8, hex[5..7], 16) catch return null;
        return .{ .r = r, .g = g, .b = b };
    }
    if (hex.len == 4 and hex[0] == '#') {
        const r = std.fmt.parseInt(u8, hex[1..2], 16) catch return null;
        const g = std.fmt.parseInt(u8, hex[2..3], 16) catch return null;
        const b = std.fmt.parseInt(u8, hex[3..4], 16) catch return null;
        return .{ .r = r * 17, .g = g * 17, .b = b * 17 };
    }
    return null;
}

pub inline fn keep(_: anytype) void {}

pub fn eqlStr(a: anytype, b: anytype) bool {
    const sa = unwrapOptStr(a);
    const sb = unwrapOptStr(b);
    if (sa == null and sb == null) return true;
    if (sa == null or sb == null) return false;
    return std.mem.eql(u8, sa.?, sb.?);
}

fn unwrapOptStr(v: anytype) ?[]const u8 {
    const T = @TypeOf(v);
    if (T == @TypeOf(null)) return null;
    if (T == ?[]const u8) return v;
    if (T == []const u8) return v;
    if (@typeInfo(T) == .pointer) {
        return v;
    }
    @compileError("expected string or optional string");
}

fn parseViewBox(vb: []const u8, default_w: f64, default_h: f64) [4]f64 {
    var nums: [4]f64 = .{ 0.0, 0.0, default_w, default_h };
    var it = std.mem.tokenizeAny(u8, vb, " ,\t\r\n");
    var idx: usize = 0;
    while (it.next()) |tok| {
        if (idx >= 4) break;
        nums[idx] = std.fmt.parseFloat(f64, tok) catch break;
        idx += 1;
    }
    if (nums[2] <= 0.0) nums[2] = default_w;
    if (nums[3] <= 0.0) nums[3] = default_h;
    return nums;
}

fn sanitizeText(alloc: std.mem.Allocator, text: []const u8) ![]const u8 {
    const out = try alloc.dupe(u8, text);
    for (out) |*ch| {
        if (ch.* == '\n' or ch.* == '\r') ch.* = ' ';
    }
    return out;
}

fn repeatStr(alloc: std.mem.Allocator, unit: []const u8, count: usize) ![]const u8 {
    if (count == 0 or unit.len == 0) return "";
    const out = try alloc.alloc(u8, unit.len * count);
    for (0..count) |i| {
        @memcpy(out[i * unit.len .. (i + 1) * unit.len], unit);
    }
    return out;
}

fn isZeroWidthCodepoint(cp: u21) bool {
    return cp == 0x200B or
        cp == 0x200C or
        cp == 0x200D or
        cp == 0xFEFF or
        (cp >= 0x0300 and cp <= 0x036F) or
        (cp >= 0x1AB0 and cp <= 0x1AFF) or
        (cp >= 0x1DC0 and cp <= 0x1DFF) or
        (cp >= 0x20D0 and cp <= 0x20FF) or
        (cp >= 0xFE00 and cp <= 0xFE0F) or
        (cp >= 0xFE20 and cp <= 0xFE2F) or
        (cp >= 0xE0100 and cp <= 0xE01EF);
}

fn isWideCodepoint(cp: u21) bool {
    return (cp >= 0x1100 and cp <= 0x115F) or
        cp == 0x2329 or
        cp == 0x232A or
        (cp >= 0x2E80 and cp <= 0xA4CF and cp != 0x303F) or
        (cp >= 0xAC00 and cp <= 0xD7A3) or
        (cp >= 0xF900 and cp <= 0xFAFF) or
        (cp >= 0xFE10 and cp <= 0xFE19) or
        (cp >= 0xFE30 and cp <= 0xFE6F) or
        (cp >= 0xFF00 and cp <= 0xFF60) or
        (cp >= 0xFFE0 and cp <= 0xFFE6) or
        (cp >= 0x1F300 and cp <= 0x1FAFF) or
        (cp >= 0x20000 and cp <= 0x3FFFD);
}

pub fn displayWidthStr(text: []const u8) usize {
    var width: usize = 0;
    var i: usize = 0;
    var zwj_active = false;
    while (i < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            i += 1;
            width += 1;
            zwj_active = false;
            continue;
        };
        if (i + len > text.len) {
            width += 1;
            break;
        }
        const cp = std.unicode.utf8Decode(text[i .. i + len]) catch {
            i += 1;
            width += 1;
            zwj_active = false;
            continue;
        };
        i += len;
        if (cp == 0x200D) {
            zwj_active = true;
            continue;
        }
        if (isZeroWidthCodepoint(cp)) {
            continue;
        }
        if (zwj_active) {
            zwj_active = false;
            continue;
        }
        width += if (isWideCodepoint(cp)) 2 else 1;
    }
    return width;
}

test "displayWidthStr aligns wide CJK, combining marks, and ZWJ emoji in boxes" {
    const sample = "A界e\u{0301}\u{1F469}\u{200D}\u{1F4BB}";
    try std.testing.expectEqual(@as(usize, 6), displayWidthStr(sample));

    var frame = Frame.init(std.testing.allocator, .{ .pixels = false });
    defer frame.deinit();

    const box = try frame.openBox("#3b4261", 4, 1);
    try frame.append(sample, "#c0caf5", false);
    try frame.append(" ", null, false);
    try frame.append("open", "#9ece6a", true);
    frame.newLine();
    try frame.append("0123456789x", "#c0caf5", false);
    frame.newLine();
    try frame.closeBox(box);

    // Both rows have display width 11 (6 + 1 + 4 == 11), so border width is 1 + 1 + 11 + 1 + 1 == 15.
    for (frame.lines.items) |line| {
        try std.testing.expectEqual(@as(usize, 15), line.displayWidth());
    }
}

test "Frame renders rounded boxes, ANSI truecolor, and Kitty graphics protocol with zero leaks" {
    var frame = Frame.init(std.testing.allocator, .{ .pixels = true });
    defer frame.deinit();

    const box = try frame.openBox("#3b4261", 4, 1);
    try frame.beginSvg(2, 1, "0 0 16 16", "*", "#9ece6a");
    try frame.svgCircle(8, 8, 5, "#9ece6a", 0.9);
    try frame.endSvg();
    try frame.append(" ", null, false);
    try frame.append("completed", "#9ece6a", true);
    try frame.append(" ", null, false);
    try frame.append("Edit a.lua", "#c0caf5", true);
    frame.newLine();
    try frame.closeBox(box);

    try std.testing.expectEqual(@as(usize, 1), frame.surfaces.items.len);
    const surf = frame.surfaces.items[0];
    try std.testing.expectEqual(@as(usize, 1), surf.row);
    try std.testing.expectEqual(@as(usize, 2), surf.col);
    // Center pixel of the circle should be painted green.
    const center = (16 * surf.px_width + 16) * 4;
    try std.testing.expect(surf.pixels[center + 3] > 200);

    var ansi = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer ansi.deinit();
    try frame.writeAnsi(&ansi.writer);
    try std.testing.expect(std.mem.indexOf(u8, ansi.written(), "╭─") != null);
    try std.testing.expect(std.mem.indexOf(u8, ansi.written(), "\x1b_Ga=T,f=32,s=32,v=32,c=2,r=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, ansi.written(), "completed") != null);
}
