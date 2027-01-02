const std = @import("std");
const checker = @import("checker.zig");
const parser = @import("parser.zig");
const types = @import("types.zig");
const diagnostic = @import("diagnostic.zig");

const source = "function f()  const a: Text = \"a\" const b: Number = 1 const c: Number = \"bad\" const d = true return a end";
const paired_source = "function may_fail() -> Number, Error?  return 1, none end\nfunction f()  const v: Number, err: Error? = may_fail() return v end";

fn hitsEqual(a: []const checker.Hit, b: []const checker.Hit) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (x.span.start != y.span.start or x.span.end != y.span.end) return false;
        if (x.def_span.start != y.def_span.start or x.def_span.end != y.def_span.end) return false;
        if (!std.mem.eql(u8, x.def_path, y.def_path)) return false;
        if (!std.mem.eql(u8, x.label, y.label)) return false;
    }
    return true;
}

fn expectEventSlices(events: []const checker.Event, src: []const u8) !void {
    try std.testing.expectEqualStrings("\"a\"", events[0].span.slice(src));
    try std.testing.expectEqualStrings("1", events[1].span.slice(src));
    try std.testing.expectEqualStrings("\"bad\"", events[2].span.slice(src));
    try std.testing.expectEqualStrings("true", events[3].span.slice(src));
}

test "checker trace records literal binding observations and preserves hits off and on" {
    const alloc = std.testing.allocator;
    var diags = diagnostic.Bag{};
    defer diags.deinit(alloc);
    var parsed = try parser.parse(alloc, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(!diags.hasErrors());

    const units = &[_]checker.SourceUnit{.{
        .path = "trace.vex",
        .source = source,
        .program = parsed.program,
        .is_entry = true,
    }};

    var info_off = try checker.analyze(alloc, units);
    defer info_off.deinit();

    var storage: [8]checker.Event = undefined;
    var trace = checker.Trace{ .storage = &storage };
    var info_on = try checker.analyzeTraced(alloc, units, &trace);
    defer info_on.deinit();

    try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));

    const expected = [_]checker.Event{
        .{ .span = .{ .start = 30, .end = 33 }, .expected = types.ty_text, .actual = types.ty_text, .slot = .first },
        .{ .span = .{ .start = 52, .end = 53 }, .expected = types.ty_number, .actual = types.ty_number, .slot = .first },
        .{ .span = .{ .start = 72, .end = 77 }, .expected = types.ty_number, .actual = types.ty_text, .slot = .first },
        .{ .span = .{ .start = 88, .end = 92 }, .expected = null, .actual = types.ty_bool, .slot = .first },
    };
    try expectEventSlices(&expected, source);

    try std.testing.expect(!trace.overflow);
    try std.testing.expectEqual(@as(usize, 4), trace.len);
    try trace.verify(&expected);

    var found_hit = false;
    for (info_on.hits) |hit| {
        if (std.mem.eql(u8, hit.span.slice(source), "a") and std.mem.eql(u8, hit.def_span.slice(source), "a")) {
            found_hit = true;
        }
    }
    try std.testing.expect(found_hit);
}

test "checker trace detects corrupted truncated and overflowed observations" {
    const alloc = std.testing.allocator;
    var diags = diagnostic.Bag{};
    defer diags.deinit(alloc);
    var parsed = try parser.parse(alloc, source, &diags);
    defer parsed.deinit();

    const units = &[_]checker.SourceUnit{.{
        .path = "trace.vex",
        .source = source,
        .program = parsed.program,
        .is_entry = true,
    }};

    var storage: [8]checker.Event = undefined;
    var trace = checker.Trace{ .storage = &storage };
    var info = try checker.analyzeTraced(alloc, units, &trace);
    defer info.deinit();
    try std.testing.expect(!trace.overflow);

    const expected = [_]checker.Event{
        .{ .span = .{ .start = 30, .end = 33 }, .expected = types.ty_text, .actual = types.ty_text, .slot = .first },
        .{ .span = .{ .start = 52, .end = 53 }, .expected = types.ty_number, .actual = types.ty_number, .slot = .first },
        .{ .span = .{ .start = 72, .end = 77 }, .expected = types.ty_number, .actual = types.ty_text, .slot = .first },
        .{ .span = .{ .start = 88, .end = 92 }, .expected = null, .actual = types.ty_bool, .slot = .first },
    };
    try trace.verify(&expected);

    var bad_span = expected;
    bad_span[0].span.end += 1;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_span));

    var bad_actual = expected;
    bad_actual[1].actual = types.ty_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_actual));

    var bad_expected = expected;
    bad_expected[2].expected = types.ty_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_expected));

    var bad_null = expected;
    bad_null[3].expected = types.ty_bool;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_null));

    try std.testing.expectError(error.ObservationMismatch, trace.verify(expected[0..3]));

    const extra = [_]checker.Event{
        expected[0], expected[1], expected[2], expected[3], expected[3],
    };
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&extra));

    var zero_storage: [0]checker.Event = .{};
    var overflow_trace = checker.Trace{ .storage = &zero_storage };
    var overflow_info = try checker.analyzeTraced(alloc, units, &overflow_trace);
    defer overflow_info.deinit();
    try std.testing.expect(overflow_trace.overflow);
    try std.testing.expectEqual(@as(usize, 0), overflow_trace.len);
    try std.testing.expectError(error.ObservationMismatch, overflow_trace.verify(&expected));
}

test "checker trace pairs both binding slots with shared RHS span and slot mutation" {
    const alloc = std.testing.allocator;
    var diags = diagnostic.Bag{};
    defer diags.deinit(alloc);
    var parsed = try parser.parse(alloc, paired_source, &diags);
    defer parsed.deinit();
    try std.testing.expect(!diags.hasErrors());

    const units = &[_]checker.SourceUnit{.{
        .path = "pair.vex",
        .source = paired_source,
        .program = parsed.program,
        .is_entry = true,
    }};

    var info_off = try checker.analyze(alloc, units);
    defer info_off.deinit();

    var storage: [4]checker.Event = undefined;
    var trace = checker.Trace{ .storage = &storage };
    var info_on = try checker.analyzeTraced(alloc, units, &trace);
    defer info_on.deinit();

    try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));
    try std.testing.expect(!trace.overflow);
    try std.testing.expectEqual(@as(usize, 2), trace.len);

    const first_slot = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .slot = .first };
    const second_slot = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .slot = .second };
    try std.testing.expect(std.meta.eql(trace.storage[0].slot, first_slot.slot));
    try std.testing.expect(std.meta.eql(trace.storage[1].slot, second_slot.slot));

    try std.testing.expectEqual(@as(u32, 103), trace.storage[0].span.start);
    try std.testing.expectEqual(@as(u32, 113), trace.storage[0].span.end);
    try std.testing.expectEqual(trace.storage[0].span.start, trace.storage[1].span.start);
    try std.testing.expectEqual(trace.storage[0].span.end, trace.storage[1].span.end);
    try std.testing.expectEqualStrings("may_fail()", trace.storage[0].span.slice(paired_source));
    try std.testing.expectEqualStrings("may_fail()", trace.storage[1].span.slice(paired_source));

    try std.testing.expectEqual(types.ty_number, trace.storage[0].expected.?);
    try std.testing.expectEqual(types.ty_number, trace.storage[0].actual);

    const err_opt = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_error);
    try std.testing.expectEqual(err_opt, trace.storage[1].expected.?);
    const second_type = info_on.type_table.get(trace.storage[1].expected.?);
    try std.testing.expect(second_type == .optional);
    try std.testing.expectEqual(types.ty_error, second_type.optional);

    try std.testing.expectEqual(types.ty_invalid, trace.storage[1].actual);

    var baseline = [_]checker.Event{
        .{ .span = .{ .start = 103, .end = 113 }, .expected = types.ty_number, .actual = types.ty_number, .slot = .first },
        .{ .span = .{ .start = 103, .end = 113 }, .expected = err_opt, .actual = types.ty_invalid, .slot = .second, .second_result = .error_optional },
    };
    const pair_shape = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .second_result = .error_optional };
    try std.testing.expect(std.meta.eql(trace.storage[1].second_result, pair_shape.second_result));
    try trace.verify(&baseline);

    var swapped_second = baseline;
    swapped_second[1].slot = .first;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&swapped_second));

    var swapped_first = baseline;
    swapped_first[0].slot = .second;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&swapped_first));

    var bad_expected = baseline;
    bad_expected[1].expected = types.ty_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_expected));

    var bad_span = baseline;
    bad_span[1].span.end -= 1;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_span));

    var bad_second_actual = baseline;
    bad_second_actual[1].actual = err_opt;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&bad_second_actual));

    var absent_shape = baseline;
    absent_shape[1].second_result = .absent;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&absent_shape));

    var unknown_shape = baseline;
    unknown_shape[1].second_result = .unknown;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&unknown_shape));

    var found_v_hit = false;
    for (info_on.hits) |hit| {
        if (hit.span.start == 121 and hit.span.end == 122 and
            hit.def_span.start == 78 and hit.def_span.end == 79 and
            std.mem.eql(u8, hit.span.slice(paired_source), "v") and
            std.mem.eql(u8, hit.def_span.slice(paired_source), "v")) found_v_hit = true;
    }
    try std.testing.expect(found_v_hit);

    var short_storage: [1]checker.Event = undefined;
    var short_trace = checker.Trace{ .storage = &short_storage };
    var short_info = try checker.analyzeTraced(alloc, units, &short_trace);
    defer short_info.deinit();
    try std.testing.expect(short_trace.overflow);
    try std.testing.expectEqual(@as(usize, 1), short_trace.len);
    try std.testing.expectError(error.ObservationMismatch, short_trace.verify(&baseline));
}

const single_source = "function plain() -> Number  return 1 end\nfunction f()  const v: Number, err: Error? = plain() return v end";
const error_only_source = "function only_err() -> Error?  return none end\nfunction f()  const v: Error, err: Error? = only_err() return v end";
const unresolved_source = "function f()  const v: Number, err: Error? = missing() return v end";

test "checker trace classifies paired second_result by call shape" {
    const alloc = std.testing.allocator;

    {
        var diags = diagnostic.Bag{};
        defer diags.deinit(alloc);
        var parsed = try parser.parse(alloc, single_source, &diags);
        defer parsed.deinit();
        try std.testing.expect(!diags.hasErrors());
        const units = &[_]checker.SourceUnit{.{
            .path = "single.vex",
            .source = single_source,
            .program = parsed.program,
            .is_entry = true,
        }};
        var info_off = try checker.analyze(alloc, units);
        defer info_off.deinit();
        var storage: [4]checker.Event = undefined;
        var trace = checker.Trace{ .storage = &storage };
        var info_on = try checker.analyzeTraced(alloc, units, &trace);
        defer info_on.deinit();
        try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));
        try std.testing.expect(!trace.overflow);
        try std.testing.expectEqual(@as(usize, 2), trace.len);
        try std.testing.expectEqualStrings("plain()", trace.storage[1].span.slice(single_source));
        try std.testing.expectEqual(@as(u32, 86), trace.storage[1].span.start);
        try std.testing.expectEqual(@as(u32, 93), trace.storage[1].span.end);
        try std.testing.expectEqual(types.ty_invalid, trace.storage[1].actual);
        const err_opt = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_error);
        try std.testing.expectEqual(err_opt, trace.storage[1].expected.?);
        const absent_shape = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .second_result = .absent };
        try std.testing.expect(std.meta.eql(trace.storage[1].second_result, absent_shape.second_result));
        var baseline = [_]checker.Event{
            .{ .span = .{ .start = 86, .end = 93 }, .expected = types.ty_number, .actual = types.ty_number, .slot = .first },
            .{ .span = .{ .start = 86, .end = 93 }, .expected = err_opt, .actual = types.ty_invalid, .slot = .second, .second_result = .absent },
        };
        try trace.verify(&baseline);
        var corrupt_shape = baseline;
        corrupt_shape[1].second_result = .error_optional;
        try std.testing.expectError(error.ObservationMismatch, trace.verify(&corrupt_shape));
        var found_v = false;
        for (info_on.hits) |hit| {
            if (hit.span.start == 101 and hit.span.end == 102 and
                hit.def_span.start == 61 and hit.def_span.end == 62 and
                std.mem.eql(u8, hit.span.slice(single_source), "v") and
                std.mem.eql(u8, hit.def_span.slice(single_source), "v")) found_v = true;
        }
        try std.testing.expect(found_v);
    }

    {
        var diags = diagnostic.Bag{};
        defer diags.deinit(alloc);
        var parsed = try parser.parse(alloc, error_only_source, &diags);
        defer parsed.deinit();
        try std.testing.expect(!diags.hasErrors());
        const units = &[_]checker.SourceUnit{.{
            .path = "error_only.vex",
            .source = error_only_source,
            .program = parsed.program,
            .is_entry = true,
        }};
        var info_off = try checker.analyze(alloc, units);
        defer info_off.deinit();
        var storage: [4]checker.Event = undefined;
        var trace = checker.Trace{ .storage = &storage };
        var info_on = try checker.analyzeTraced(alloc, units, &trace);
        defer info_on.deinit();
        try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));
        try std.testing.expect(!trace.overflow);
        try std.testing.expectEqual(@as(usize, 2), trace.len);
        try std.testing.expectEqualStrings("only_err()", trace.storage[1].span.slice(error_only_source));
        try std.testing.expectEqual(@as(u32, 91), trace.storage[1].span.start);
        try std.testing.expectEqual(@as(u32, 101), trace.storage[1].span.end);
        try std.testing.expectEqual(types.ty_invalid, trace.storage[1].actual);
        const err_opt = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_error);
        try std.testing.expectEqual(err_opt, trace.storage[1].expected.?);
        const absent_shape = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .second_result = .absent };
        try std.testing.expect(std.meta.eql(trace.storage[1].second_result, absent_shape.second_result));
        const baseline = [_]checker.Event{
            .{ .span = .{ .start = 91, .end = 101 }, .expected = types.ty_error, .actual = types.ty_error, .slot = .first },
            .{ .span = .{ .start = 91, .end = 101 }, .expected = err_opt, .actual = types.ty_invalid, .slot = .second, .second_result = .absent },
        };
        try trace.verify(&baseline);
    }

    {
        var diags = diagnostic.Bag{};
        defer diags.deinit(alloc);
        var parsed = try parser.parse(alloc, unresolved_source, &diags);
        defer parsed.deinit();
        try std.testing.expect(!diags.hasErrors());
        const units = &[_]checker.SourceUnit{.{
            .path = "unresolved.vex",
            .source = unresolved_source,
            .program = parsed.program,
            .is_entry = true,
        }};
        var info_off = try checker.analyze(alloc, units);
        defer info_off.deinit();
        var storage: [4]checker.Event = undefined;
        var trace = checker.Trace{ .storage = &storage };
        var info_on = try checker.analyzeTraced(alloc, units, &trace);
        defer info_on.deinit();
        try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));
        try std.testing.expect(!trace.overflow);
        try std.testing.expectEqual(@as(usize, 2), trace.len);
        try std.testing.expectEqualStrings("missing()", trace.storage[1].span.slice(unresolved_source));
        try std.testing.expectEqual(@as(u32, 45), trace.storage[1].span.start);
        try std.testing.expectEqual(@as(u32, 54), trace.storage[1].span.end);
        try std.testing.expectEqual(types.ty_invalid, trace.storage[1].actual);
        try std.testing.expectEqual(types.ty_invalid, trace.storage[0].actual);
        const err_opt = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_error);
        try std.testing.expectEqual(err_opt, trace.storage[1].expected.?);
        const unknown_shape = checker.Event{ .span = .empty, .expected = null, .actual = types.ty_number, .second_result = .unknown };
        try std.testing.expect(std.meta.eql(trace.storage[1].second_result, unknown_shape.second_result));
        const baseline = [_]checker.Event{
            .{ .span = .{ .start = 45, .end = 54 }, .expected = types.ty_number, .actual = types.ty_invalid, .slot = .first },
            .{ .span = .{ .start = 45, .end = 54 }, .expected = err_opt, .actual = types.ty_invalid, .slot = .second, .second_result = .unknown },
        };
        try trace.verify(&baseline);
    }
}

const optional_source = "function f()  const a: Text? = none const b: Text? = \"B\" const c: Bool? = false const d: Bool? = none const e: Text? = 1 const g = none return a end";

test "checker trace records current optional binding evidence" {
    const alloc = std.testing.allocator;
    var diags = diagnostic.Bag{};
    defer diags.deinit(alloc);
    var parsed = try parser.parse(alloc, optional_source, &diags);
    defer parsed.deinit();
    try std.testing.expect(!diags.hasErrors());

    const units = &[_]checker.SourceUnit{.{
        .path = "optional.vex",
        .source = optional_source,
        .program = parsed.program,
        .is_entry = true,
    }};

    var info_off = try checker.analyze(alloc, units);
    defer info_off.deinit();

    var storage: [8]checker.Event = undefined;
    var trace = checker.Trace{ .storage = &storage };
    var info_on = try checker.analyzeTraced(alloc, units, &trace);
    defer info_on.deinit();

    try std.testing.expect(hitsEqual(info_off.hits, info_on.hits));
    try std.testing.expect(!trace.overflow);
    try std.testing.expectEqual(@as(usize, 6), trace.len);

    const opt_text = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_text);
    const opt_bool = try info_on.type_table.makeOptional(info_on.arena.allocator(), types.ty_bool);
    const opt_text_type = info_on.type_table.get(opt_text);
    const opt_bool_type = info_on.type_table.get(opt_bool);
    try std.testing.expect(opt_text_type == .optional);
    try std.testing.expectEqual(types.ty_text, opt_text_type.optional);
    try std.testing.expect(opt_bool_type == .optional);
    try std.testing.expectEqual(types.ty_bool, opt_bool_type.optional);

    const expected = [_]checker.Event{
        .{ .span = .{ .start = 31, .end = 35 }, .expected = opt_text, .actual = types.ty_none_lit, .slot = .first },
        .{ .span = .{ .start = 53, .end = 56 }, .expected = opt_text, .actual = types.ty_text, .slot = .first },
        .{ .span = .{ .start = 74, .end = 79 }, .expected = opt_bool, .actual = types.ty_bool, .slot = .first },
        .{ .span = .{ .start = 97, .end = 101 }, .expected = opt_bool, .actual = types.ty_none_lit, .slot = .first },
        .{ .span = .{ .start = 119, .end = 120 }, .expected = opt_text, .actual = types.ty_number, .slot = .first },
        .{ .span = .{ .start = 131, .end = 135 }, .expected = null, .actual = types.ty_none_lit, .slot = .first },
    };
    try trace.verify(&expected);

    const expected_slices = [_][]const u8{ "none", "\"B\"", "false", "none", "1", "none" };
    for (expected, expected_slices) |event, slice| {
        try std.testing.expectEqualStrings(slice, event.span.slice(optional_source));
    }
    for (trace.storage[0..trace.len], expected_slices) |event, slice| {
        try std.testing.expectEqualStrings(slice, event.span.slice(optional_source));
    }

    var unwrapped_expected = expected;
    unwrapped_expected[0].expected = types.ty_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&unwrapped_expected));

    var lifted_actual = expected;
    lifted_actual[1].actual = opt_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&lifted_actual));

    var false_as_none = expected;
    false_as_none[2].actual = types.ty_none_lit;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&false_as_none));

    var none_as_false = expected;
    none_as_false[3].actual = types.ty_bool;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&none_as_false));

    var swapped_optional = expected;
    swapped_optional[2].expected = opt_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&swapped_optional));

    var accepted_incompatible = expected;
    accepted_incompatible[4].actual = types.ty_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&accepted_incompatible));

    var typed_untyped_none = expected;
    typed_untyped_none[5].expected = opt_text;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&typed_untyped_none));

    var shifted_optional_span = expected;
    shifted_optional_span[2].span.end += 1;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&shifted_optional_span));

    var wrong_none_start = expected;
    wrong_none_start[0].span.start -= 1;
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&wrong_none_start));

    try std.testing.expectError(error.ObservationMismatch, trace.verify(expected[0..5]));

    const extra = [_]checker.Event{
        expected[0], expected[1], expected[2], expected[3], expected[4], expected[5], expected[5],
    };
    try std.testing.expectError(error.ObservationMismatch, trace.verify(&extra));

    var short_storage: [2]checker.Event = undefined;
    var short_trace = checker.Trace{ .storage = &short_storage };
    var short_info = try checker.analyzeTraced(alloc, units, &short_trace);
    defer short_info.deinit();
    try std.testing.expect(short_trace.overflow);
    try std.testing.expectEqual(@as(usize, 2), short_trace.len);
    try std.testing.expectError(error.ObservationMismatch, short_trace.verify(&expected));
}
