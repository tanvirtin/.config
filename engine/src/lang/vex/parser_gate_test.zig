const std = @import("std");
const gate = @import("parser_gate.zig");
const diag = @import("diagnostic.zig");
const blocks = @import("parser_blocks.zig");
const fixture = @import("parser_recovery_test.zig");

const eof_source = "function example()";
const Expected = enum { broken, eof, lexical };

const Spy = struct {
    publishes: usize = 0,
    artifact: []const u8 = "sentinel",
    reports: usize = 0,
    expected: ?Expected = null,
    verified: bool = false,
    fail_report: ?anyerror = null,

    fn expectUntouched(self: *const Spy) !void {
        try std.testing.expectEqual(@as(usize, 0), self.publishes);
        try std.testing.expectEqual(@as(usize, 0), self.reports);
        try std.testing.expectEqualStrings("sentinel", self.artifact);
    }

    fn spanAt(start: usize, end: usize) diag.Span {
        return .{ .file_id = 0, .start = @intCast(start), .end = @intCast(end) };
    }

    pub fn report(self: *Spy, d: diag.Diagnostic) !void {
        self.reports += 1;
        switch (self.expected orelse return error.UnexpectedReport) {
            .broken => {
                try std.testing.expectEqualStrings("D3.missing-end", d.code);
                try std.testing.expectEqual(spanAt(fixture.closing_tag_at, fixture.closing_tag_at + 2), d.span);
                try std.testing.expectEqual(@as(usize, 2), d.related.len);
                try std.testing.expectEqual(spanAt(fixture.row_at, fixture.row_at + 3), d.related[0].span);
                try std.testing.expectEqual(spanAt(fixture.match_at, fixture.match_at + 5), d.related[1].span);
                try std.testing.expectEqual(@as(usize, 1), d.suggestions.len);
                try std.testing.expectEqual(
                    spanAt(fixture.closing_tag_at - 2, fixture.closing_tag_at - 2),
                    d.suggestions[0].span,
                );
                try std.testing.expectEqualStrings(fixture.insertion_text, d.suggestions[0].replacement);
            },
            .eof => {
                try std.testing.expectEqualStrings("D3.missing-end", d.code);
                try std.testing.expectEqual(spanAt(eof_source.len, eof_source.len), d.span);
                try std.testing.expectEqual(@as(usize, 1), d.related.len);
                try std.testing.expectEqual(spanAt(0, 8), d.related[0].span);
                try std.testing.expectEqual(@as(usize, 1), d.suggestions.len);
                try std.testing.expectEqual(spanAt(eof_source.len, eof_source.len), d.suggestions[0].span);
                try std.testing.expectEqualStrings("\nend\n", d.suggestions[0].replacement);
            },
            .lexical => {
                try std.testing.expectEqualStrings("D3.syntax", d.code);
                try std.testing.expectEqual(@as(usize, 0), d.related.len);
            },
        }
        self.verified = true;
        if (self.fail_report) |err| return err;
    }

    pub fn publish(self: *Spy, tree: *const blocks.Tree) !void {
        self.publishes += 1;
        try tree.requireClean();
        self.artifact = "published";
    }
};

fn expectRecovered(alloc: std.mem.Allocator, source: []const u8, spy: *Spy) !void {
    if (gate.run(alloc, source, spy)) |_| {
        return error.UnexpectedSuccess;
    } else |err| {
        if (err != error.RecoveredSyntax) return err;
    }
}

fn runBoth(alloc: std.mem.Allocator) !void {
    var ok = Spy{};
    gate.run(alloc, fixture.valid_source, &ok) catch |err| {
        try ok.expectUntouched();
        return err;
    };
    try std.testing.expectEqual(@as(usize, 1), ok.publishes);
    try std.testing.expectEqualStrings("published", ok.artifact);
    try std.testing.expectEqual(@as(usize, 0), ok.reports);

    var bad = Spy{ .expected = .broken };
    expectRecovered(alloc, fixture.broken_source, &bad) catch |err| {
        try bad.expectUntouched();
        return err;
    };
    try std.testing.expect(bad.verified);
    try std.testing.expectEqual(@as(usize, 1), bad.reports);
    try std.testing.expectEqual(@as(usize, 0), bad.publishes);
    try std.testing.expectEqualStrings("sentinel", bad.artifact);
}

test "gate publishes valid and reports recovery without publishing" {
    try runBoth(std.testing.allocator);
}

test "gate allocation failures" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, runBoth, .{});
}

test "gate rejects lexical error with generic syntax diagnostic" {
    var spy = Spy{ .expected = .lexical };
    try std.testing.expectError(error.RecoveredSyntax, gate.run(std.testing.allocator, "\"unterminated", &spy));
    try std.testing.expect(spy.verified);
    try std.testing.expectEqual(@as(usize, 1), spy.reports);
    try std.testing.expectEqual(@as(usize, 0), spy.publishes);
    try std.testing.expectEqualStrings("sentinel", spy.artifact);
}

test "gate propagates report failure without publishing" {
    var spy = Spy{ .expected = .broken, .fail_report = error.SinkClosed };
    try std.testing.expectError(
        error.SinkClosed,
        gate.run(std.testing.allocator, fixture.broken_source, &spy),
    );
    try std.testing.expect(spy.verified);
    try std.testing.expectEqual(@as(usize, 1), spy.reports);
    try std.testing.expectEqual(@as(usize, 0), spy.publishes);
    try std.testing.expectEqualStrings("sentinel", spy.artifact);
}

test "gate reports EOF missing end with one related opener" {
    var spy = Spy{ .expected = .eof };
    try std.testing.expectError(error.RecoveredSyntax, gate.run(std.testing.allocator, eof_source, &spy));
    try std.testing.expect(spy.verified);
    try std.testing.expectEqual(@as(usize, 1), spy.reports);
    try std.testing.expectEqual(@as(usize, 0), spy.publishes);
    try std.testing.expectEqualStrings("sentinel", spy.artifact);
}
