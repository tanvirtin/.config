const std = @import("std");

/// Strict LIFO register slot allocator for LuaJIT 2.1 GC64/FR2 bytecode.
///
/// Preserves LuaJIT's trace-recorder invariants:
///   1. Sequential allocation at `top` (never reuse lower holes while higher slots are live).
///   2. FR2 call frames occupy 2 header slots (`[base] = callee`, `[base + 1] = VM link`).
///   3. Tracks exact `framesize` high-water mark (< 250 slots).
pub const SlotPool = struct {
    pub const max_slots: u8 = 250;
    pub const fr2_call_header: u8 = 2;

    top: u8 = 0,
    high_water: u8 = 0,

    pub fn alloc(self: *SlotPool) error{FrameOverflow}!u8 {
        if (self.top >= max_slots) return error.FrameOverflow;
        const slot = self.top;
        self.top += 1;
        if (self.top > self.high_water) self.high_water = self.top;
        return slot;
    }

    pub fn allocN(self: *SlotPool, count: u8) error{FrameOverflow}!u8 {
        const next: u16 = @as(u16, self.top) + @as(u16, count);
        if (next > max_slots) return error.FrameOverflow;
        const base = self.top;
        self.top = @intCast(next);
        if (self.top > self.high_water) self.high_water = self.top;
        return base;
    }

    /// Reserve a contiguous FR2 call frame: `[base] = fn`, `[base+1] = link`, `[base+2..] = args`.
    pub fn allocCallFrame(self: *SlotPool, arg_count: u8, ret_count: u8) error{FrameOverflow}!u8 {
        const needed: u8 = @max(fr2_call_header + arg_count, ret_count);
        return self.allocN(needed);
    }

    pub fn restore(self: *SlotPool, saved_top: u8) void {
        std.debug.assert(saved_top <= self.top);
        self.top = saved_top;
    }

    pub fn mark(self: *const SlotPool) u8 {
        return self.top;
    }

    /// Exact prototype framesize (>= highest slot + 1, minimum 2 for FR2).
    pub fn frameSize(self: *const SlotPool) u8 {
        return @max(self.high_water, 2);
    }
};
