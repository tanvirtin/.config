const std = @import("std");
const bitmap = @import("bitmap.zig");

pub const Rgb = bitmap.Rgb;
pub const Surface = bitmap.Surface;

const max_scissor_depth: usize = 32;
const max_path_steps: usize = 16;

pub const Rect = struct {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
};

pub const Command = union(enum) {
    rectangle: struct {
        x: f64,
        y: f64,
        w: f64,
        h: f64,
        color: Rgb,
        opacity: f64 = 1.0,
        radius: f64 = 0.0,
    },
    border: struct {
        x: f64,
        y: f64,
        w: f64,
        h: f64,
        width: f64 = 1.0,
        color: Rgb,
        opacity: f64 = 1.0,
        radius: f64 = 0.0,
    },
    disc: struct {
        cx: f64,
        cy: f64,
        radius: f64,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    ring: struct {
        cx: f64,
        cy: f64,
        radius: f64,
        thickness: f64 = 1.0,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    arc: struct {
        cx: f64,
        cy: f64,
        radius: f64,
        thickness: f64 = 1.0,
        from: f64,
        to: f64,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    line: struct {
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
        thickness: f64 = 1.0,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    glow: struct {
        cx: f64,
        cy: f64,
        radius: f64,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    path: struct {
        d: []const u8,
        scale_x: f64 = 1.0,
        scale_y: f64 = 1.0,
        thickness: f64 = 1.5,
        color: Rgb,
        opacity: f64 = 1.0,
    },
    scissor_start: Rect,
    scissor_end: void,
};

fn intersectRect(outer: ?Rect, inner: Rect) Rect {
    const o = outer orelse return .{
        .x = inner.x,
        .y = inner.y,
        .w = @max(0.0, inner.w),
        .h = @max(0.0, inner.h),
    };
    const x = @max(o.x, inner.x);
    const y = @max(o.y, inner.y);
    const right = @min(o.x + o.w, inner.x + inner.w);
    const bottom = @min(o.y + o.h, inner.y + inner.h);
    return .{
        .x = x,
        .y = y,
        .w = @max(0.0, right - x),
        .h = @max(0.0, bottom - y),
    };
}

fn applyClip(surface: *Surface, clip_rect: ?Rect) void {
    if (clip_rect) |c| {
        surface.clip(c.x, c.y, c.w, c.h);
    } else {
        surface.unclip();
    }
}

pub fn run(surface: *Surface, commands: []const Command, ox: f64, oy: f64) void {
    var stack: [max_scissor_depth]?Rect = undefined;
    var depth: usize = 0;
    var current: ?Rect = null;

    for (commands) |cmd| {
        switch (cmd) {
            .scissor_start => |r| {
                const shifted = Rect{ .x = r.x - ox, .y = r.y - oy, .w = r.w, .h = r.h };
                if (depth < max_scissor_depth) {
                    stack[depth] = current;
                    depth += 1;
                }
                current = intersectRect(current, shifted);
                applyClip(surface, current);
            },
            .scissor_end => {
                if (depth > 0) {
                    depth -= 1;
                    current = stack[depth];
                    applyClip(surface, current);
                }
            },
            .rectangle => |r| surface.rect(r.x - ox, r.y - oy, r.w, r.h, r.color, r.opacity, r.radius, true),
            .border => |b| surface.border(b.x - ox, b.y - oy, b.w, b.h, b.width, b.color, b.opacity, b.radius, true),
            .disc => |d| surface.disc(d.cx - ox, d.cy - oy, d.radius, d.color, d.opacity),
            .ring => |r| surface.ring(r.cx - ox, r.cy - oy, r.radius, r.thickness, r.color, r.opacity),
            .arc => |a| surface.arc(a.cx - ox, a.cy - oy, a.radius, a.thickness, a.from, a.to, a.color, a.opacity),
            .line => |l| surface.line(l.x0 - ox, l.y0 - oy, l.x1 - ox, l.y1 - oy, l.thickness, l.color, l.opacity),
            .glow => |g| surface.glow(g.cx - ox, g.cy - oy, g.radius, g.color, g.opacity),
            .path => |p| strokePath(surface, p.d, p.scale_x, p.scale_y, -ox, -oy, p.thickness, p.color, p.opacity),
        }
    }

    surface.unclip();
}

const PathParser = struct {
    src: []const u8,
    pos: usize = 0,

    fn skipSeparators(self: *PathParser) void {
        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r' or ch == ',') {
                self.pos += 1;
            } else {
                break;
            }
        }
    }

    fn peekCommand(self: *PathParser) ?u8 {
        self.skipSeparators();
        if (self.pos >= self.src.len) return null;
        const ch = self.src[self.pos];
        if ((ch >= 'A' and ch <= 'Z') or (ch >= 'a' and ch <= 'z')) return ch;
        return null;
    }

    fn nextNumber(self: *PathParser) ?f64 {
        self.skipSeparators();
        if (self.pos >= self.src.len) return null;
        const start = self.pos;
        if (self.src[self.pos] == '+' or self.src[self.pos] == '-') self.pos += 1;
        var has_digits = false;
        while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
            has_digits = true;
            self.pos += 1;
        }
        if (self.pos < self.src.len and self.src[self.pos] == '.') {
            self.pos += 1;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                has_digits = true;
                self.pos += 1;
            }
        }
        if (!has_digits) {
            self.pos = start;
            return null;
        }
        return std.fmt.parseFloat(f64, self.src[start..self.pos]) catch null;
    }
};

pub fn strokePath(
    surface: *Surface,
    d: []const u8,
    scale_x: f64,
    scale_y: f64,
    offset_x: f64,
    offset_y: f64,
    thickness: f64,
    color: Rgb,
    opacity: f64,
) void {
    var parser = PathParser{ .src = d };
    var cmd: u8 = 0;
    var cx: f64 = 0.0;
    var cy: f64 = 0.0;
    var sx: f64 = 0.0;
    var sy: f64 = 0.0;

    var guard: usize = 0;
    while (guard < 4096) : (guard += 1) {
        if (parser.peekCommand()) |next_cmd| {
            cmd = next_cmd;
            parser.pos += 1;
        } else if (cmd == 0) {
            break;
        }

        switch (cmd) {
            'M', 'm' => {
                const x = parser.nextNumber() orelse break;
                const y = parser.nextNumber() orelse break;
                if (cmd == 'm') {
                    cx += x;
                    cy += y;
                } else {
                    cx = x;
                    cy = y;
                }
                sx = cx;
                sy = cy;
                cmd = if (cmd == 'm') 'l' else 'L';
            },
            'L', 'l' => {
                const x = parser.nextNumber() orelse break;
                const y = parser.nextNumber() orelse break;
                const nx = if (cmd == 'l') cx + x else x;
                const ny = if (cmd == 'l') cy + y else y;
                surface.line(
                    offset_x + cx * scale_x,
                    offset_y + cy * scale_y,
                    offset_x + nx * scale_x,
                    offset_y + ny * scale_y,
                    thickness,
                    color,
                    opacity,
                );
                cx = nx;
                cy = ny;
            },
            'H', 'h' => {
                const x = parser.nextNumber() orelse break;
                const nx = if (cmd == 'h') cx + x else x;
                surface.line(
                    offset_x + cx * scale_x,
                    offset_y + cy * scale_y,
                    offset_x + nx * scale_x,
                    offset_y + cy * scale_y,
                    thickness,
                    color,
                    opacity,
                );
                cx = nx;
            },
            'V', 'v' => {
                const y = parser.nextNumber() orelse break;
                const ny = if (cmd == 'v') cy + y else y;
                surface.line(
                    offset_x + cx * scale_x,
                    offset_y + cy * scale_y,
                    offset_x + cx * scale_x,
                    offset_y + ny * scale_y,
                    thickness,
                    color,
                    opacity,
                );
                cy = ny;
            },
            'Q', 'q' => {
                const qx = parser.nextNumber() orelse break;
                const qy = parser.nextNumber() orelse break;
                const x = parser.nextNumber() orelse break;
                const y = parser.nextNumber() orelse break;
                const ctrl_x = if (cmd == 'q') cx + qx else qx;
                const ctrl_y = if (cmd == 'q') cy + qy else qy;
                const nx = if (cmd == 'q') cx + x else x;
                const ny = if (cmd == 'q') cy + y else y;
                var prev_x = cx;
                var prev_y = cy;
                var step: usize = 1;
                while (step <= max_path_steps) : (step += 1) {
                    const t = @as(f64, @floatFromInt(step)) / @as(f64, @floatFromInt(max_path_steps));
                    const u = 1.0 - t;
                    const px = u * u * cx + 2.0 * u * t * ctrl_x + t * t * nx;
                    const py = u * u * cy + 2.0 * u * t * ctrl_y + t * t * ny;
                    surface.line(
                        offset_x + prev_x * scale_x,
                        offset_y + prev_y * scale_y,
                        offset_x + px * scale_x,
                        offset_y + py * scale_y,
                        thickness,
                        color,
                        opacity,
                    );
                    prev_x = px;
                    prev_y = py;
                }
                cx = nx;
                cy = ny;
            },
            'Z', 'z' => {
                surface.line(
                    offset_x + cx * scale_x,
                    offset_y + cy * scale_y,
                    offset_x + sx * scale_x,
                    offset_y + sy * scale_y,
                    thickness,
                    color,
                    opacity,
                );
                cx = sx;
                cy = sy;
                cmd = 0;
            },
            else => break,
        }
    }
}

test "paint.run executes clipped vector commands and SVG path" {
    const allocator = std.testing.allocator;
    const buf = try allocator.alloc(u8, 32 * 32 * 4);
    defer allocator.free(buf);
    @memset(buf, 0);
    var surface = Surface.init(buf, 32, 32);

    const commands = [_]Command{
        .{ .scissor_start = .{ .x = 4, .y = 4, .w = 24, .h = 24 } },
        .{ .rectangle = .{ .x = 0, .y = 0, .w = 32, .h = 32, .color = .{ .r = 30, .g = 40, .b = 60 } } },
        .{ .path = .{ .d = "M 6 16 L 26 16", .thickness = 2.0, .color = .{ .r = 158, .g = 206, .b = 106 } } },
        .{ .disc = .{ .cx = 16, .cy = 16, .radius = 3.0, .color = .{ .r = 255, .g = 0, .b = 0 } } },
        .scissor_end,
    };

    run(&surface, &commands, 0, 0);

    try std.testing.expectEqual(@as(u8, 0), surface.pixel(1, 1).alpha);
    try std.testing.expectEqual(@as(u8, 255), surface.pixel(16, 16).red);
    try std.testing.expectEqual(@as(u8, 206), surface.pixel(8, 16).green);
}
