const std = @import("std");

export fn count_lines(data: [*]const u8, len: usize) usize {
    if (len == 0) return 0;
    const bytes = data[0..len];
    return std.mem.countScalar(u8, bytes, '\n') + @as(usize, @intFromBool(bytes[len - 1] != '\n'));
}
