const std = @import("std");
const core = @import("parser.zig");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const diagnostic = @import("diagnostic.zig");
const parser_block_syntax = @import("parser_block_syntax.zig");

const Parser = core.Parser;
const ParseError = core.ParseError;
const Span = core.Span;
const Token = core.Token;
const Kind = core.Kind;

pub fn isOptionalErrorType(t: ast.TypeExpr) bool {
    return switch (t.kind) {
        .optional => |inner| switch (inner.kind) {
            .named => |n| std.mem.eql(u8, n, "Error"),
            else => false,
        },
        else => false,
    };
}

pub fn parseType(self: *Parser) ParseError!ast.TypeExpr {
    const start = self.current().span;
    var base: ast.TypeExpr = undefined;

    if (self.current().kind == .kw_fn) {
        _ = self.advance();
        _ = try self.expect(.l_paren, "'('");
        var ptypes: std.ArrayListUnmanaged(ast.TypeExpr) = .empty;
        while (true) {
            self.skipNewlines();
            if (self.current().kind == .r_paren) break;
            try ptypes.append(self.arena, try self.parseType());
            self.skipNewlines();
            if (self.current().kind == .comma) {
                _ = self.advance();
            } else {
                break;
            }
        }
        const rp = try self.expect(.r_paren, "')'");
        const ret_ptr = try self.arena.create(ast.ReturnSig);
        ret_ptr.* = try self.parseOptionalReturnSigInType();
        base = .{
            .span = start.join(rp.span),
            .kind = .{ .fn_type = .{
                .params = try ptypes.toOwnedSlice(self.arena),
                .ret = ret_ptr,
            } },
        };
    } else {
        const name_tok = try self.expectIdent("type name");
        const name = self.textOf(name_tok);
        if (std.mem.eql(u8, name, "List") and self.current().kind == .lt) {
            self.tokens[self.pos].role = .type_open;
            _ = self.advance();
            const elem = try self.arena.create(ast.TypeExpr);
            elem.* = try self.parseType();
            const gt = try self.expect(.gt, "'>'");
            self.tokens[self.pos - 1].role = .type_close;
            base = .{
                .span = start.join(gt.span),
                .kind = .{ .list = elem },
            };
        } else if (std.mem.eql(u8, name, "Map") and self.current().kind == .lt) {
            self.tokens[self.pos].role = .type_open;
            _ = self.advance();
            const k = try self.arena.create(ast.TypeExpr);
            k.* = try self.parseType();
            _ = try self.expect(.comma, "','");
            const v = try self.arena.create(ast.TypeExpr);
            v.* = try self.parseType();
            const gt = try self.expect(.gt, "'>'");
            self.tokens[self.pos - 1].role = .type_close;
            base = .{
                .span = start.join(gt.span),
                .kind = .{ .map = .{ .key = k, .val = v } },
            };
        } else {
            base = .{
                .span = name_tok.span,
                .kind = .{ .named = name },
            };
        }
    }

    if (self.current().kind == .question) {
        const q = self.advance();
        const inner = try self.arena.create(ast.TypeExpr);
        inner.* = base;
        return .{
            .span = base.span.join(q.span),
            .kind = .{ .optional = inner },
        };
    }
    return base;
}

pub fn parseExpr(self: *Parser) ParseError!*ast.Expr {
    return parsePrec(self, 1);
}

fn parsePrec(self: *Parser, min_prec: u8) ParseError!*ast.Expr {
    var lhs = try parseUnary(self);

    while (true) {
        const info = binaryOpInfo(self.current().kind) orelse break;
        if (info.prec < min_prec) break;
        _ = self.advance();
        self.skipNewlines();
        const next_min = if (info.right_assoc) info.prec else info.prec + 1;
        const rhs = try parsePrec(self, next_min);
        const node = try self.arena.create(ast.Expr);
        node.* = .{
            .span = lhs.span.join(rhs.span),
            .kind = .{ .binary = .{
                .op = info.op,
                .lhs = lhs,
                .rhs = rhs,
            } },
        };
        lhs = node;
    }
    return lhs;
}

const BinInfo = struct {
    op: ast.BinaryOp,
    prec: u8,
    right_assoc: bool = false,
};

fn binaryOpInfo(k: Kind) ?BinInfo {
    return switch (k) {
        .kw_or => .{ .op = .or_op, .prec = 1 },
        .kw_and => .{ .op = .and_op, .prec = 2 },
        .question_question => .{ .op = .coalesce, .prec = 3, .right_assoc = true },
        .eq_eq => .{ .op = .eq, .prec = 4 },
        .bang_eq => .{ .op = .ne, .prec = 4 },
        .lt => .{ .op = .lt, .prec = 5 },
        .lt_eq => .{ .op = .le, .prec = 5 },
        .gt => .{ .op = .gt, .prec = 5 },
        .gt_eq => .{ .op = .ge, .prec = 5 },
        .dot_dot => .{ .op = .range_excl, .prec = 6 },
        .dot_dot_eq => .{ .op = .range_incl, .prec = 6 },
        .plus => .{ .op = .add, .prec = 7 },
        .minus => .{ .op = .sub, .prec = 7 },
        .star => .{ .op = .mul, .prec = 8 },
        .slash => .{ .op = .div, .prec = 8 },
        .percent => .{ .op = .mod, .prec = 8 },
        else => null,
    };
}

fn atCatchWord(self: *const Parser) bool {
    const tok = self.current();
    return tok.kind == .ident and std.mem.eql(u8, self.textOf(tok), "catch");
}

fn isCatchExpr(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .try_catch => true,
        .unary => |u| isCatchExpr(u.operand),
        else => false,
    };
}

fn parseCatchEnd(self: *Parser, expr: *ast.Expr) ParseError!*ast.Expr {
    const catch_tok = self.advance();
    self.skipNewlines();
    var err_name: ?[]const u8 = null;
    if (self.current().kind == .ident and !parser_block_syntax.atWord(self, "do")) {
        const etok = self.advance();
        const raw = self.textOf(etok);
        if (!std.mem.eql(u8, raw, "_")) err_name = raw;
        self.skipNewlines();
    }
    if (!parser_block_syntax.atWord(self, "do")) {
        return self.failAt(self.current().span, "expected 'do' after catch binding");
    }
    _ = self.advance();
    const catch_block = try parser_block_syntax.parseEndBlock(self, .{ .span = catch_tok.span, .kind = "catch" });
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = expr.span.join(catch_block.span),
        .kind = .{ .try_catch = .{
            .try_expr = expr,
            .err_name = err_name,
            .catch_block = catch_block,
        } },
    };
    return node;
}

fn parseUnary(self: *Parser) ParseError!*ast.Expr {
    return parseUnaryCatch(self, true);
}

fn parseUnaryCatch(self: *Parser, allow_catch: bool) ParseError!*ast.Expr {
    const op: ?ast.UnaryOp = switch (self.current().kind) {
        .minus => .neg,
        .bang, .kw_not => .not,
        .kw_try => .try_op,
        .kw_await => .await_op,
        else => null,
    };
    if (op) |uop| {
        if (self.current().kind == .minus or self.current().kind == .bang) self.tokens[self.pos].role = .prefix;
        const tok = self.advance();
        const operand = try parseUnaryCatch(self, if (uop == .try_op) false else allow_catch);
        if (uop == .try_op and isCatchExpr(operand)) {
            return self.failAt(tok.span, "remove 'try' from canonical 'catch ... do'");
        }
        if (uop == .try_op and atCatchWord(self)) {
            const k1 = self.peekKind(1);
            if (k1 == .l_brace or (k1 == .ident and self.peekKind(2) == .l_brace)) {
                _ = self.advance();
                var err_name: ?[]const u8 = null;
                if (self.current().kind == .ident) {
                    const etok = self.advance();
                    const raw = self.textOf(etok);
                    if (!std.mem.eql(u8, raw, "_")) err_name = raw;
                }
                const catch_block = try self.parseBlock();
                const node = try self.arena.create(ast.Expr);
                node.* = .{
                    .span = tok.span.join(catch_block.span),
                    .kind = .{ .try_catch = .{
                        .try_expr = operand,
                        .err_name = err_name,
                        .catch_block = catch_block,
                    } },
                };
                return node;
            }
            return self.failAt(tok.span, "remove 'try' from canonical 'catch ... do'");
        }
        const node = try self.arena.create(ast.Expr);
        node.* = .{
            .span = tok.span.join(operand.span),
            .kind = .{ .unary = .{ .op = uop, .operand = operand } },
        };
        return node;
    }
    const expr = try parsePostfix(self);
    if (allow_catch and atCatchWord(self)) return parseCatchEnd(self, expr);
    return expr;
}

fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
    var expr = try parsePrimary(self);

    while (true) {
        // Allow chained member access across newlines: `foo\n  .bar`
        if (self.current().kind == .newline and self.peekNonNewlineKind(0) == .dot) {
            self.skipNewlines();
        }
        switch (self.current().kind) {
            .l_paren, .dot, .l_bracket => self.tokens[self.pos].role = .postfix,
            else => {},
        }
        switch (self.current().kind) {
            .l_paren => {
                const args = try parseArgList(self);
                const end_sp = self.tokens[self.pos - 1].span;
                const node = try self.arena.create(ast.Expr);
                node.* = .{
                    .span = expr.span.join(end_sp),
                    .kind = .{ .call = .{ .callee = expr, .args = args } },
                };
                expr = node;
            },
            .dot => {
                _ = self.advance();
                const field_tok = try self.expectFieldName();
                const node = try self.arena.create(ast.Expr);
                node.* = .{
                    .span = expr.span.join(field_tok.span),
                    .kind = .{ .field = .{ .object = expr, .name = self.textOf(field_tok) } },
                };
                expr = node;
            },
            .l_bracket => {
                _ = self.advance();
                self.skipNewlines();
                const idx = try self.parseExpr();
                self.skipNewlines();
                const rb = try self.expect(.r_bracket, "']'");
                const node = try self.arena.create(ast.Expr);
                node.* = .{
                    .span = expr.span.join(rb.span),
                    .kind = .{ .index = .{ .object = expr, .idx = idx } },
                };
                expr = node;
            },
            else => break,
        }
    }
    return expr;
}

fn parseArgList(self: *Parser) ParseError![]const ast.Arg {
    _ = try self.expect(.l_paren, "'('");
    var args: std.ArrayListUnmanaged(ast.Arg) = .empty;
    while (true) {
        self.skipNewlines();
        if (self.current().kind == .r_paren) break;
        var label: ?[]const u8 = null;
        const start_sp = self.current().span;
        if (self.current().kind == .ident and self.peekKind(1) == .colon) {
            const ltok = self.advance();
            _ = self.advance(); // ':'
            label = self.textOf(ltok);
            self.skipNewlines();
        }
        const val = try self.parseExpr();
        try args.append(self.arena, .{
            .span = start_sp.join(val.span),
            .label = label,
            .value = val,
        });
        self.skipNewlines();
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    _ = try self.expect(.r_paren, "')'");
    return args.toOwnedSlice(self.arena);
}

fn parsePrimary(self: *Parser) ParseError!*ast.Expr {
    const tok = self.current();
    switch (tok.kind) {
        .number => {
            _ = self.advance();
            const val = lexer.parseNumberLiteral(self.textOf(tok)) catch {
                return self.failAt(tok.span, "invalid number literal");
            };
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .{ .number = val } };
            return node;
        },
        .string => {
            _ = self.advance();
            const unescaped = try lexer.unescapeString(self.arena, self.textOf(tok));
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .{ .string = unescaped } };
            return node;
        },
        .kw_true => {
            _ = self.advance();
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .{ .bool_lit = true } };
            return node;
        },
        .kw_false => {
            _ = self.advance();
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .{ .bool_lit = false } };
            return node;
        },
        .kw_none => {
            _ = self.advance();
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .none_lit };
            return node;
        },
        .dot => {
            _ = self.advance();
            const vtok = try self.expectIdent("enum variant name");
            var end_sp = vtok.span;
            var args: []const ast.Arg = &.{};
            if (self.current().kind == .l_paren) {
                args = try parseArgList(self);
                end_sp = self.tokens[self.pos - 1].span;
            }
            const node = try self.arena.create(ast.Expr);
            node.* = .{
                .span = tok.span.join(end_sp),
                .kind = .{ .enum_shorthand = .{
                    .variant = self.textOf(vtok),
                    .args = args,
                } },
            };
            return node;
        },
        .ident => {
            const name = self.textOf(tok);
            if (std.mem.eql(u8, name, "do")) {
                _ = self.advance();
                const body = try parser_block_syntax.parseEndBlock(self, .{ .span = tok.span, .kind = "block" });
                const node = try self.arena.create(ast.Expr);
                node.* = .{ .span = tok.span.join(body.span), .kind = .{ .block = body } };
                return node;
            }
            if (self.allow_struct_lit and isUpperIdent(name) and self.peekKind(1) == .l_brace) {
                if (std.mem.eql(u8, name, "Map")) {
                    return parseMapLit(self);
                }
                return parseStructLit(self);
            }
            _ = self.advance();
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = tok.span, .kind = .{ .ident = name } };
            return node;
        },
        .l_paren => {
            const lp = self.advance();
            const saved = self.allow_struct_lit;
            self.allow_struct_lit = true;
            self.skipNewlines();
            const inner = self.parseExpr() catch |err| {
                self.allow_struct_lit = saved;
                return err;
            };
            self.allow_struct_lit = saved;
            self.skipNewlines();
            const rp = try self.expect(.r_paren, "')'");
            inner.span = lp.span.join(rp.span);
            return inner;
        },
        .l_bracket => return parseListLit(self),
        .l_brace => {
            const saved = self.allow_struct_lit;
            self.allow_struct_lit = true;
            const blk = self.parseBlock() catch |err| {
                self.allow_struct_lit = saved;
                return err;
            };
            self.allow_struct_lit = saved;
            const node = try self.arena.create(ast.Expr);
            node.* = .{ .span = blk.span, .kind = .{ .block = blk } };
            return node;
        },
        .kw_if => return parseIfExpr(self),
        .kw_match => return parseMatchExpr(self),
        .kw_fn => return parseClosureExpr(self),
        .lt => return self.parseSvgNode(),
        else => {
            try self.diags.addErrorFmt(self.gpa, tok.span, "expected expression, found '{s}'", .{
                self.textOf(tok),
            });
            return error.SyntaxError;
        },
    }
}

fn parseListLit(self: *Parser) ParseError!*ast.Expr {
    const open = try self.expect(.l_bracket, "'['");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = true;
    defer self.allow_struct_lit = saved;

    var items: std.ArrayListUnmanaged(*ast.Expr) = .empty;
    while (true) {
        self.skipNewlines();
        if (self.current().kind == .r_bracket) break;
        try items.append(self.arena, try self.parseExpr());
        self.skipNewlines();
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    const close = try self.expect(.r_bracket, "']'");
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = open.span.join(close.span),
        .kind = .{ .list_lit = try items.toOwnedSlice(self.arena) },
    };
    return node;
}

fn parseMapLit(self: *Parser) ParseError!*ast.Expr {
    const map_tok = self.advance(); // 'Map'
    _ = try self.expect(.l_brace, "'{'");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = true;
    defer self.allow_struct_lit = saved;

    var entries: std.ArrayListUnmanaged(ast.MapEntry) = .empty;
    while (true) {
        self.skipNewlines();
        if (self.current().kind == .r_brace) break;
        const k = try self.parseExpr();
        _ = try self.expect(.colon, "':'");
        self.skipNewlines();
        const v = try self.parseExpr();
        try entries.append(self.arena, .{ .key = k, .value = v });
        self.skipNewlines();
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    const close = try self.expect(.r_brace, "'}'");
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = map_tok.span.join(close.span),
        .kind = .{ .map_lit = try entries.toOwnedSlice(self.arena) },
    };
    return node;
}

fn parseStructLit(self: *Parser) ParseError!*ast.Expr {
    const type_tok = self.advance();
    _ = try self.expect(.l_brace, "'{'");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = true;
    defer self.allow_struct_lit = saved;

    var fields: std.ArrayListUnmanaged(ast.StructFieldInit) = .empty;
    while (true) {
        self.skipNewlines();
        if (self.current().kind == .r_brace) break;
        const fname = try self.expectFieldName();
        var val: *ast.Expr = undefined;
        if (self.current().kind == .colon) {
            _ = self.advance();
            self.skipNewlines();
            val = try self.parseExpr();
        } else {
            // Shorthand: `Rule { id, tool }`
            val = try self.arena.create(ast.Expr);
            val.* = .{ .span = fname.span, .kind = .{ .ident = self.textOf(fname) } };
        }
        try fields.append(self.arena, .{
            .span = fname.span.join(val.span),
            .name = self.textOf(fname),
            .value = val,
        });
        self.skipNewlines();
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    const close = try self.expect(.r_brace, "'}'");
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = type_tok.span.join(close.span),
        .kind = .{ .struct_lit = .{
            .type_name = self.textOf(type_tok),
            .fields = try fields.toOwnedSlice(self.arena),
        } },
    };
    return node;
}

fn parseIfExpr(self: *Parser) ParseError!*ast.Expr {
    const kw = try self.expect(.kw_if, "'if'");
    const cond = try self.parseIfCond();
    self.skipNewlines();
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = true;
    defer self.allow_struct_lit = saved;

    if (self.current().kind != .l_brace) {
        if (!parser_block_syntax.atWord(self, "then")) {
            return self.failAt(self.current().span, "expected 'then' after if condition");
        }
        return parser_block_syntax.parseIfEndExpr(self, kw.span, cond);
    }

    const then_blk = try self.parseBlock();
    self.skipNewlines();
    _ = try self.expect(.kw_else, "'else' in if expression");
    self.skipNewlines();
    const else_expr = if (self.current().kind == .kw_if)
        try parseIfExpr(self)
    else blk: {
        const eb = try self.parseBlock();
        const e = try self.arena.create(ast.Expr);
        e.* = .{ .span = eb.span, .kind = .{ .block = eb } };
        break :blk e;
    };
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = kw.span.join(else_expr.span),
        .kind = .{ .if_expr = .{
            .cond = cond,
            .then_block = then_blk,
            .else_expr = else_expr,
        } },
    };
    return node;
}

fn parseMatchArm(self: *Parser) ParseError!ast.MatchArm {
    const pat = try parseMatchPat(self);
    var alternatives: std.ArrayListUnmanaged(ast.MatchPat) = .empty;
    while (self.current().kind == .pipe) {
        _ = self.advance();
        self.skipNewlines();
        try alternatives.append(self.arena, try parseMatchPat(self));
    }
    var guard: ?*ast.Expr = null;
    if (self.current().kind == .kw_if) {
        _ = self.advance();
        self.skipNewlines();
        guard = try self.parseExpr();
    }
    _ = try self.expect(.fat_arrow, "'=>'");
    self.skipNewlines();
    const body = try self.parseExpr();
    return .{
        .span = pat.span.join(body.span),
        .pattern = pat,
        .alternatives = try alternatives.toOwnedSlice(self.arena),
        .guard = guard,
        .body = body,
    };
}

fn parseMatchExpr(self: *Parser) ParseError!*ast.Expr {
    const kw = try self.expect(.kw_match, "'match'");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = false;
    const scrutinee = self.parseExpr() catch |err| {
        self.allow_struct_lit = saved;
        return err;
    };
    self.allow_struct_lit = saved;

    self.skipNewlines();
    const braced = self.current().kind == .l_brace;
    if (!braced and !parser_block_syntax.atWord(self, "case")) {
        return self.failAt(self.current().span, "expected 'case' after match subject");
    }

    var arms: std.ArrayListUnmanaged(ast.MatchArm) = .empty;
    var close: Token = undefined;
    if (braced) {
        self.markLegacyBrace();
        _ = self.advance();
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            try arms.append(self.arena, try parseMatchArm(self));
            if (self.current().kind == .comma) _ = self.advance();
        }
        self.markLegacyBrace();
        close = try self.expect(.r_brace, "'}'");
    } else {
        while (true) {
            self.skipSeparators();
            if (parser_block_syntax.atWord(self, "case")) {
                _ = self.advance();
                self.skipNewlines();
                try arms.append(self.arena, try parseMatchArm(self));
                continue;
            }
            if (parser_block_syntax.atWord(self, "end")) {
                close = self.advance();
                break;
            }
            if (self.current().kind == .eof) {
                return self.failAt(self.current().span, "expected 'end' to close match expression");
            }
            const missing_case = switch (self.current().kind) {
                .number, .minus, .string, .kw_true, .kw_false, .kw_none, .dot, .ident, .fat_arrow, .pipe => true,
                else => false,
            };
            if (missing_case) {
                return self.failAt(self.current().span, "expected 'case' before next match arm");
            }
            return self.failAt(self.current().span, "expected 'end' to close match expression");
        }
    }
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = kw.span.join(close.span),
        .kind = .{ .match_expr = .{
            .scrutinee = scrutinee,
            .arms = try arms.toOwnedSlice(self.arena),
        } },
    };
    return node;
}

pub fn parseMatchPat(self: *Parser) ParseError!ast.MatchPat {
    const tok = self.current();
    switch (tok.kind) {
        .number => {
            _ = self.advance();
            const val = lexer.parseNumberLiteral(self.textOf(tok)) catch {
                return self.failAt(tok.span, "invalid number in match pattern");
            };
            return .{ .span = tok.span, .kind = .{ .number = val } };
        },
        .minus => {
            _ = self.advance();
            const ntok = try self.expect(.number, "number");
            const val = lexer.parseNumberLiteral(self.textOf(ntok)) catch {
                return self.failAt(ntok.span, "invalid number in match pattern");
            };
            return .{ .span = tok.span.join(ntok.span), .kind = .{ .number = -val } };
        },
        .string => {
            _ = self.advance();
            const s = try lexer.unescapeString(self.arena, self.textOf(tok));
            return .{ .span = tok.span, .kind = .{ .string = s } };
        },
        .kw_true => {
            _ = self.advance();
            return .{ .span = tok.span, .kind = .{ .bool_lit = true } };
        },
        .kw_false => {
            _ = self.advance();
            return .{ .span = tok.span, .kind = .{ .bool_lit = false } };
        },
        .kw_none => {
            _ = self.advance();
            return .{ .span = tok.span, .kind = .none_lit };
        },
        .dot => {
            _ = self.advance();
            const vtok = try self.expectIdent("variant name");
            var end_sp = vtok.span;
            var binds: []const []const u8 = &.{};
            if (self.current().kind == .l_paren) {
                binds = try parseIdentList(self);
                end_sp = self.tokens[self.pos - 1].span;
            }
            return .{
                .span = tok.span.join(end_sp),
                .kind = .{ .enum_variant = .{
                    .type_name = null,
                    .variant = self.textOf(vtok),
                    .bindings = binds,
                } },
            };
        },
        .ident => {
            const name = self.textOf(tok);
            if (std.mem.eql(u8, name, "_")) {
                _ = self.advance();
                return .{ .span = tok.span, .kind = .wildcard };
            }
            if (std.mem.eql(u8, name, "some") and self.peekKind(1) == .l_paren) {
                _ = self.advance();
                _ = self.advance();
                const btok = try self.expectIdent("binding name");
                const rp = try self.expect(.r_paren, "')'");
                return .{ .span = tok.span.join(rp.span), .kind = .{ .some_bind = self.textOf(btok) } };
            }
            if (self.peekKind(1) == .dot) {
                _ = self.advance();
                _ = self.advance();
                const vtok = try self.expectIdent("variant name");
                var end_sp = vtok.span;
                var binds: []const []const u8 = &.{};
                if (self.current().kind == .l_paren) {
                    binds = try parseIdentList(self);
                    end_sp = self.tokens[self.pos - 1].span;
                }
                return .{
                    .span = tok.span.join(end_sp),
                    .kind = .{ .enum_variant = .{
                        .type_name = name,
                        .variant = self.textOf(vtok),
                        .bindings = binds,
                    } },
                };
            }
            return self.failAt(tok.span, "expected match pattern (literal, .variant, some(x), none, or _)");
        },
        else => return self.failAt(tok.span, "expected match pattern"),
    }
}

pub fn parseIdentList(self: *Parser) ParseError![]const []const u8 {
    _ = try self.expect(.l_paren, "'('");
    var list: std.ArrayListUnmanaged([]const u8) = .empty;
    while (true) {
        self.skipNewlines();
        if (self.current().kind == .r_paren) break;
        const itok = try self.expectIdent("binding name");
        try list.append(self.arena, self.textOf(itok));
        self.skipNewlines();
        if (self.current().kind == .comma) {
            _ = self.advance();
        } else {
            break;
        }
    }
    _ = try self.expect(.r_paren, "')'");
    return list.toOwnedSlice(self.arena);
}

fn parseClosureExpr(self: *Parser) ParseError!*ast.Expr {
    const kw = try self.expect(.kw_fn, "'fn'");
    const params = try self.parseParamList();
    const ret = try self.parseOptionalReturnSig();
    self.skipNewlines();
    var body: ast.Block = undefined;
    if (self.current().kind == .fat_arrow) {
        _ = self.advance();
        self.skipNewlines();
        const e = try self.parseExpr();
        body = .{ .span = e.span, .stmts = &.{}, .tail = e };
    } else if (self.current().kind == .l_brace) {
        body = try self.parseBlock();
    } else switch (self.current().kind) {
        .comma, .r_paren, .r_bracket, .r_brace => {
            try self.diags.addErrorFmt(self.gpa, self.current().span, "expected closure body, found '{s}'", .{self.textOf(self.current())});
            return error.SyntaxError;
        },
        else => body = try parser_block_syntax.parseEndBlock(self, .{ .span = kw.span, .kind = "closure" }),
    }
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = kw.span.join(body.span),
        .kind = .{ .closure = .{
            .params = params,
            .ret = ret,
            .body = body,
        } },
    };
    return node;
}

fn isUpperIdent(name: []const u8) bool {
    return name.len > 0 and name[0] >= 'A' and name[0] <= 'Z';
}

test "closure argument without body rejects at delimiter and keeps later declaration" {
    const a = std.testing.allocator;
    const source =
        \\fn main() -> Number
        \\  f(fn(x: Number), 2)
        \\end
        \\fn after() -> Number
        \\  3
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try core.parseRecovering(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected closure body, found ','", first_err.message);
    try std.testing.expectEqual(@as(usize, std.mem.indexOf(u8, source, ", 2").?), first_err.span.start);
    var saw_after = false;
    for (parsed.program.decls) |decl| {
        switch (decl.kind) {
            .fn_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "after")) saw_after = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_after);
}
