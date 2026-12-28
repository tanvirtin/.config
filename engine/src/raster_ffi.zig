const raster = @import("lib/raster/bitmap.zig");

fn makeSurface(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
) raster.Surface {
    const len = @as(usize, width) * @as(usize, height) * 4;
    return .{
        .pixels = pixels[0..len],
        .width = width,
        .height = height,
        .bounds = .{
            .left = bounds_ptr[0],
            .top = bounds_ptr[1],
            .right = bounds_ptr[2],
            .bottom = bounds_ptr[3],
        },
        .clip_rect = .{
            .left = clip_ptr[0],
            .top = clip_ptr[1],
            .right = clip_ptr[2],
            .bottom = clip_ptr[3],
        },
    };
}

fn writeBounds(bounds_ptr: [*]i32, bounds: raster.Bounds) void {
    bounds_ptr[0] = bounds.left;
    bounds_ptr[1] = bounds.top;
    bounds_ptr[2] = bounds.right;
    bounds_ptr[3] = bounds.bottom;
}

export fn tin_raster_clear(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]i32,
    bounds_ptr: [*]i32,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.clear();
    writeBounds(bounds_ptr, surface.bounds);
    clip_ptr[0] = surface.clip_rect.left;
    clip_ptr[1] = surface.clip_rect.top;
    clip_ptr[2] = surface.clip_rect.right;
    clip_ptr[3] = surface.clip_rect.bottom;
}

export fn tin_raster_disc(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    cx: f64,
    cy: f64,
    radius: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.disc(cx, cy, radius, .{ .r = r, .g = g, .b = b }, alpha);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_glow(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    cx: f64,
    cy: f64,
    radius: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.glow(cx, cy, radius, .{ .r = r, .g = g, .b = b }, alpha);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_ring(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    cx: f64,
    cy: f64,
    radius: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.ring(cx, cy, radius, thickness, .{ .r = r, .g = g, .b = b }, alpha);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_arc(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    cx: f64,
    cy: f64,
    radius: f64,
    thickness: f64,
    from: f64,
    to: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.arc(cx, cy, radius, thickness, from, to, .{ .r = r, .g = g, .b = b }, alpha);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_rect(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
    radius: f64,
    fast: u8,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.rect(x, y, w, h, .{ .r = r, .g = g, .b = b }, alpha, radius, fast != 0);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_border(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
    radius: f64,
    fast: u8,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.border(x, y, w, h, thickness, .{ .r = r, .g = g, .b = b }, alpha, radius, fast != 0);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_line(
    pixels: [*]u8,
    width: u32,
    height: u32,
    clip_ptr: [*]const i32,
    bounds_ptr: [*]i32,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f64,
) callconv(.c) void {
    var surface = makeSurface(pixels, width, height, clip_ptr, bounds_ptr);
    surface.line(x0, y0, x1, y1, thickness, .{ .r = r, .g = g, .b = b }, alpha);
    writeBounds(bounds_ptr, surface.bounds);
}

export fn tin_raster_erase(
    pixels: [*]u8,
    width: u32,
    height: u32,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
) callconv(.c) void {
    const len = @as(usize, width) * @as(usize, height) * 4;
    var surface = raster.Surface.init(pixels[0..len], width, height);
    surface.erase(x, y, w, h);
}
