const std = @import("std");
const types = @import("types.zig");
const diagnostic = @import("diagnostic.zig");

pub const Slot = enum { first, second };

pub const SecondResult = enum { unknown, absent, error_optional };

pub const Event = struct {
    span: diagnostic.Span,
    slot: Slot = .first,
    second_result: SecondResult = .unknown,
    expected: ?types.TypeId,
    actual: types.TypeId,
};

pub const Trace = struct {
    storage: []Event,
    len: usize = 0,
    overflow: bool = false,

    pub fn record(self: *Trace, event: Event) void {
        if (self.len == self.storage.len) {
            self.overflow = true;
            return;
        }
        self.storage[self.len] = event;
        self.len += 1;
    }

    pub fn verify(self: *const Trace, expected: []const Event) !void {
        if (self.overflow) return error.ObservationMismatch;
        if (self.len != expected.len or self.len > self.storage.len) return error.ObservationMismatch;
        for (self.storage[0..self.len], expected) |actual, want| {
            if (!std.meta.eql(actual, want)) return error.ObservationMismatch;
        }
    }
};
