//! Each line contains a protocol, event sequence and expected observations.
//! D: mount (m), next key (n), unmount (u), cancel (c), pump (p), deliver (1-6).
//! Expect phase, visible request ID (0 if absent) and resolved task bitmask.
//! Q: submit (s), resolve (r), fail (f), unmount/remount (u), cancel (1-3).
//! Expect committed value, optimistic preview and pending task bitmask.
//! Queue events drain the scheduler. Derive events can delay observer delivery.
const std = @import("std");

const Derive = struct {
    const events = "nmucp123456";
    const Phase = enum { idle, loading, queued, ready, failed };

    mount: u8 = 0,
    generation: u8 = 0,
    prior: u8 = 0,
    // A superseded success can still have its observer waiting on the event loop.
    resolved: u8 = 0,
    phase: Phase = .idle,

    fn request(self: Derive) u8 {
        return self.prior + self.generation;
    }

    fn step(self: *Derive, event: u8) bool {
        switch (event) {
            'm' => {
                if (self.phase != .idle or self.mount == 2) return false;
                self.prior = self.generation;
                self.mount += 1;
                self.generation = 1;
                self.phase = .loading;
            },
            'n' => {
                if (self.phase == .idle or self.generation == 3) return false;
                self.generation += 1;
                self.phase = .loading;
            },
            'u' => {
                if (self.phase == .idle) return false;
                self.phase = .idle;
            },
            'c' => {
                if (self.phase != .loading) return false;
                self.phase = .failed;
            },
            'p' => {
                if (self.phase != .queued) return false;
                self.phase = .ready;
            },
            '1'...'6' => {
                const id = event - '0';
                if (id > self.request()) return false;
                if (id == self.request() and self.phase == .loading) {
                    self.resolved |= @as(u8, 1) << @intCast(id - 1);
                    self.phase = .queued;
                }
            },
            else => unreachable,
        }
        return true;
    }

    fn emit(self: Derive, out: *std.Io.Writer, path: []const u8) !void {
        const phase = if (self.phase == .queued) "loading" else @tagName(self.phase);
        const value = if (self.phase == .ready) self.request() else 0;
        try out.print("D {s} {s} {d} {d}\n", .{ path, phase, value, self.resolved });
    }
};

const Queue = struct {
    const events = "srfu123";
    submitted: u8 = 0,
    pending: u8 = 0,
    committed: u8 = 0,

    fn active(self: Queue) u8 {
        return if (self.pending == 0) 0 else @ctz(self.pending) + 1;
    }

    fn bit(id: u8) u8 {
        return @as(u8, 1) << @intCast(id - 1);
    }

    fn step(self: *Queue, event: u8) bool {
        switch (event) {
            's' => {
                if (self.submitted == 3) return false;
                self.submitted += 1;
                self.pending |= bit(self.submitted);
            },
            'r', 'f' => {
                const id = self.active();
                if (id == 0) return false;
                if (event == 'r') self.committed = id;
                self.pending &= ~bit(id);
            },
            'u' => {
                if (self.pending == 0) return false;
                self.pending = 0;
            },
            '1'...'3' => {
                const id = event - '0';
                if (id > self.submitted) return false;
                self.pending &= ~bit(id);
            },
            else => unreachable,
        }
        return true;
    }

    fn emit(self: Queue, out: *std.Io.Writer, path: []const u8) !void {
        const preview = if (self.pending == 0) self.committed else self.active();
        try out.print("Q {s} {d} {d} {d}\n", .{ path, self.committed, preview, self.pending });
    }
};

fn explore(comptime State: type, allocator: std.mem.Allocator, out: *std.Io.Writer) !void {
    const Node = struct {
        state: State = .{},
        path: [24]u8 = undefined,
        depth: usize = 0,
    };
    var seen: std.AutoHashMapUnmanaged(State, void) = .empty;
    defer seen.deinit(allocator);
    var nodes: std.ArrayList(Node) = .empty;
    defer nodes.deinit(allocator);
    try nodes.append(allocator, .{});
    try seen.put(allocator, .{}, {});
    var cursor: usize = 0;
    while (cursor < nodes.items.len) : (cursor += 1) {
        const node = nodes.items[cursor];
        for (State.events) |event| {
            var child = node;
            if (!child.state.step(event)) continue;
            if (child.depth == child.path.len) return error.TraceTooLong;
            child.path[child.depth] = event;
            child.depth += 1;
            // Replay even self-loops: stale delivery and repeated cancellation must be inert.
            try child.state.emit(out, child.path[0..child.depth]);
            if ((try seen.getOrPut(allocator, child.state)).found_existing) continue;
            if (nodes.items.len >= 4096) return error.StateLimit;
            try nodes.append(allocator, child);
        }
    }
}

pub fn main(init: std.process.Init) !void {
    var buffer: [8192]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try explore(Derive, init.gpa, &writer.interface);
    try explore(Queue, init.gpa, &writer.interface);
    try writer.interface.flush();
}
