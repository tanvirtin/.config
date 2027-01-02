const std = @import("std");
const core = @import("parser.zig");
const ast = @import("ast.zig");
const diagnostic = @import("diagnostic.zig");
const block_syntax = @import("parser_block_syntax.zig");

const Parser = core.Parser;
const ParseError = core.ParseError;
const Span = core.Span;
const Token = core.Token;

fn atDeclarationBoundary(self: *const Parser) bool {
    if (!Parser.isDeclStart(self.current().kind)) return false;
    return self.peekKind(1) != .colon;
}

fn atEndWord(self: *const Parser) bool {
    return block_syntax.atWord(self, "end");
}

fn atStructEnd(self: *const Parser) bool {
    return atEndWord(self) and self.peekKind(1) != .colon;
}

fn atEnumEnd(self: *const Parser) bool {
    if (!atEndWord(self)) return false;
    const next = self.peekKind(1);
    return next != .l_paren and next != .eq;
}

fn failDeclarationEnd(self: *Parser, start: Span, kind: []const u8, name: []const u8) ParseError {
    return block_syntax.failMissingEnd(self, .{ .span = start, .kind = kind, .name = name });
}

fn parseStructField(self: *Parser) ParseError!ast.StructField {
    const fname = try self.expectFieldName();
    _ = try self.expect(.colon, "':'");
    const ftype = try self.parseType();
    var default_val: ?*ast.Expr = null;
    if (self.current().kind == .eq) {
        _ = self.advance();
        self.skipNewlines();
        default_val = try self.parseExpr();
    }
    const end_sp = if (default_val) |dv| dv.span else ftype.span;
    return .{
        .span = fname.span.join(end_sp),
        .name = self.textOf(fname),
        .type_expr = ftype,
        .default = default_val,
    };
}

pub fn parseStructDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
    _ = try self.expect(.kw_struct, "'struct'");
    const name_tok = try self.expectIdent("struct name");
    self.skipNewlines();
    var fields: std.ArrayListUnmanaged(ast.StructField) = .empty;
    var close_tok: Token = undefined;
    if (self.current().kind == .l_brace) {
        self.markLegacyBrace();
        _ = self.advance();
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            try fields.append(self.arena, try parseStructField(self));
            if (self.current().kind == .comma) _ = self.advance();
        }
        self.markLegacyBrace();
        close_tok = try self.expect(.r_brace, "'}'");
    } else {
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .eof or atDeclarationBoundary(self)) {
                return failDeclarationEnd(self, start, "struct", self.textOf(name_tok));
            }
            if (atStructEnd(self)) {
                close_tok = self.advance();
                break;
            }
            try fields.append(self.arena, try parseStructField(self));
            if (self.current().kind == .comma) _ = self.advance();
        }
    }
    return .{
        .span = start.join(close_tok.span),
        .is_exported = is_exported,
        .kind = .{ .struct_decl = .{
            .name = self.textOf(name_tok),
            .fields = try fields.toOwnedSlice(self.arena),
        } },
    };
}

fn parseEnumVariant(self: *Parser) ParseError!ast.EnumVariant {
    const vname = try self.expectIdent("enum variant name");
    var end_sp = vname.span;
    var params: []const ast.Param = &.{};
    var explicit_val: ?*ast.Expr = null;
    if (self.current().kind == .l_paren) {
        params = try self.parseParamList();
        end_sp = self.tokens[self.pos - 1].span;
    } else if (self.current().kind == .eq) {
        _ = self.advance();
        explicit_val = try self.parseExpr();
        end_sp = explicit_val.?.span;
    }
    return .{
        .span = vname.span.join(end_sp),
        .name = self.textOf(vname),
        .params = params,
        .explicit_value = explicit_val,
    };
}

pub fn parseEnumDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
    _ = try self.expect(.kw_enum, "'enum'");
    const name_tok = try self.expectIdent("enum name");
    var backing: ast.EnumBacking = .none;
    if (self.current().kind == .colon) {
        _ = self.advance();
        const b_tok = try self.expectIdent("backing type ('Text' or 'Number')");
        const b_name = self.textOf(b_tok);
        if (std.mem.eql(u8, b_name, "Text")) {
            backing = .text;
        } else if (std.mem.eql(u8, b_name, "Number")) {
            backing = .number;
        } else {
            return self.failAt(b_tok.span, "enum backing type must be 'Text' or 'Number'");
        }
    }
    self.skipNewlines();
    var variants: std.ArrayListUnmanaged(ast.EnumVariant) = .empty;
    var close_tok: Token = undefined;
    if (self.current().kind == .l_brace) {
        self.markLegacyBrace();
        _ = self.advance();
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            try variants.append(self.arena, try parseEnumVariant(self));
            if (self.current().kind == .comma) _ = self.advance();
        }
        self.markLegacyBrace();
        close_tok = try self.expect(.r_brace, "'}'");
    } else {
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .eof or atDeclarationBoundary(self)) {
                return failDeclarationEnd(self, start, "enum", self.textOf(name_tok));
            }
            if (atEnumEnd(self)) {
                close_tok = self.advance();
                break;
            }
            try variants.append(self.arena, try parseEnumVariant(self));
            if (self.current().kind == .comma) _ = self.advance();
        }
    }
    return .{
        .span = start.join(close_tok.span),
        .is_exported = is_exported,
        .kind = .{ .enum_decl = .{
            .name = self.textOf(name_tok),
            .backing = backing,
            .variants = try variants.toOwnedSlice(self.arena),
        } },
    };
}

test "end struct yields the brace migration AST" {
    const a = std.testing.allocator;
    const brace_source =
        \\struct Rule {
        \\  id: Text
        \\  decision: Decision
        \\}
    ;
    const end_source =
        \\struct Rule
        \\  id: Text
        \\  decision: Decision
        \\end
    ;
    var brace_diags = diagnostic.Bag{};
    defer brace_diags.deinit(a);
    var brace_parsed = try core.parseRecovering(a, brace_source, &brace_diags);
    defer brace_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), brace_diags.items.items.len);
    var end_diags = diagnostic.Bag{};
    defer end_diags.deinit(a);
    var end_parsed = try core.parseRecovering(a, end_source, &end_diags);
    defer end_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), end_diags.items.items.len);

    const brace = brace_parsed.program.decls[0].kind.struct_decl;
    const ended = end_parsed.program.decls[0].kind.struct_decl;
    try std.testing.expectEqualStrings(brace.name, ended.name);
    try std.testing.expectEqual(brace.fields.len, ended.fields.len);
    for (brace.fields, ended.fields) |left, right| {
        try std.testing.expectEqualStrings(left.name, right.name);
        try std.testing.expectEqualStrings(left.type_expr.kind.named, right.type_expr.kind.named);
        try std.testing.expectEqual(left.default == null, right.default == null);
    }
    const decl = end_parsed.program.decls[0];
    try std.testing.expectEqual(end_source.len, decl.span.end);
    try std.testing.expectEqualStrings("end", end_source[decl.span.end - 3 .. decl.span.end]);
}

test "end enum yields the brace migration AST" {
    const a = std.testing.allocator;
    const brace_source =
        \\enum Load {
        \\  idle
        \\  ready(rule: Rule)
        \\  stopped = 2
        \\}
    ;
    const end_source =
        \\enum Load
        \\  idle
        \\  ready(rule: Rule)
        \\  stopped = 2
        \\end
    ;
    var brace_diags = diagnostic.Bag{};
    defer brace_diags.deinit(a);
    var brace_parsed = try core.parseRecovering(a, brace_source, &brace_diags);
    defer brace_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), brace_diags.items.items.len);
    var end_diags = diagnostic.Bag{};
    defer end_diags.deinit(a);
    var end_parsed = try core.parseRecovering(a, end_source, &end_diags);
    defer end_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), end_diags.items.items.len);

    const brace = brace_parsed.program.decls[0].kind.enum_decl;
    const ended = end_parsed.program.decls[0].kind.enum_decl;
    try std.testing.expectEqualStrings(brace.name, ended.name);
    try std.testing.expectEqual(brace.backing, ended.backing);
    try std.testing.expectEqual(brace.variants.len, ended.variants.len);
    for (brace.variants, ended.variants) |left, right| {
        try std.testing.expectEqualStrings(left.name, right.name);
        try std.testing.expectEqual(left.params.len, right.params.len);
        try std.testing.expectEqual(left.explicit_value == null, right.explicit_value == null);
    }
    const decl = end_parsed.program.decls[0];
    try std.testing.expectEqual(end_source.len, decl.span.end);
    try std.testing.expectEqualStrings("end", end_source[decl.span.end - 3 .. decl.span.end]);
}

test "end enum supports backing type and contextual end names" {
    const a = std.testing.allocator;
    const source =
        \\enum Mode: Text
        \\  fast
        \\  slow
        \\end
        \\struct Range
        \\  end: Number = end
        \\  start: Number = 0
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    try std.testing.expectEqual(@as(usize, 2), parsed.program.decls.len);
    const mode = parsed.program.decls[0].kind.enum_decl;
    try std.testing.expectEqual(ast.EnumBacking.text, mode.backing);
    try std.testing.expectEqual(@as(usize, 2), mode.variants.len);
    const range = parsed.program.decls[1].kind.struct_decl;
    try std.testing.expectEqualStrings("end", range.fields[0].name);
    try std.testing.expect(range.fields[0].default != null);
    try std.testing.expectEqualStrings("end", range.fields[0].default.?.kind.ident);
}

test "missing struct end reports opener and recovers the next declaration" {
    const a = std.testing.allocator;
    const source =
        \\struct Rule
        \\  id: Text
        \\fn next() {}
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close struct 'Rule', found fn", first_err.message);
    try std.testing.expectEqual(@as(usize, std.mem.indexOf(u8, source, "fn next").?), first_err.span.start);
    try std.testing.expectEqual(@as(usize, 2), parsed.program.decls.len);
    try std.testing.expect(parsed.program.decls[0].kind == .invalid);
    try std.testing.expect(parsed.program.decls[1].kind == .fn_decl);
}

test "missing enum end reports opener at end of file" {
    const a = std.testing.allocator;
    const source =
        \\enum Decision
        \\  allow
        \\  ask
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close enum 'Decision', found end of file", first_err.message);
    try std.testing.expectEqual(@as(usize, source.len), first_err.span.start);
}
