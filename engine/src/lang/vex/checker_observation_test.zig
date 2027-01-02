const std = @import("std");
const obs = @import("checker_observation.zig");

fn expectBinding(inferred: obs.Type, issue: obs.Issue, b: obs.Binding) !void {
    const fact = obs.binding(b);
    try std.testing.expectEqual(inferred, fact.inferred);
    try std.testing.expectEqual(issue, fact.issue);
}

test "D1 hand-labelled optional value bindings" {
    try expectBinding(.text, .ok, .{ .input = .text });
    try expectBinding(.boolean, .ok, .{ .input = .boolean });
    try expectBinding(.optional_text, .ok, .{ .input = .text, .destination = .optional_text });
    try expectBinding(.optional_text, .ok, .{ .input = .optional_text, .destination = .optional_text });
    try expectBinding(.optional_text, .mismatch, .{ .input = .optional_text, .destination = .text });
    try expectBinding(.optional_boolean, .ok, .{ .input = .boolean, .destination = .optional_boolean });
    try expectBinding(.optional_boolean, .ok, .{ .input = .none, .destination = .optional_boolean });
    try expectBinding(.none, .mismatch, .{ .input = .none, .destination = .text });
    try expectBinding(.unknown, .missing_context, .{ .input = .none });
    try expectBinding(.unknown, .missing_context, .{ .input = .unknown });
    try expectBinding(.optional_text, .ok, .{ .input = .unknown, .destination = .optional_text });
    try expectBinding(.void, .mismatch, .{ .input = .void, .destination = .optional_text });
    try expectBinding(.text, .mismatch, .{ .input = .text, .destination = .optional_boolean });
}

test "D1 hand-labelled some optional bindings" {
    try expectBinding(.optional_text, .ok, .{ .expr = .some, .input = .text });
    try expectBinding(.optional_text, .ok, .{ .expr = .some, .input = .text, .destination = .optional_text });
    try expectBinding(.optional_text, .mismatch, .{ .expr = .some, .input = .text, .destination = .text });
    try expectBinding(.optional_text, .mismatch, .{ .expr = .some, .input = .text, .destination = .optional_boolean });
    try expectBinding(.optional_boolean, .ok, .{ .expr = .some, .input = .boolean });
    try expectBinding(.optional_text, .nested_optional, .{ .expr = .some, .input = .optional_text });
    try expectBinding(.optional_boolean, .nested_optional, .{ .expr = .some, .input = .optional_boolean });
    try expectBinding(.none, .nested_optional, .{ .expr = .some, .input = .none, .destination = .optional_text });
    try expectBinding(.unknown, .missing_context, .{ .expr = .some, .input = .unknown });
    try expectBinding(.optional_text, .ok, .{ .expr = .some, .input = .unknown, .destination = .optional_text });
    try expectBinding(.void, .mismatch, .{ .expr = .some, .input = .void });
    try expectBinding(.phase, .mismatch, .{ .expr = .some, .input = .phase });
}

test "D1 hand-labelled enum case bindings" {
    try expectBinding(.unknown, .missing_context, .{ .expr = .enum_case, .input = .phase });
    try expectBinding(.phase, .ok, .{ .expr = .enum_case, .input = .phase, .destination = .phase });
    try expectBinding(.phase, .mismatch, .{ .expr = .enum_case, .input = .phase, .destination = .text });
}

test "D2 ordinary call fallibility and discard twins" {
    try std.testing.expectEqual(obs.Issue.ok, obs.statement(.{}));
    try std.testing.expectEqual(obs.Issue.unused_value, obs.statement(.{ .result = .text }));
    try std.testing.expectEqual(obs.Issue.ok, obs.statement(.{ .result = .text, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.missing_try, obs.statement(.{ .fallible = true }));
    try std.testing.expectEqual(obs.Issue.missing_try, obs.statement(.{ .fallible = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.ok, obs.statement(.{ .fallible = true, .accepts_failure = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.unused_value, obs.statement(.{ .fallible = true, .accepts_failure = true, .result = .text }));
    try std.testing.expectEqual(obs.Issue.ok, obs.statement(.{ .fallible = true, .propagated = true, .accepts_failure = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.nonfallible, obs.statement(.{ .fallible = true, .propagated = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.nonfallible, obs.statement(.{ .propagated = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.sync_await, obs.statement(.{ .awaited = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.ok, obs.statement(.{ .is_async = true, .awaited = true, .discarded = true }));
    try std.testing.expectEqual(obs.Issue.missing_try, obs.statement(.{ .is_async = true, .awaited = true, .fallible = true }));
}

test "D2 return hand-labelled twins" {
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(null, .void));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.void, .void));
    try std.testing.expectEqual(obs.Issue.void_return, obs.checkReturn(null, .text));
    try std.testing.expectEqual(obs.Issue.void_return, obs.checkReturn(.void, .text));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.text, .void));
    try std.testing.expectEqual(obs.Issue.missing_context, obs.checkReturn(.unknown, .text));
    try std.testing.expectEqual(obs.Issue.missing_context, obs.checkReturn(.text, .unknown));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.text, .text));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.text, .boolean));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.text, .optional_text));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.text, .none));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.optional_text, .text));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.optional_text, .optional_text));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.optional_text, .none));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.optional_boolean, .boolean));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.optional_boolean, .text));
    try std.testing.expectEqual(obs.Issue.ok, obs.checkReturn(.phase, .phase));
    try std.testing.expectEqual(obs.Issue.mismatch, obs.checkReturn(.phase, .text));
}

fn oracleMissing(domain: u8, arms: []const obs.Arm, covered: []bool) !u64 {
    for (arms) |arm| {
        for (arm.alternatives) |index| {
            if (index >= domain) return error.InvalidCase;
            if (!arm.guarded) covered[@intCast(index)] = true;
        }
    }
    var mask: u64 = 0;
    var i: usize = 0;
    while (i < @as(usize, domain)) : (i += 1) {
        if (!covered[i]) mask |= @as(u64, 1) << @intCast(i);
    }
    return mask;
}

test "missing exhaustive small-domain oracle with guards" {
    const domain: u8 = 4;
    const domain_len: usize = domain;
    const total: u16 = 1 << 4;
    var solid_bits: u16 = 0;
    while (solid_bits < total) : (solid_bits += 1) {
        var guard_bits: u16 = 0;
        while (guard_bits < total) : (guard_bits += 1) {
            var solid_indices: [4]u8 = undefined;
            var solid_len: usize = 0;
            var guard_indices: [4]u8 = undefined;
            var guard_len: usize = 0;
            var i: usize = 0;
            while (i < domain_len) : (i += 1) {
                const bit: u16 = @as(u16, 1) << @intCast(i);
                if ((solid_bits & bit) != 0) {
                    solid_indices[solid_len] = @intCast(i);
                    solid_len += 1;
                }
                if ((guard_bits & bit) != 0) {
                    guard_indices[guard_len] = @intCast(i);
                    guard_len += 1;
                }
            }
            var arms_buf: [2]obs.Arm = undefined;
            var arm_count: usize = 0;
            if (solid_len != 0) {
                arms_buf[arm_count] = .{ .alternatives = solid_indices[0..solid_len] };
                arm_count += 1;
            }
            if (guard_len != 0) {
                arms_buf[arm_count] = .{ .alternatives = guard_indices[0..guard_len], .guarded = true };
                arm_count += 1;
            }
            const arms = arms_buf[0..arm_count];
            var covered: [64]bool = @splat(false);
            const expected = try oracleMissing(domain, arms, &covered);
            const actual = try obs.missing(domain, arms);
            try std.testing.expectEqual(expected, actual);
        }
    }
}

test "missing rejects invalid domain and case" {
    const empty = [_]obs.Arm{};
    try std.testing.expectError(error.InvalidDomain, obs.missing(0, &empty));
    try std.testing.expectError(error.InvalidDomain, obs.missing(65, &empty));
    try std.testing.expectEqual(@as(u64, 1), try obs.missing(1, &empty));
    const invalid = [_]obs.Arm{.{ .alternatives = &.{ 0, 2 } }};
    try std.testing.expectError(error.InvalidCase, obs.missing(2, &invalid));
    try std.testing.expectEqual(@as(u64, 2), try obs.missing(3, &invalid));
    const guarded_invalid = [_]obs.Arm{.{ .alternatives = &.{3}, .guarded = true }};
    try std.testing.expectError(error.InvalidCase, obs.missing(3, &guarded_invalid));
}

test "missing domain 64 masks high bit and guards" {
    const empty = [_]obs.Arm{};
    try std.testing.expectEqual(std.math.maxInt(u64), try obs.missing(64, &empty));

    var all: [64]u8 = undefined;
    var i: usize = 0;
    while (i < 64) : (i += 1) all[i] = @intCast(i);
    const full = [_]obs.Arm{.{ .alternatives = all[0..] }};
    try std.testing.expectEqual(@as(u64, 0), try obs.missing(64, &full));

    const edges = [_]obs.Arm{.{ .alternatives = &.{ 0, 63 } }};
    const expected_edges = std.math.maxInt(u64) ^ (@as(u64, 1) | (@as(u64, 1) << 63));
    try std.testing.expectEqual(expected_edges, try obs.missing(64, &edges));

    const guarded_last = [_]obs.Arm{.{ .alternatives = &.{63}, .guarded = true }};
    try std.testing.expectEqual(std.math.maxInt(u64), try obs.missing(64, &guarded_last));
}
