pub const source = @import("source.zig");
pub const diagnostic = @import("diagnostic.zig");
pub const intern = @import("intern.zig");
pub const fs = @import("fs.zig");
pub const output = @import("output.zig");
pub const platform = @import("platform/platform.zig");
pub const process = @import("process.zig");
pub const runtime = @import("runtime.zig");
pub const template = @import("template.zig");
pub const utils = @import("utils.zig");

test {
    _ = source;
    _ = diagnostic;
    _ = intern;
    _ = fs;
    _ = output;
    _ = platform;
    _ = process;
    _ = runtime;
    _ = template;
    _ = utils;
}
