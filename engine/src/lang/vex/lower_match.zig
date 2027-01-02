const core = @import("lower.zig");
const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const ir = @import("ir.zig");
const Span = core.Span;
const TypeId = core.TypeId;
const LowerError = core.LowerError;
const LowerCtx = core.LowerCtx;
const FnBuild = core.FnBuild;

const PatternKey = union(enum) {
    wildcard,
    number: u64,
    string: []const u8,
    bool_lit: bool,
    none_lit,
    some,
    variant: usize,
};

const BindSpec = struct {
    name: []const u8,
    ty: TypeId,
    field: ?[]const u8,
};

const SeenKeys = struct {
    wildcard: bool = false,
    some: bool = false,
    none_lit: bool = false,
    true_lit: bool = false,
    false_lit: bool = false,
    variants: std.AutoHashMapUnmanaged(usize, void) = .empty,
    variant_count: usize = 0,
    numbers: std.AutoHashMapUnmanaged(u64, void) = .empty,
    strings: std.StringHashMapUnmanaged(void) = .empty,

    fn contains(self: *const SeenKeys, key: PatternKey) bool {
        return switch (key) {
            .wildcard => self.wildcard,
            .number => |bits| self.numbers.contains(bits),
            .string => |s| self.strings.contains(s),
            .bool_lit => |b| if (b) self.true_lit else self.false_lit,
            .none_lit => self.none_lit,
            .some => self.some,
            .variant => |vidx| self.variants.contains(vidx),
        };
    }

    fn add(self: *SeenKeys, arena: std.mem.Allocator, key: PatternKey) !void {
        switch (key) {
            .wildcard => self.wildcard = true,
            .number => |bits| try self.numbers.put(arena, bits, {}),
            .string => |s| try self.strings.put(arena, s, {}),
            .bool_lit => |b| {
                if (b) {
                    self.true_lit = true;
                } else {
                    self.false_lit = true;
                }
            },
            .none_lit => self.none_lit = true,
            .some => self.some = true,
            .variant => |vidx| {
                if (!self.variants.contains(vidx)) {
                    try self.variants.put(arena, vidx, {});
                    self.variant_count += 1;
                }
            },
        }
    }

    fn covers(self: *const SeenKeys, scr_ty: TypeId, types: *types_mod.TypeTable) bool {
        return switch (types.get(scr_ty)) {
            .enum_ty => |eidx| self.variant_count == types.enums.items[eidx].variants.len,
            .optional => self.some and self.none_lit,
            .bool_ty => self.true_lit and self.false_lit,
            else => false,
        };
    }
};

const EnumRef = struct {
    eidx: usize,
    vidx: usize,
};

fn resolveEnumVariant(self: *LowerCtx, pat: ast.MatchPat, scr_ty: TypeId) LowerError!EnumRef {
    const ev = pat.kind.enum_variant;
    const eidx = switch (self.types.get(scr_ty)) {
        .enum_ty => |idx| @as(usize, @intCast(idx)),
        else => return self.fail(pat.span, "enum pattern requires enum scrutinee"),
    };
    const edef = &self.types.enums.items[eidx];
    if (ev.type_name) |tn| {
        if (!std.mem.eql(u8, tn, edef.name)) {
            return self.failFmt(pat.span, "expected enum '{s}', found '{s}'", .{ edef.name, tn });
        }
    }
    const vidx = edef.findVariant(ev.variant) orelse return self.failFmt(pat.span, "unknown variant '{s}' on enum '{s}'", .{ ev.variant, edef.name });
    return .{ .eidx = eidx, .vidx = @intCast(vidx) };
}

fn resolvePatternKey(self: *LowerCtx, pat: ast.MatchPat, scr_ty: TypeId) LowerError!PatternKey {
    return switch (pat.kind) {
        .wildcard => .wildcard,
        .number => |n| blk: {
            if (scr_ty != types_mod.ty_number) return self.fail(pat.span, "number pattern does not match scrutinee type");
            const bits: u64 = if (n == 0) 0 else @as(u64, @bitCast(n));
            break :blk .{ .number = bits };
        },
        .string => |s| blk: {
            if (scr_ty != types_mod.ty_text) return self.fail(pat.span, "string pattern does not match scrutinee type");
            break :blk .{ .string = s };
        },
        .bool_lit => |b| blk: {
            if (scr_ty != types_mod.ty_bool) return self.fail(pat.span, "bool pattern does not match scrutinee type");
            break :blk .{ .bool_lit = b };
        },
        .none_lit => blk: {
            if (!self.types.isOptional(scr_ty)) return self.fail(pat.span, "'none' pattern requires optional scrutinee");
            break :blk .none_lit;
        },
        .some_bind => blk: {
            if (self.types.unwrapOptional(scr_ty) == null) return self.fail(pat.span, "'some(x)' pattern requires optional scrutinee");
            break :blk .some;
        },
        .enum_variant => blk: {
            const ref = try resolveEnumVariant(self, pat, scr_ty);
            break :blk .{ .variant = ref.vidx };
        },
    };
}

fn rejectDuplicate(self: *LowerCtx, key: PatternKey, pat: ast.MatchPat) LowerError {
    return switch (key) {
        .variant => blk: {
            break :blk self.failFmt(pat.span, "duplicate match arm for variant '.{s}'", .{pat.kind.enum_variant.variant});
        },
        else => self.fail(pat.span, "duplicate match pattern"),
    };
}

fn collectPatternBinds(self: *LowerCtx, pat: ast.MatchPat, scr_ty: TypeId) LowerError![]const BindSpec {
    var list: std.ArrayListUnmanaged(BindSpec) = .empty;
    switch (pat.kind) {
        .some_bind => |bname| {
            const inner = self.types.unwrapOptional(scr_ty) orelse return self.fail(pat.span, "'some(x)' pattern requires optional scrutinee");
            try list.append(self.arena, .{ .name = bname, .ty = inner, .field = null });
        },
        .enum_variant => |ev| {
            const ref = try resolveEnumVariant(self, pat, scr_ty);
            const v = &self.types.enums.items[ref.eidx].variants[ref.vidx];
            if (ev.bindings.len != v.fields.len) {
                return self.failFmt(pat.span, "variant '.{s}' has {d} field(s), pattern binds {d}", .{ v.name, v.fields.len, ev.bindings.len });
            }
            for (ev.bindings, v.fields) |bname, vf| {
                if (std.mem.eql(u8, bname, "_")) continue;
                try list.append(self.arena, .{ .name = bname, .ty = vf.ty, .field = vf.name });
            }
        },
        else => {},
    }
    return try list.toOwnedSlice(self.arena);
}

fn bindsEquivalent(a: []const BindSpec, b: []const BindSpec) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (x.ty != y.ty) return false;
        if (!std.mem.eql(u8, x.name, y.name)) return false;
        if (x.field == null or y.field == null) {
            if (x.field != null or y.field != null) return false;
        } else if (!std.mem.eql(u8, x.field.?, y.field.?)) {
            return false;
        }
    }
    return true;
}

fn buildPatternCond(self: *LowerCtx, pat: ast.MatchPat, scr_ty: TypeId, scr_ref: *const ir.Expr, arm_line: u32) LowerError!?*const ir.Expr {
    return switch (pat.kind) {
        .wildcard => null,
        .number => |n| blk: {
            const lit = try self.makeExpr(arm_line, types_mod.ty_number, .{ .number = n });
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
        },
        .string => |s| blk: {
            const lit = try self.makeExpr(arm_line, types_mod.ty_text, .{ .string = s });
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
        },
        .bool_lit => |b| blk: {
            const lit = try self.makeExpr(arm_line, types_mod.ty_bool, .{ .bool_lit = b });
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
        },
        .none_lit => blk: {
            const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = lit } });
        },
        .some_bind => blk: {
            const lit = try self.makeExpr(arm_line, types_mod.ty_none_lit, .none_lit);
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .ne, .lhs = scr_ref, .rhs = lit } });
        },
        .enum_variant => blk: {
            const ref = try resolveEnumVariant(self, pat, scr_ty);
            const edef = &self.types.enums.items[ref.eidx];
            const v = &edef.variants[ref.vidx];
            if (v.fields.len == 0) {
                const tag_lit = if (edef.backing == .text)
                    try self.makeExpr(arm_line, scr_ty, .{ .string = v.text_val.? })
                else if (edef.backing == .number)
                    try self.makeExpr(arm_line, scr_ty, .{ .number = v.num_val.? })
                else
                    try self.makeExpr(arm_line, scr_ty, .{ .number = @floatFromInt(v.tag) });
                break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .eq, .lhs = scr_ref, .rhs = tag_lit } });
            }
            break :blk try self.makeExpr(arm_line, types_mod.ty_bool, .{ .tagged_is = .{
                .value = scr_ref,
                .tag = v.tag,
            } });
        },
    };
}

fn emitPatternBinds(self: *LowerCtx, fb: *FnBuild, specs: []const BindSpec, scr_ref: *const ir.Expr, arm_line: u32, out: *std.ArrayListUnmanaged(ir.Stmt)) LowerError!void {
    for (specs) |spec| {
        const blid = try fb.allocLocal(self.arena, spec.name, true);
        try fb.currentScope().vars.append(self.arena, .{ .name = spec.name, .local_id = blid, .ty = spec.ty, .is_const = true });
        const value = if (spec.field) |field|
            try self.makeExpr(arm_line, spec.ty, .{ .field_get = .{ .object = scr_ref, .field = field } })
        else
            scr_ref;
        try out.append(self.arena, .{ .line = arm_line, .kind = .{ .let_local = .{ .local_id = blid, .value = value } } });
    }
}

fn buildOrTree(self: *LowerCtx, conds: []const *const ir.Expr, arm_line: u32) LowerError!*const ir.Expr {
    if (conds.len == 1) return conds[0];
    const mid = conds.len / 2;
    const lhs = try buildOrTree(self, conds[0..mid], arm_line);
    const rhs = try buildOrTree(self, conds[mid..], arm_line);
    return self.makeExpr(arm_line, types_mod.ty_bool, .{ .binary = .{ .op = .or_op, .lhs = lhs, .rhs = rhs } });
}

pub fn lowerMatchExpr(
    self: *LowerCtx,
    scrutinee_ast: *ast.Expr,
    arms: []const ast.MatchArm,
    expected: ?TypeId,
    sp: Span,
    line: u32,
) LowerError!*const ir.Expr {
    const fb = self.cur_fn orelse return self.fail(sp, "match expression outside function");
    if (arms.len == 0) return self.fail(sp, "match expression must have at least one arm");

    const scr_ir = try self.lowerExpr(scrutinee_ast, null);
    const scr_lid = try fb.allocLocal(self.arena, "$match", true);
    const scr_ref = try self.makeExpr(line, scr_ir.ty, .{ .local = scr_lid });

    var covered: SeenKeys = .{};

    var ir_arms: std.ArrayListUnmanaged(ir.MatchArm) = .empty;
    var result_ty: ?TypeId = expected;

    for (arms) |arm| {
        if (covered.wildcard) {
            return self.fail(arm.span, "unreachable match arm after wildcard '_'");
        }
        if (covered.covers(scr_ir.ty, self.types)) {
            return self.fail(arm.span, "unreachable match arm after exhaustive patterns");
        }
        const arm_line = self.lineOf(arm.span);
        try fb.pushScope(self.arena, false);
        var binds: std.ArrayListUnmanaged(ir.Stmt) = .empty;

        const guarded = arm.guard != null;
        var arm_seen: SeenKeys = .{};
        var arm_conds: std.ArrayListUnmanaged(*const ir.Expr) = .empty;
        var arm_always = false;
        var arm_wildcard = false;
        var arm_binds: []const BindSpec = &.{};
        var have_binds = false;

        const pat_count = 1 + arm.alternatives.len;
        for (0..pat_count) |pi| {
            const pat = if (pi == 0) arm.pattern else arm.alternatives[pi - 1];
            if (arm_wildcard) return self.fail(pat.span, "unreachable match pattern after wildcard '_'");
            const key = try resolvePatternKey(self, pat, scr_ir.ty);
            if (covered.contains(key)) return rejectDuplicate(self, key, pat);
            if (guarded) {
                if (arm_seen.contains(key)) return rejectDuplicate(self, key, pat);
                try arm_seen.add(self.arena, key);
            } else {
                try covered.add(self.arena, key);
            }
            switch (key) {
                .wildcard => arm_wildcard = true,
                else => {},
            }
            const specs = try collectPatternBinds(self, pat, scr_ir.ty);
            if (!have_binds) {
                arm_binds = specs;
                have_binds = true;
            } else if (!bindsEquivalent(arm_binds, specs)) {
                return self.fail(pat.span, "match pattern alternatives must bind identical names, types and paths");
            }
            const cond = try buildPatternCond(self, pat, scr_ir.ty, scr_ref, arm_line);
            if (cond) |cond_e| {
                if (!arm_always) try arm_conds.append(self.arena, cond_e);
            } else {
                arm_always = true;
                arm_conds.clearRetainingCapacity();
            }
        }

        const arm_cond: ?*const ir.Expr = if (arm_always) null else if (arm_conds.items.len == 0) null else try buildOrTree(self, arm_conds.items, arm_line);

        try emitPatternBinds(self, fb, arm_binds, scr_ref, arm_line, &binds);

        var guard_ir: ?*const ir.Expr = null;
        if (arm.guard) |g| {
            const ge = try self.lowerExpr(g, types_mod.ty_bool);
            if (ge.ty != types_mod.ty_bool) return self.fail(g.span, "match guard must be Bool");
            guard_ir = ge;
        }

        const body_ir = try self.lowerExpr(arm.body, result_ty);
        _ = fb.popScope();

        if (result_ty) |rt| {
            result_ty = try self.unifyBranchTypes(rt, body_ir.ty, arm.body.span);
        } else if (body_ir.ty != types_mod.ty_none_lit) {
            result_ty = body_ir.ty;
        }

        try ir_arms.append(self.arena, .{
            .cond = arm_cond,
            .binds = try binds.toOwnedSlice(self.arena),
            .guard = guard_ir,
            .body = body_ir,
        });
    }

    // Exhaustiveness check!
    if (!covered.wildcard) {
        switch (self.types.get(scr_ir.ty)) {
            .enum_ty => |eidx| {
                const edef = &self.types.enums.items[eidx];
                for (edef.variants, 0..) |variant, vi| {
                    if (!covered.variants.contains(vi)) {
                        return self.failFmt(sp, "non-exhaustive match on enum '{s}': missing variant '.{s}'", .{
                            edef.name,
                            variant.name,
                        });
                    }
                }
            },
            .optional => {
                if (!covered.some or !covered.none_lit) {
                    return self.fail(sp, "non-exhaustive match on optional: must cover both 'some(x)' and 'none'");
                }
            },
            .bool_ty => {
                if (!covered.true_lit or !covered.false_lit) {
                    return self.fail(sp, "non-exhaustive match on Bool: must cover both 'true' and 'false'");
                }
            },
            else => {
                return self.fail(sp, "non-exhaustive match: add a wildcard '_' arm");
            },
        }
    }

    return self.makeExpr(line, result_ty orelse types_mod.ty_void, .{ .match_expr = .{
        .scrutinee_local = scr_lid,
        .scrutinee = scr_ir,
        .arms = try ir_arms.toOwnedSlice(self.arena),
    } });
}
