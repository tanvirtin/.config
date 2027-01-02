const std = @import("std");
const core = @import("parser.zig");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const diagnostic = @import("diagnostic.zig");
const block_syntax = @import("parser_block_syntax.zig");

const Parser = core.Parser;
const ParseError = core.ParseError;
const Span = core.Span;
const Token = core.Token;

fn parseStoreBlock(self: *Parser, opener: block_syntax.Opener) ParseError!ast.Block {
    if (self.current().kind == .l_brace) return block_syntax.parseBracedBlock(self);
    return block_syntax.parseEndBlock(self, opener);
}

fn atStoreBoundary(self: *const Parser) bool {
    return switch (self.current().kind) {
        .kw_export, .kw_use, .kw_struct, .kw_enum, .kw_const, .kw_store, .kw_view, .kw_statusline, .kw_popup, .kw_panel, .kw_extern, .kw_test => true,
        else => false,
    };
}

fn parseAsyncMember(self: *Parser) ParseError!ast.StoreMember {
    const start = self.advance().span;
    if (self.current().kind != .kw_derive) {
        var mode: ast.ActionMode = .drop;
        if (self.current().kind == .l_paren) {
            _ = self.advance();
            const mode_tok = try self.expectIdent("async action mode");
            mode = std.meta.stringToEnum(ast.ActionMode, self.textOf(mode_tok)) orelse
                return self.failAt(mode_tok.span, "expected 'drop', 'queue', or 'latest'");
            _ = try self.expect(.r_paren, "')'");
        }
        const decl = try self.parseFnDecl(start, false);
        var action = decl.kind.fn_decl;
        if (action.receiver != null) return self.failAt(decl.span, "store actions cannot have a receiver");
        action.is_async = true;
        action.action_mode = mode;
        return .{ .span = decl.span, .kind = .{ .fn_decl = action } };
    }
    _ = try self.expect(.kw_derive, "'derive' after 'async' in store");
    const name = try self.expectIdent("async derive name");
    _ = try self.expect(.l_paren, "'('");
    self.skipNewlines();
    const param = try self.expectIdent("key parameter");
    _ = try self.expect(.colon, "':'");
    const source = try self.expectIdent("store state key");
    const expr = try self.arena.create(ast.Expr);
    expr.* = .{ .span = source.span, .kind = .{ .ident = self.textOf(source) } };
    var capacity: ?u32 = null;
    var debounce: ?u32 = null;
    var keep: ?bool = null;
    while (self.current().kind == .comma) {
        _ = self.advance();
        self.skipNewlines();
        if (self.current().kind == .r_paren) break;
        const option = try self.expectIdent("async derive option");
        const label = self.textOf(option);
        _ = try self.expect(.colon, "':'");
        if (std.mem.eql(u8, label, "keep_previous")) {
            if (keep != null) return self.failAt(option.span, "duplicate keep_previous");
            keep = switch (self.current().kind) {
                .kw_true => true,
                .kw_false => false,
                else => return self.failAt(self.current().span, "expected boolean for keep_previous"),
            };
            _ = self.advance();
        } else {
            const slot = if (std.mem.eql(u8, label, "cache")) &capacity else if (std.mem.eql(u8, label, "debounce")) &debounce else return self.failAt(option.span, "unknown async derive option");
            if (slot.* != null) return self.failAt(option.span, "duplicate async derive option");
            const number = try self.expect(.number, "nonnegative integer");
            slot.* = std.fmt.parseInt(u32, self.textOf(number), 10) catch return self.failAt(number.span, "expected nonnegative integer");
        }
    }
    self.skipNewlines();
    _ = try self.expect(.r_paren, "')'");
    _ = try self.expect(.arrow, "'->'");
    const result = try self.parseType();
    self.skipNewlines();
    const body = try parseStoreBlock(self, .{ .span = start, .kind = "async derive", .name = self.textOf(name) });
    return .{ .span = start.join(body.span), .kind = .{ .derive_decl = .{
        .name = self.textOf(name),
        .type_ann = result,
        .value = expr,
        .async_spec = .{
            .param = .{ .name = self.textOf(param), .span = param.span, .type_expr = .{ .span = param.span, .kind = .{ .named = "Text" } }, .default = null },
            .body = body,
            .capacity = capacity orelse 1,
            .debounce = debounce orelse 0,
            .keep_previous = keep orelse false,
        },
    } } };
}

fn parseInvariant(self: *Parser, start: Span) ParseError!ast.StoreMember {
    _ = try self.expect(.kw_invariant, "'invariant'");
    const ltok = try self.expect(.string, "invariant label string");
    const label = try lexer.unescapeString(self.arena, self.textOf(ltok));
    self.skipNewlines();
    var cond: *ast.Expr = undefined;
    var close_span: Span = undefined;
    if (self.current().kind == .l_brace) {
        self.markLegacyBrace();
        _ = self.advance();
        self.skipNewlines();
        cond = try self.parseExpr();
        self.skipNewlines();
        self.markLegacyBrace();
        const rb = try self.expect(.r_brace, "'}'");
        close_span = rb.span;
    } else {
        if (block_syntax.isEndWord(self)) return self.failAt(self.current().span, "expected invariant condition, found 'end'");
        cond = try self.parseExpr();
        self.skipNewlines();
        if (!block_syntax.isEndWord(self)) {
            return block_syntax.failMissingEnd(self, .{ .span = start, .kind = "invariant", .name = label });
        }
        close_span = self.advance().span;
    }
    return .{
        .span = start.join(close_span),
        .kind = .{ .invariant_decl = .{ .label = label, .cond = cond } },
    };
}

fn parseMember(self: *Parser) ParseError!ast.StoreMember {
    const mstart = self.current().span;
    return switch (self.current().kind) {
        .kw_state => blk: {
            _ = self.advance();
            const sname = try self.expectIdent("state field name");
            _ = try self.expect(.colon, "':'");
            const sty = try self.parseType();
            _ = try self.expect(.eq, "'='");
            self.skipNewlines();
            const init_e = try self.parseExpr();
            break :blk .{
                .span = mstart.join(init_e.span),
                .kind = .{ .state_decl = .{
                    .name = self.textOf(sname),
                    .type_expr = sty,
                    .init = init_e,
                } },
            };
        },
        .kw_derive => blk: {
            _ = self.advance();
            const dname = try self.expectIdent("derive field name");
            var dty: ?ast.TypeExpr = null;
            if (self.current().kind == .colon) {
                _ = self.advance();
                dty = try self.parseType();
            }
            _ = try self.expect(.eq, "'='");
            self.skipNewlines();
            const val_e = try self.parseExpr();
            break :blk .{
                .span = mstart.join(val_e.span),
                .kind = .{ .derive_decl = .{
                    .name = self.textOf(dname),
                    .type_ann = dty,
                    .value = val_e,
                } },
            };
        },
        .kw_async => try parseAsyncMember(self),
        .kw_on => try parseOnMember(self, mstart),
        .kw_invariant => try parseInvariant(self, mstart),
        .kw_fn => blk: {
            const fd = try self.parseFnDecl(mstart, false);
            break :blk .{ .span = fd.span, .kind = .{ .fn_decl = fd.kind.fn_decl } };
        },
        else => return self.failAt(self.current().span, "expected 'state', 'derive', 'async', 'on', 'invariant', 'fn', or 'end' inside store"),
    };
}

fn parseOnMember(self: *Parser, mstart: Span) ParseError!ast.StoreMember {
    _ = self.advance();
    var triggers: std.ArrayListUnmanaged(ast.OnTrigger) = .empty;
    while (true) {
        self.skipNewlines();
        const ttok = try self.expectIdent("lifecycle or event trigger");
        const tname = self.textOf(ttok);
        if (self.current().kind == .dot) {
            self.tokens[self.pos].role = .postfix;
            _ = self.advance();
            const ev_tok = try self.expectIdent("event name");
            try triggers.append(self.arena, .{ .event_path = .{
                .qualifier = tname,
                .name = self.textOf(ev_tok),
            } });
        } else if (std.mem.eql(u8, tname, "mount")) {
            try triggers.append(self.arena, .mount);
        } else if (std.mem.eql(u8, tname, "unmount")) {
            try triggers.append(self.arena, .unmount);
        } else {
            try triggers.append(self.arena, .{ .event_path = .{
                .qualifier = null,
                .name = tname,
            } });
        }
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    self.skipNewlines();
    const body = try parseStoreBlock(self, .{ .span = mstart, .kind = "on handler" });
    return .{
        .span = mstart.join(body.span),
        .kind = .{ .on_decl = .{
            .triggers = try triggers.toOwnedSlice(self.arena),
            .body = body,
        } },
    };
}

pub fn parseStoreDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
    _ = try self.expect(.kw_store, "'store'");
    const name_tok = try self.expectIdent("store name");
    const params = if (self.current().kind == .l_paren) try self.parseParamList() else null;
    if (params) |ps| {
        if (ps.len != 1 or ps[0].default != null) return self.failAt(name_tok.span, "keyed store expects one required parameter");
    }
    self.skipNewlines();
    var members: std.ArrayListUnmanaged(ast.StoreMember) = .empty;
    var close_tok: Token = undefined;
    if (self.current().kind == .l_brace) {
        self.markLegacyBrace();
        _ = self.advance();
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const member = try parseMember(self);
            try members.append(self.arena, member);
        }
        self.markLegacyBrace();
        close_tok = try self.expect(.r_brace, "'}'");
    } else {
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .eof or atStoreBoundary(self)) {
                return block_syntax.failMissingEnd(self, .{ .span = start, .kind = "store", .name = self.textOf(name_tok) });
            }
            if (block_syntax.isEndWord(self)) {
                close_tok = self.advance();
                break;
            }
            const member = try parseMember(self);
            try members.append(self.arena, member);
        }
    }
    return .{
        .span = start.join(close_tok.span),
        .is_exported = is_exported,
        .kind = .{ .store_decl = .{
            .name = self.textOf(name_tok),
            .key = if (params) |ps| ps[0] else null,
            .members = try members.toOwnedSlice(self.arena),
        } },
    };
}

test "missing store end recovers before an unambiguous declaration" {
    const a = std.testing.allocator;
    const source =
        \\store S
        \\  state n: Number = 0
        \\struct Rule
        \\  id: Text
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close store 'S', found struct", first.message);
    try std.testing.expectEqual(@as(usize, std.mem.indexOf(u8, source, "struct Rule").?), first.span.start);
    try std.testing.expectEqual(@as(usize, 2), parsed.program.decls.len);
    try std.testing.expect(parsed.program.decls[0].kind == .invalid);
    try std.testing.expect(parsed.program.decls[1].kind == .struct_decl);
}

test "store fn members use function end blocks inside end and brace stores" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "store S\n  fn bump() -> Number\n    1\n  end\nend\n",
        "store S {\n  fn bump() -> Number\n    1\n  end\n}\n",
    }) |source| {
        var diags = diagnostic.Bag{};
        defer diags.deinit(a);
        var parsed = try core.parseRecovering(a, source, &diags);
        defer parsed.deinit();
        try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
        try std.testing.expectEqual(@as(usize, 1), parsed.program.decls.len);
        const store = parsed.program.decls[0].kind.store_decl;
        try std.testing.expectEqual(@as(usize, 1), store.members.len);
        try std.testing.expect(store.members[0].kind == .fn_decl);
    }
}

test "dotted lifecycle qualifiers parse as event paths consistently" {
    const a = std.testing.allocator;
    const source =
        \\store S
        \\  on mount.foo
        \\    tick()
        \\  end
        \\  on unmount.foo
        \\    tick()
        \\  end
        \\  on mount, unmount
        \\    tick()
        \\  end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const store = parsed.program.decls[0].kind.store_decl;
    try std.testing.expectEqual(@as(usize, 3), store.members.len);

    const mount_dotted = store.members[0].kind.on_decl.triggers[0].event_path;
    try std.testing.expectEqualStrings("mount", mount_dotted.qualifier.?);
    try std.testing.expectEqualStrings("foo", mount_dotted.name);
    const unmount_dotted = store.members[1].kind.on_decl.triggers[0].event_path;
    try std.testing.expectEqualStrings("unmount", unmount_dotted.qualifier.?);
    try std.testing.expectEqualStrings("foo", unmount_dotted.name);
    const lifecycle = store.members[2].kind.on_decl.triggers;
    try std.testing.expect(lifecycle[0] == .mount);
    try std.testing.expect(lifecycle[1] == .unmount);
}
