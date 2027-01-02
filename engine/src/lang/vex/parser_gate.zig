const std = @import("std");
const diag_mod = @import("diagnostic.zig");
const blocks = @import("parser_blocks.zig");

const max_source_len: usize = 4 * 1024 * 1024;

fn keywordEnd(source: []const u8, at: usize) usize {
    var i = at;
    while (i < source.len and std.ascii.isAlphabetic(source[i])) i += 1;
    return i;
}

fn byteOffset(at: usize) u32 {
    return @intCast(at);
}

fn missingEndSpan(source: []const u8, at: usize) diag_mod.Span {
    const len: usize = if (source.len - at >= 2 and source[at] == '<' and source[at + 1] == '/') 2 else 0;
    return .{ .start = byteOffset(at), .end = byteOffset(at + len) };
}

pub fn run(alloc: std.mem.Allocator, source: []const u8, sink: anytype) !void {
    if (source.len > max_source_len) return error.SourceTooLarge;

    var tree = try blocks.parseTree(source, alloc);
    defer tree.deinit(alloc);

    if (tree.missing_end) |missing| {
        const opener_end = keywordEnd(source, missing.opener);
        var related: [2]diag_mod.Related = undefined;
        related[0] = .{
            .span = .{ .start = byteOffset(missing.opener), .end = byteOffset(opener_end) },
            .message = "unclosed block",
        };
        var related_len: usize = 1;
        if (missing.nested) |nested| {
            related[1] = .{
                .span = .{ .start = byteOffset(nested), .end = byteOffset(keywordEnd(source, nested)) },
                .message = "nested block starts here",
            };
            related_len = 2;
        }
        const replacement = tree.replacement orelse "";
        const suggestions = [_]diag_mod.Suggestion{.{
            .span = .{ .start = byteOffset(missing.insertion), .end = byteOffset(missing.insertion) },
            .replacement = replacement,
        }};
        const d = diag_mod.Diagnostic{
            .severity = .err,
            .span = missingEndSpan(source, missing.at),
            .code = "D3.missing-end",
            .message = if (missing.at < source.len) "missing end before closing tag" else "missing end at end of input",
            .related = related[0..related_len],
            .suggestions = &suggestions,
        };
        try sink.report(d);
        return error.RecoveredSyntax;
    }

    if (tree.errors > 0) {
        const d = diag_mod.Diagnostic{
            .severity = .err,
            .span = .{ .start = 0, .end = 0 },
            .code = "D3.syntax",
            .message = "structural syntax error",
        };
        try sink.report(d);
        return error.RecoveredSyntax;
    }

    try tree.requireClean();
    try sink.publish(&tree);
}
