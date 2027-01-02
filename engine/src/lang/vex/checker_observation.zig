const std = @import("std");

pub const Type = enum { unknown, none, text, boolean, phase, optional_text, optional_boolean, void };

pub const Expr = enum { value, some, enum_case };

pub const Binding = struct {
    expr: Expr = .value,
    input: Type,
    destination: Type = .unknown,
};

pub const Call = struct {
    is_async: bool = false,
    awaited: bool = false,
    fallible: bool = false,
    propagated: bool = false,
    accepts_failure: bool = false,
    result: Type = .void,
    discarded: bool = false,
};

pub const Issue = enum {
    ok,
    missing_context,
    nested_optional,
    mismatch,
    sync_await,
    missing_try,
    nonfallible,
    unused_value,
    void_return,
};

pub const Fact = struct {
    inferred: Type,
    issue: Issue,
};

fn isOptional(t: Type) bool {
    return t == .optional_text or t == .optional_boolean;
}

fn lift(t: Type) ?Type {
    return switch (t) {
        .text => .optional_text,
        .boolean => .optional_boolean,
        else => null,
    };
}

fn accepts(destination: Type, actual: Type) bool {
    if (destination == actual) return true;
    return switch (destination) {
        .optional_text => actual == .none or actual == .text or actual == .optional_text,
        .optional_boolean => actual == .none or actual == .boolean or actual == .optional_boolean,
        else => false,
    };
}

pub fn binding(b: Binding) Fact {
    return switch (b.expr) {
        .value => bindValue(b),
        .some => bindSome(b),
        .enum_case => bindEnumCase(b),
    };
}

fn bindValue(b: Binding) Fact {
    if (b.input == .unknown) {
        if (b.destination == .unknown) return .{ .inferred = .unknown, .issue = .missing_context };
        return .{ .inferred = b.destination, .issue = .ok };
    }
    if (b.input == .none) {
        if (b.destination == .unknown) return .{ .inferred = .unknown, .issue = .missing_context };
        if (isOptional(b.destination)) return .{ .inferred = b.destination, .issue = .ok };
        return .{ .inferred = .none, .issue = .mismatch };
    }
    if (b.input == .void) return .{ .inferred = .void, .issue = .mismatch };
    if (b.destination == .unknown) return .{ .inferred = b.input, .issue = .ok };
    if (accepts(b.destination, b.input)) return .{ .inferred = b.destination, .issue = .ok };
    return .{ .inferred = b.input, .issue = .mismatch };
}

fn bindSome(b: Binding) Fact {
    if (b.input == .none or isOptional(b.input)) return .{ .inferred = b.input, .issue = .nested_optional };
    if (b.input == .void) return .{ .inferred = .void, .issue = .mismatch };
    if (b.input == .unknown) {
        if (b.destination == .unknown) return .{ .inferred = .unknown, .issue = .missing_context };
        return .{ .inferred = b.destination, .issue = .ok };
    }
    const constructed = lift(b.input) orelse return .{ .inferred = b.input, .issue = .mismatch };
    if (b.destination == .unknown) return .{ .inferred = constructed, .issue = .ok };
    if (b.destination == constructed) return .{ .inferred = constructed, .issue = .ok };
    return .{ .inferred = constructed, .issue = .mismatch };
}

fn bindEnumCase(b: Binding) Fact {
    if (b.destination == .unknown) return .{ .inferred = .unknown, .issue = .missing_context };
    if (b.destination == .phase) return .{ .inferred = .phase, .issue = .ok };
    return .{ .inferred = .phase, .issue = .mismatch };
}

pub fn statement(c: Call) Issue {
    if (c.awaited and !c.is_async) return .sync_await;
    if (c.propagated and !c.fallible) return .nonfallible;
    if (c.fallible) {
        if (c.propagated) {
            if (!c.accepts_failure) return .nonfallible;
        } else if (!c.accepts_failure) {
            return .missing_try;
        }
    }
    if (!c.discarded and c.result != .void) return .unused_value;
    return .ok;
}

pub fn checkReturn(declared: ?Type, actual: Type) Issue {
    const expected = declared orelse .void;
    if (expected == .unknown or actual == .unknown) return .missing_context;
    if (expected == .void) return if (actual == .void) .ok else .void_return;
    if (actual == .void) return .mismatch;
    if (expected == actual) return .ok;
    if (accepts(expected, actual)) return .ok;
    return .mismatch;
}

pub const Arm = struct {
    alternatives: []const u8,
    guarded: bool = false,
};

pub fn missing(domain: u8, arms: []const Arm) error{ InvalidDomain, InvalidCase }!u64 {
    if (domain == 0 or domain > 64) return error.InvalidDomain;
    var covered: u64 = 0;
    for (arms) |arm| {
        for (arm.alternatives) |index| {
            if (index >= domain) return error.InvalidCase;
            if (!arm.guarded) covered |= @as(u64, 1) << @intCast(index);
        }
    }
    const mask: u64 = if (domain == 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(domain)) - 1;
    return mask & ~covered;
}
