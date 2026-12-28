const std = @import("std");

pub const Rgba = struct {
    red: u8,
    green: u8,
    blue: u8,
    alpha: u8,
};

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,
};

pub const Bounds = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
};

pub const Clip = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
};

const tau: f64 = 2.0 * std.math.pi;

pub const Surface = struct {
    pixels: []u8,
    width: u32,
    height: u32,
    bounds: Bounds,
    clip_rect: Clip,

    pub fn init(pixels: []u8, width: u32, height: u32) Surface {
        std.debug.assert(pixels.len >= @as(usize, width) * @as(usize, height) * 4);
        const w: i32 = @intCast(width);
        const h: i32 = @intCast(height);
        return .{
            .pixels = pixels,
            .width = width,
            .height = height,
            .bounds = .{
                .left = w,
                .top = h,
                .right = -1,
                .bottom = -1,
            },
            .clip_rect = .{
                .left = 0,
                .top = 0,
                .right = w,
                .bottom = h,
            },
        };
    }

    pub fn isDirty(self: *const Surface) bool {
        return self.bounds.right >= self.bounds.left and self.bounds.bottom >= self.bounds.top;
    }

    pub fn unclip(self: *Surface) void {
        self.clip_rect = .{
            .left = 0,
            .top = 0,
            .right = @intCast(self.width),
            .bottom = @intCast(self.height),
        };
    }

    pub fn clip(self: *Surface, x: f64, y: f64, width: f64, height: f64) void {
        const w: i32 = @intCast(self.width);
        const h: i32 = @intCast(self.height);
        self.clip_rect = .{
            .left = @max(0, floorToI32(x)),
            .top = @max(0, floorToI32(y)),
            .right = @min(w, ceilToI32(x + width)),
            .bottom = @min(h, ceilToI32(y + height)),
        };
    }

    pub fn clear(self: *Surface) void {
        if (self.isDirty()) {
            const x0: usize = @intCast(@max(0, self.bounds.left));
            const x1: usize = @intCast(@min(@as(i32, @intCast(self.width)) - 1, self.bounds.right));
            const y0: usize = @intCast(@max(0, self.bounds.top));
            const y1: usize = @intCast(@min(@as(i32, @intCast(self.height)) - 1, self.bounds.bottom));
            if (x1 >= x0 and y1 >= y0) {
                const span = (x1 - x0 + 1) * 4;
                const stride = @as(usize, self.width) * 4;
                var y = y0;
                while (y <= y1) : (y += 1) {
                    const start = y * stride + x0 * 4;
                    @memset(self.pixels[start .. start + span], 0);
                }
            }
        }
        self.bounds = .{
            .left = @intCast(self.width),
            .top = @intCast(self.height),
            .right = -1,
            .bottom = -1,
        };
        self.unclip();
    }

    pub fn pixel(self: *const Surface, x: u32, y: u32) Rgba {
        const at = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .red = self.pixels[at],
            .green = self.pixels[at + 1],
            .blue = self.pixels[at + 2],
            .alpha = self.pixels[at + 3],
        };
    }

    pub fn disc(self: *Surface, cx: f64, cy: f64, radius: f64, rgb: Rgb, alpha: f64) void {
        const ctx = DiscCoverage{ .cx = cx, .cy = cy, .radius = radius };
        self.fill(
            cx - radius - 1.0,
            cy - radius - 1.0,
            cx + radius + 1.0,
            cy + radius + 1.0,
            rgb,
            alpha,
            ctx,
        );
    }

    pub fn glow(self: *Surface, cx: f64, cy: f64, radius: f64, rgb: Rgb, alpha: f64) void {
        if (radius <= 0.0) return;
        const ctx = GlowCoverage{ .cx = cx, .cy = cy, .radius = radius };
        self.fill(
            cx - radius,
            cy - radius,
            cx + radius,
            cy + radius,
            rgb,
            alpha,
            ctx,
        );
    }

    pub fn ring(self: *Surface, cx: f64, cy: f64, radius: f64, thickness: f64, rgb: Rgb, alpha: f64) void {
        const half = thickness * 0.5;
        const reach = radius + half + 1.0;
        const ctx = RingCoverage{ .cx = cx, .cy = cy, .radius = radius, .half = half };
        self.fill(
            cx - reach,
            cy - reach,
            cx + reach,
            cy + reach,
            rgb,
            alpha,
            ctx,
        );
    }

    pub fn arc(
        self: *Surface,
        cx: f64,
        cy: f64,
        radius: f64,
        thickness: f64,
        from: f64,
        to: f64,
        rgb: Rgb,
        alpha: f64,
    ) void {
        const span = to - from;
        if (span <= 0.0) return;
        if (span >= 1.0) {
            self.ring(cx, cy, radius, thickness, rgb, alpha);
            return;
        }
        const half = thickness * 0.5;
        const reach = radius + half + 1.0;
        const ctx = ArcCoverage{
            .cx = cx,
            .cy = cy,
            .radius = radius,
            .half = half,
            .start = @mod(from, 1.0),
            .span = span,
            .sx = cx + radius * @sin(from * tau),
            .sy = cy - radius * @cos(from * tau),
            .ex = cx + radius * @sin(to * tau),
            .ey = cy - radius * @cos(to * tau),
        };
        self.fill(
            cx - reach,
            cy - reach,
            cx + reach,
            cy + reach,
            rgb,
            alpha,
            ctx,
        );
    }

    pub fn rect(
        self: *Surface,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        rgb: Rgb,
        alpha: f64,
        raw_radius: f64,
        fast: bool,
    ) void {
        const half_w = width * 0.5;
        const half_h = height * 0.5;
        const cx = x + half_w;
        const cy = y + half_h;
        const radius = @max(0.0, @min(raw_radius, @min(half_w, half_h)));
        const ctx = RectCoverage{
            .cx = cx,
            .cy = cy,
            .half_w = half_w,
            .half_h = half_h,
            .radius = radius,
        };
        if (!fast) {
            self.fill(x - 1.0, y - 1.0, x + width + 1.0, y + height + 1.0, rgb, alpha, ctx);
            return;
        }
        self.fillCore(
            x - 1.0,
            y - 1.0,
            x + width + 1.0,
            y + height + 1.0,
            rgb,
            alpha,
            ctx,
            cx,
            cy,
            half_w - radius - 0.5,
            half_h - 0.5,
            half_w - 0.5,
            half_h - radius - 0.5,
            true,
        );
    }

    pub fn border(
        self: *Surface,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        thickness: f64,
        rgb: Rgb,
        alpha: f64,
        raw_radius: f64,
        fast: bool,
    ) void {
        const half_w = width * 0.5;
        const half_h = height * 0.5;
        const cx = x + half_w;
        const cy = y + half_h;
        const radius = @max(0.0, @min(raw_radius, @min(half_w, half_h)));
        const ctx = BorderCoverage{
            .cx = cx,
            .cy = cy,
            .half_w = half_w,
            .half_h = half_h,
            .radius = radius,
            .half_thickness = thickness * 0.5,
        };
        if (!fast) {
            self.fill(x - 1.0, y - 1.0, x + width + 1.0, y + height + 1.0, rgb, alpha, ctx);
            return;
        }
        self.fillCore(
            x - 1.0,
            y - 1.0,
            x + width + 1.0,
            y + height + 1.0,
            rgb,
            alpha,
            ctx,
            cx,
            cy,
            half_w - radius - thickness - 0.5,
            half_h - thickness - 0.5,
            half_w - thickness - 0.5,
            half_h - radius - thickness - 0.5,
            false,
        );
    }

    pub fn line(
        self: *Surface,
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
        thickness: f64,
        rgb: Rgb,
        alpha: f64,
    ) void {
        const dx = x1 - x0;
        const dy = y1 - y0;
        const length_sq = dx * dx + dy * dy;
        const half = thickness * 0.5;
        const reach = half + 1.0;
        const ctx = LineCoverage{
            .x0 = x0,
            .y0 = y0,
            .dx = dx,
            .dy = dy,
            .length_sq = length_sq,
            .half = half,
        };
        self.fill(
            @min(x0, x1) - reach,
            @min(y0, y1) - reach,
            @max(x0, x1) + reach,
            @max(y0, y1) + reach,
            rgb,
            alpha,
            ctx,
        );
    }

    pub fn erase(self: *Surface, x: f64, y: f64, width: f64, height: f64) void {
        const x0 = @max(0, floorToI32(x));
        const y0 = @max(0, floorToI32(y));
        const x1 = @min(@as(i32, @intCast(self.width)) - 1, floorToI32(x + width) - 1);
        const y1 = @min(@as(i32, @intCast(self.height)) - 1, floorToI32(y + height) - 1);
        if (x1 < x0 or y1 < y0) return;

        const ux0: usize = @intCast(x0);
        const ux1: usize = @intCast(x1);
        const span = (ux1 - ux0 + 1) * 4;
        const stride = @as(usize, self.width) * 4;
        var row: usize = @intCast(y0);
        const end_row: usize = @intCast(y1);
        while (row <= end_row) : (row += 1) {
            const start = row * stride + ux0 * 4;
            @memset(self.pixels[start .. start + span], 0);
        }
    }

    fn recordBounds(self: *Surface, x0: i32, y0: i32, x1: i32, y1: i32) void {
        self.bounds.left = @min(self.bounds.left, x0);
        self.bounds.top = @min(self.bounds.top, y0);
        self.bounds.right = @max(self.bounds.right, x1);
        self.bounds.bottom = @max(self.bounds.bottom, y1);
    }

    fn fill(
        self: *Surface,
        raw_x0: f64,
        raw_y0: f64,
        raw_x1: f64,
        raw_y1: f64,
        rgb: Rgb,
        alpha: f64,
        coverage: anytype,
    ) void {
        const x0 = @max(self.clip_rect.left, floorToI32(raw_x0));
        const y0 = @max(self.clip_rect.top, floorToI32(raw_y0));
        const x1 = @min(self.clip_rect.right - 1, ceilToI32(raw_x1));
        const y1 = @min(self.clip_rect.bottom - 1, ceilToI32(raw_y1));
        if (x1 < x0 or y1 < y0 or alpha <= 0.0) return;

        const stride = @as(usize, self.width) * 4;
        const rf: f64 = @floatFromInt(rgb.r);
        const gf: f64 = @floatFromInt(rgb.g);
        const bf: f64 = @floatFromInt(rgb.b);

        var y = y0;
        while (y <= y1) : (y += 1) {
            const py = @as(f64, @floatFromInt(y)) + 0.5;
            const row_base = @as(usize, @intCast(y)) * stride;
            var x = x0;
            while (x <= x1) : (x += 1) {
                const px = @as(f64, @floatFromInt(x)) + 0.5;
                const source = alpha * coverage.sample(px, py);
                if (source > 0.0) {
                    const at = row_base + @as(usize, @intCast(x)) * 4;
                    blendPixel(self.pixels, at, rf, gf, bf, source);
                }
            }
        }

        self.recordBounds(x0, y0, x1, y1);
    }

    fn fillCore(
        self: *Surface,
        raw_x0: f64,
        raw_y0: f64,
        raw_x1: f64,
        raw_y1: f64,
        rgb: Rgb,
        alpha: f64,
        coverage: anytype,
        cx: f64,
        cy: f64,
        tall_x: f64,
        tall_y: f64,
        wide_x: f64,
        wide_y: f64,
        solid: bool,
    ) void {
        const x0 = @max(self.clip_rect.left, floorToI32(raw_x0));
        const y0 = @max(self.clip_rect.top, floorToI32(raw_y0));
        const x1 = @min(self.clip_rect.right - 1, ceilToI32(raw_x1));
        const y1 = @min(self.clip_rect.bottom - 1, ceilToI32(raw_y1));
        if (x1 < x0 or y1 < y0 or alpha <= 0.0) return;

        const stride = @as(usize, self.width) * 4;
        const rf: f64 = @floatFromInt(rgb.r);
        const gf: f64 = @floatFromInt(rgb.g);
        const bf: f64 = @floatFromInt(rgb.b);
        const s = @min(alpha, 1.0);
        const keep = 1.0 - s;

        const tall_x0 = ceilToI32(cx - tall_x - 0.5) + 1;
        const tall_x1 = floorToI32(cx + tall_x - 0.5) - 1;
        const tall_y0 = ceilToI32(cy - tall_y - 0.5) + 1;
        const tall_y1 = floorToI32(cy + tall_y - 0.5) - 1;
        const wide_x0 = ceilToI32(cx - wide_x - 0.5) + 1;
        const wide_x1 = floorToI32(cx + wide_x - 0.5) - 1;
        const wide_y0 = ceilToI32(cy - wide_y - 0.5) + 1;
        const wide_y1 = floorToI32(cy + wide_y - 0.5) - 1;

        var y = y0;
        while (y <= y1) : (y += 1) {
            const py = @as(f64, @floatFromInt(y)) + 0.5;
            const row_base = @as(usize, @intCast(y)) * stride;

            var inner_from: i32 = x1 + 1;
            var inner_to: i32 = x1;
            if (y >= wide_y0 and y <= wide_y1) {
                inner_from = @max(x0, wide_x0);
                inner_to = @min(x1, wide_x1);
            } else if (y >= tall_y0 and y <= tall_y1) {
                inner_from = @max(x0, tall_x0);
                inner_to = @min(x1, tall_x1);
            }

            if (inner_from <= inner_to) {
                scanSpan(self.pixels, row_base, x0, inner_from - 1, py, rf, gf, bf, alpha, coverage);
                if (solid) {
                    fillSpan(self.pixels, row_base, inner_from, inner_to, rgb, rf, gf, bf, s, keep);
                }
                scanSpan(self.pixels, row_base, inner_to + 1, x1, py, rf, gf, bf, alpha, coverage);
            } else {
                scanSpan(self.pixels, row_base, x0, x1, py, rf, gf, bf, alpha, coverage);
            }
        }

        self.recordBounds(x0, y0, x1, y1);
    }
};

inline fn floorToI32(v: f64) i32 {
    return @intFromFloat(@floor(v));
}

inline fn ceilToI32(v: f64) i32 {
    return @intFromFloat(@ceil(v));
}

inline fn clampByte(v: f64) u8 {
    if (v <= 0.0) return 0;
    if (v >= 255.0) return 255;
    return @intFromFloat(v);
}

inline fn blendPixel(pixels: []u8, at: usize, r: f64, g: f64, b: f64, source: f64) void {
    const s = @min(source, 1.0);
    const dst_a = @as(f64, @floatFromInt(pixels[at + 3])) / 255.0;
    const under = dst_a * (1.0 - s);
    const out = s + under;
    const inv_out = 1.0 / out;

    pixels[at] = clampByte((r * s + @as(f64, @floatFromInt(pixels[at])) * under) * inv_out);
    pixels[at + 1] = clampByte((g * s + @as(f64, @floatFromInt(pixels[at + 1])) * under) * inv_out);
    pixels[at + 2] = clampByte((b * s + @as(f64, @floatFromInt(pixels[at + 2])) * under) * inv_out);
    pixels[at + 3] = clampByte(out * 255.0);
}

inline fn scanSpan(
    pixels: []u8,
    row_base: usize,
    from: i32,
    to: i32,
    py: f64,
    r: f64,
    g: f64,
    b: f64,
    alpha: f64,
    coverage: anytype,
) void {
    if (to < from) return;
    var x = from;
    while (x <= to) : (x += 1) {
        const px = @as(f64, @floatFromInt(x)) + 0.5;
        const source = alpha * coverage.sample(px, py);
        if (source > 0.0) {
            const at = row_base + @as(usize, @intCast(x)) * 4;
            blendPixel(pixels, at, r, g, b, source);
        }
    }
}

inline fn fillSpan(
    pixels: []u8,
    row_base: usize,
    from: i32,
    to: i32,
    rgb: Rgb,
    r: f64,
    g: f64,
    b: f64,
    s: f64,
    keep: f64,
) void {
    if (to < from) return;
    if (s >= 1.0) {
        var x = from;
        while (x <= to) : (x += 1) {
            const at = row_base + @as(usize, @intCast(x)) * 4;
            pixels[at] = rgb.r;
            pixels[at + 1] = rgb.g;
            pixels[at + 2] = rgb.b;
            pixels[at + 3] = 255;
        }
        return;
    }

    var x = from;
    while (x <= to) : (x += 1) {
        const at = row_base + @as(usize, @intCast(x)) * 4;
        const under = (@as(f64, @floatFromInt(pixels[at + 3])) / 255.0) * keep;
        const out = s + under;
        const inv_out = 1.0 / out;

        pixels[at] = clampByte((r * s + @as(f64, @floatFromInt(pixels[at])) * under) * inv_out);
        pixels[at + 1] = clampByte((g * s + @as(f64, @floatFromInt(pixels[at + 1])) * under) * inv_out);
        pixels[at + 2] = clampByte((b * s + @as(f64, @floatFromInt(pixels[at + 2])) * under) * inv_out);
        pixels[at + 3] = clampByte(out * 255.0);
    }
}

inline fn measureEdge(distance: f64) f64 {
    return @max(0.0, @min(1.0, 0.5 - distance));
}

inline fn measureBoxDistance(px: f64, py: f64, cx: f64, cy: f64, half_w: f64, half_h: f64, radius: f64) f64 {
    const qx = @abs(px - cx) - (half_w - radius);
    const qy = @abs(py - cy) - (half_h - radius);
    const ox = @max(qx, 0.0);
    const oy = @max(qy, 0.0);
    const outside = @sqrt(ox * ox + oy * oy);
    return outside + @min(@max(qx, qy), 0.0) - radius;
}

const DiscCoverage = struct {
    cx: f64,
    cy: f64,
    radius: f64,

    inline fn sample(self: DiscCoverage, x: f64, y: f64) f64 {
        const dx = x - self.cx;
        const dy = y - self.cy;
        return measureEdge(@sqrt(dx * dx + dy * dy) - self.radius);
    }
};

const GlowCoverage = struct {
    cx: f64,
    cy: f64,
    radius: f64,

    inline fn sample(self: GlowCoverage, x: f64, y: f64) f64 {
        const dx = x - self.cx;
        const dy = y - self.cy;
        const falloff = 1.0 - @sqrt(dx * dx + dy * dy) / self.radius;
        return if (falloff > 0.0) falloff * falloff else 0.0;
    }
};

const RingCoverage = struct {
    cx: f64,
    cy: f64,
    radius: f64,
    half: f64,

    inline fn sample(self: RingCoverage, x: f64, y: f64) f64 {
        const dx = x - self.cx;
        const dy = y - self.cy;
        return measureEdge(@abs(@sqrt(dx * dx + dy * dy) - self.radius) - self.half);
    }
};

const ArcCoverage = struct {
    cx: f64,
    cy: f64,
    radius: f64,
    half: f64,
    start: f64,
    span: f64,
    sx: f64,
    sy: f64,
    ex: f64,
    ey: f64,

    inline fn sample(self: ArcCoverage, x: f64, y: f64) f64 {
        const dx = x - self.cx;
        const dy = y - self.cy;
        const along = @mod(std.math.atan2(dx, -dy) / tau - self.start, 1.0);
        const body = if (along <= self.span)
            measureEdge(@abs(@sqrt(dx * dx + dy * dy) - self.radius) - self.half)
        else
            0.0;
        const sdx = x - self.sx;
        const sdy = y - self.sy;
        const edx = x - self.ex;
        const edy = y - self.ey;
        const cap_s = measureEdge(@sqrt(sdx * sdx + sdy * sdy) - self.half);
        const cap_e = measureEdge(@sqrt(edx * edx + edy * edy) - self.half);
        return @max(body, @max(cap_s, cap_e));
    }
};

const RectCoverage = struct {
    cx: f64,
    cy: f64,
    half_w: f64,
    half_h: f64,
    radius: f64,

    inline fn sample(self: RectCoverage, x: f64, y: f64) f64 {
        return measureEdge(measureBoxDistance(x, y, self.cx, self.cy, self.half_w, self.half_h, self.radius));
    }
};

const BorderCoverage = struct {
    cx: f64,
    cy: f64,
    half_w: f64,
    half_h: f64,
    radius: f64,
    half_thickness: f64,

    inline fn sample(self: BorderCoverage, x: f64, y: f64) f64 {
        const d = measureBoxDistance(x, y, self.cx, self.cy, self.half_w, self.half_h, self.radius);
        return measureEdge(@abs(d + self.half_thickness) - self.half_thickness);
    }
};

const LineCoverage = struct {
    x0: f64,
    y0: f64,
    dx: f64,
    dy: f64,
    length_sq: f64,
    half: f64,

    inline fn sample(self: LineCoverage, x: f64, y: f64) f64 {
        const along = if (self.length_sq > 0.0)
            @max(0.0, @min(1.0, ((x - self.x0) * self.dx + (y - self.y0) * self.dy) / self.length_sq))
        else
            0.0;
        const px = x - self.x0 - along * self.dx;
        const py = y - self.y0 - along * self.dy;
        return measureEdge(@sqrt(px * px + py * py) - self.half);
    }
};

test "Surface fills rounded rects identically on fast and full paths" {
    const allocator = std.testing.allocator;
    const red = Rgb{ .r = 255, .g = 80, .b = 0 };
    const bg = Rgb{ .r = 40, .g = 90, .b = 160 };

    const a_buf = try allocator.alloc(u8, 64 * 64 * 4);
    defer allocator.free(a_buf);
    @memset(a_buf, 0);
    var a = Surface.init(a_buf, 64, 64);
    a.rect(0, 0, 64, 64, bg, 0.4, 0, false);
    a.rect(6.5, 8.25, 42.3, 31.7, red, 0.5, 6.0, false);
    a.border(10.0, 12.0, 36.0, 28.0, 2.5, red, 1.0, 5.0, false);

    const b_buf = try allocator.alloc(u8, 64 * 64 * 4);
    defer allocator.free(b_buf);
    @memset(b_buf, 0);
    var b = Surface.init(b_buf, 64, 64);
    b.rect(0, 0, 64, 64, bg, 0.4, 0, true);
    b.rect(6.5, 8.25, 42.3, 31.7, red, 0.5, 6.0, true);
    b.border(10.0, 12.0, 36.0, 28.0, 2.5, red, 1.0, 5.0, true);

    try std.testing.expectEqualSlices(u8, a_buf, b_buf);
    try std.testing.expectEqual(a.bounds, b.bounds);
}

test "Surface renders disc, ring, arc, line, glow, clip, and clear" {
    const allocator = std.testing.allocator;
    const red = Rgb{ .r = 255, .g = 0, .b = 0 };

    const buf = try allocator.alloc(u8, 40 * 40 * 4);
    defer allocator.free(buf);
    @memset(buf, 0);
    var s = Surface.init(buf, 40, 40);

    try std.testing.expect(!s.isDirty());
    s.disc(10, 10, 4, red, 1.0);
    try std.testing.expect(s.isDirty());
    try std.testing.expectEqual(@as(u8, 255), s.pixel(10, 10).alpha);
    try std.testing.expectEqual(@as(u8, 0), s.pixel(1, 1).alpha);

    s.clear();
    try std.testing.expect(!s.isDirty());
    try std.testing.expectEqual(@as(u8, 0), s.pixel(10, 10).alpha);

    s.arc(20, 20, 10, 4, 0.9, 1.2, red, 1.0);
    try std.testing.expectEqual(@as(u8, 255), s.pixel(20, 9).alpha);
    try std.testing.expectEqual(@as(u8, 0), s.pixel(30, 20).alpha);

    s.clear();
    s.clip(4, 4, 4, 4);
    s.rect(0, 0, 40, 40, red, 1.0, 0, true);
    try std.testing.expectEqual(@as(u8, 0), s.pixel(0, 0).alpha);
    try std.testing.expectEqual(@as(u8, 255), s.pixel(5, 5).alpha);
}
