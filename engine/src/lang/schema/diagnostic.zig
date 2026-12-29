const yaml = @import("yaml");
const output = @import("foundation").output;

const shared = @import("foundation").diagnostic;
pub const Span = shared.Span;
pub const Severity = shared.Severity;
pub const Related = shared.Related;
pub const Suggestion = shared.Suggestion;
pub const Diagnostic = shared.Diagnostic;

pub fn spanFromValue(value: yaml.Value) Span {
    if (value.idx >= value.tree.nodes.items.len)
        return Span{ .file_id = 0, .start = 0, .end = 0 };
    const node = value.tree.nodes.items[value.idx];
    return Span{ .file_id = 0, .start = node.start, .end = node.end };
}

pub fn printDiagnostics(diags: []const Diagnostic) void {
    for (diags) |d| {
        output.plain("  [{s}] {s} at byte {d}", .{ d.code, d.message, d.span.start });
    }
}
