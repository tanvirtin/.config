const std = @import("std");

pub const Phase = enum { lex, parse };

pub const Status = enum { pass, fail };

pub const Event = struct {
    seq: usize,
    phase: Phase,
    status: Status,
    count: usize,
    errors: usize,
};

pub const Trace = struct {
    storage: []Event,
    len: usize = 0,
    overflow: bool = false,

    pub fn init(storage: []Event) Trace {
        return .{ .storage = storage };
    }

    pub fn record(self: *Trace, phase: Phase, count: usize, errors: usize) void {
        if (self.len == self.storage.len) {
            self.overflow = true;
            return;
        }
        self.storage[self.len] = .{
            .seq = self.len,
            .phase = phase,
            .status = if (errors == 0) .pass else .fail,
            .count = count,
            .errors = errors,
        };
        self.len += 1;
    }

    pub fn events(self: *const Trace) []const Event {
        return self.storage[0..self.len];
    }

    pub fn verify(self: *const Trace) !void {
        if (self.overflow) return error.Overflow;
        const phases = [_]Phase{ .lex, .parse };
        if (self.len != phases.len or self.len > self.storage.len) return error.Incomplete;
        for (self.events(), phases, 0..) |event, phase, index| {
            if (event.seq != index) return error.WrongSequence;
            if (event.phase != phase) return error.WrongOrder;
            if ((event.status == .pass) != (event.errors == 0)) return error.InvalidStatus;
        }
    }

    pub fn compare(self: *const Trace, other: *const Trace) !void {
        try self.verify();
        try other.verify();
        for (self.events(), other.events()) |a, b| {
            if (!std.meta.eql(a, b)) return error.ReplayMismatch;
        }
    }

    pub fn jsonl(self: *const Trace, buffer: []u8) ![]const u8 {
        try self.verify();
        var cursor: usize = 0;
        for (self.events()) |event| {
            const line = try std.fmt.bufPrint(buffer[cursor..], "{{\"v\":1,\"seq\":{d},\"phase\":\"{s}\",\"status\":\"{s}\",\"count\":{d},\"errors\":{d}}}\n", .{
                event.seq,
                @tagName(event.phase),
                @tagName(event.status),
                event.count,
                event.errors,
            });
            cursor += line.len;
        }
        return buffer[0..cursor];
    }
};

test "trace rejects missing, reordered, corrupted and dropped events" {
    var storage: [2]Event = undefined;
    var trace = Trace.init(&storage);
    trace.record(.lex, 3, 0);
    try std.testing.expectError(error.Incomplete, trace.verify());
    trace.record(.parse, 0, 1);
    try trace.verify();
    storage[1].seq = 0;
    try std.testing.expectError(error.WrongSequence, trace.verify());
    storage[1].seq = 1;
    storage[1].phase = .lex;
    try std.testing.expectError(error.WrongOrder, trace.verify());
    storage[1].phase = .parse;
    storage[1].errors = 0;
    try std.testing.expectError(error.InvalidStatus, trace.verify());
    trace.record(.parse, 0, 0);
    try std.testing.expectError(error.Overflow, trace.verify());
}
