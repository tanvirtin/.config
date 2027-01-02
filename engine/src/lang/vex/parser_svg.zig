const std = @import("std");
const core = @import("parser.zig");
const parser_expr = @import("parser_expr.zig");
const block_syntax = @import("parser_block_syntax.zig");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

const Parser = core.Parser;
const ParseError = core.ParseError;
const Span = core.Span;
const Token = core.Token;
const Kind = core.Kind;

fn parseSvgTagName(self: *Parser) ParseError!struct { name: []const u8, span: Span } {
    const first = self.advance();
    if (first.kind != .ident and first.kind != .kw_use and first.kind != .kw_view) {
        return self.failAt(first.span, "expected SVG tag name");
    }
    const start_off = first.span.start;
    var end_off = first.span.end;
    while (self.current().kind == .minus and self.current().span.start == end_off) {
        _ = self.advance();
        const seg = self.advance();
        end_off = seg.span.end;
    }
    const sp: Span = .{ .start = start_off, .end = end_off };
    return .{ .name = sp.slice(self.source), .span = sp };
}

fn parseSvgAttrName(self: *Parser) ParseError!struct { name: []const u8, span: Span } {
    const first = self.advance();
    if (first.kind != .ident and first.kind != .kw_on and first.kind != .kw_key and
        first.kind != .kw_in and first.kind != .kw_as and first.kind != .kw_use)
    {
        return self.failAt(first.span, "expected SVG attribute name");
    }
    const start_off = first.span.start;
    var end_off = first.span.end;
    while ((self.current().kind == .minus or self.current().kind == .colon) and
        self.current().span.start == end_off)
    {
        _ = self.advance();
        const seg = self.advance();
        end_off = seg.span.end;
    }
    const sp: Span = .{ .start = start_off, .end = end_off };
    return .{ .name = sp.slice(self.source), .span = sp };
}

pub fn parseSvgNode(self: *Parser) ParseError!*ast.Expr {
    const first = self.pos;
    const node = try parseSvgElement(self);
    self.tokens[first].role = .svg_open;
    self.tokens[self.pos - 1].role = .svg_close;
    return node;
}

pub fn parseSvgElement(self: *Parser) ParseError!*ast.Expr {
    const open_lt = try self.expect(.lt, "'<'");
    if (self.current().kind == .gt) {
        _ = self.advance();
        const children = try parseSvgContainerChildren(self);
        _ = try self.expect(.lt_slash, "'</'");
        const close_gt = try self.expect(.gt, "'>'");
        const node = try self.arena.create(ast.Expr);
        node.* = .{
            .span = open_lt.span.join(close_gt.span),
            .kind = .{ .svg_elem = .{
                .tag = "fragment",
                .attrs = &.{},
                .children = children,
            } },
        };
        return node;
    }
    const tag = try parseSvgTagName(self);
    var attrs: std.ArrayListUnmanaged(ast.SvgAttr) = .empty;

    while (true) {
        self.skipNewlines();
        if (self.current().kind == .slash_gt or self.current().kind == .gt or self.current().kind == .eof) break;
        const aname = try parseSvgAttrName(self);
        var aval: ast.SvgAttrVal = .bool_true;
        var end_sp = aname.span;
        if (self.current().kind == .eq) {
            _ = self.advance();
            if (self.current().kind == .string) {
                const stok = self.advance();
                const s = try lexer.unescapeString(self.arena, self.textOf(stok));
                aval = .{ .string = s };
                end_sp = stok.span;
            } else if (self.current().kind == .l_brace) {
                if (std.mem.startsWith(u8, aname.name, "on:")) {
                    const saved = self.allow_struct_lit;
                    self.allow_struct_lit = true;
                    const blk = self.parseBlock() catch |err| {
                        self.allow_struct_lit = saved;
                        return err;
                    };
                    self.allow_struct_lit = saved;
                    aval = .{ .handler = blk };
                    end_sp = blk.span;
                } else {
                    _ = self.advance(); // '{'
                    const saved = self.allow_struct_lit;
                    self.allow_struct_lit = true;
                    self.skipNewlines();
                    const e = self.parseExpr() catch |err| {
                        self.allow_struct_lit = saved;
                        return err;
                    };
                    self.allow_struct_lit = saved;
                    self.skipNewlines();
                    const rb = try self.expect(.r_brace, "'}'");
                    aval = .{ .expr = e };
                    end_sp = rb.span;
                }
            } else {
                return self.failAt(self.current().span, "expected string or '{expr}' attribute value");
            }
        }
        try attrs.append(self.arena, .{
            .span = aname.span.join(end_sp),
            .name = aname.name,
            .value = aval,
        });
    }

    if (self.current().kind == .slash_gt) {
        const close_tok = self.advance();
        const node = try self.arena.create(ast.Expr);
        node.* = .{
            .span = open_lt.span.join(close_tok.span),
            .kind = .{ .svg_elem = .{
                .tag = tag.name,
                .attrs = try attrs.toOwnedSlice(self.arena),
                .children = &.{},
            } },
        };
        return node;
    }

    const open_gt = try self.expect(.gt, "'>'");
    const is_text_tag = std.mem.eql(u8, tag.name, "text") or std.mem.eql(u8, tag.name, "tspan");
    const children = if (is_text_tag)
        try parseSvgTextChildren(self, open_gt.span.end)
    else
        try parseSvgContainerChildren(self);

    _ = try self.expect(.lt_slash, "'</'");
    const close_tag = try parseSvgTagName(self);
    if (!std.mem.eql(u8, close_tag.name, tag.name)) {
        try self.diags.addErrorFmt(self.gpa, close_tag.span, "mismatched closing tag '</{s}>', expected '</{s}>'", .{
            close_tag.name,
            tag.name,
        });
        return error.SyntaxError;
    }
    const close_gt = try self.expect(.gt, "'>'");
    const node = try self.arena.create(ast.Expr);
    node.* = .{
        .span = open_lt.span.join(close_gt.span),
        .kind = .{ .svg_elem = .{
            .tag = tag.name,
            .attrs = try attrs.toOwnedSlice(self.arena),
            .children = children,
        } },
    };
    return node;
}

const ChildStop = struct {
    require_end: bool = false,
    allow_else: bool = false,
};
const StopKind = enum { end_word, else_word, closing_tag, r_brace, eof };
const ChildBody = struct {
    children: []const ast.SvgChild,
    stop: StopKind,
};

fn isElseWord(self: *const Parser) bool {
    return self.current().kind == .kw_else or block_syntax.atWord(self, "else");
}

/// Raw text mode inside `<text>` and `<tspan>`: preserves every word (including
/// `if`, `for`, `match`, `end`, `else`) verbatim while parsing `{expr}`
/// interpolations and nested tags. Control flow lives in container tags or
/// inside `{expr}` fragments.
fn parseSvgTextChildren(self: *Parser, after_gt: u32) ParseError![]const ast.SvgChild {
    var children: std.ArrayListUnmanaged(ast.SvgChild) = .empty;
    var cursor: u32 = after_gt;

    while (cursor < self.source.len) {
        const text_start = cursor;
        while (cursor < self.source.len and self.source[cursor] != '<' and self.source[cursor] != '{') {
            cursor += 1;
        }
        if (cursor > text_start) {
            const raw = self.source[text_start..cursor];
            if (!isWhitespaceOnlyNewline(raw)) {
                const clean = trimSvgTextEdgeNewlines(raw);
                if (clean.len > 0) {
                    try children.append(self.arena, .{
                        .span = .{ .start = text_start, .end = cursor },
                        .kind = .{ .text = clean },
                    });
                }
            }
        }
        if (cursor >= self.source.len) break;

        syncTokenPosToOffset(self, cursor);

        if (self.source[cursor] == '{') {
            const lb = try self.expect(.l_brace, "'{'");
            const saved = self.allow_struct_lit;
            self.allow_struct_lit = true;
            self.skipNewlines();
            const e = self.parseExpr() catch |err| {
                self.allow_struct_lit = saved;
                return err;
            };
            self.allow_struct_lit = saved;
            self.skipNewlines();
            const rb = try self.expect(.r_brace, "'}'");
            try children.append(self.arena, .{
                .span = lb.span.join(rb.span),
                .kind = .{ .expr = e },
            });
            cursor = rb.span.end;
        } else if (cursor + 1 < self.source.len and self.source[cursor + 1] == '/') {
            break;
        } else {
            const child_node = try parseSvgNode(self);
            try children.append(self.arena, .{
                .span = child_node.span,
                .kind = .{ .node = child_node },
            });
            cursor = child_node.span.end;
        }
    }
    syncTokenPosToOffset(self, cursor);
    return children.toOwnedSlice(self.arena);
}

fn syncTokenPosToOffset(self: *Parser, offset: u32) void {
    while (self.pos < self.tokens.len - 1 and self.tokens[self.pos].span.start < offset) {
        self.pos += 1;
    }
}

/// Structural container mode inside `<svg>`, `<g>`, `<defs>`, `<clipPath>`:
/// zero raw text ambiguity; allows child SVG tags, `if`, `for ... [key ...]`, `match`, and `{expr}`.
fn parseSvgContainerChildren(self: *Parser) ParseError![]const ast.SvgChild {
    const body = try parseSvgContainerBody(self, .{});
    return body.children;
}

fn parseSvgContainerBody(self: *Parser, stop: ChildStop) ParseError!ChildBody {
    var children: std.ArrayListUnmanaged(ast.SvgChild) = .empty;
    while (true) {
        self.skipSeparators();
        const k = self.current().kind;
        if (k == .lt_slash) {
            return .{ .children = try children.toOwnedSlice(self.arena), .stop = .closing_tag };
        }
        if (k == .r_brace) {
            return .{ .children = try children.toOwnedSlice(self.arena), .stop = .r_brace };
        }
        if (k == .eof) {
            return .{ .children = try children.toOwnedSlice(self.arena), .stop = .eof };
        }
        if (stop.require_end and block_syntax.isEndWord(self)) {
            return .{ .children = try children.toOwnedSlice(self.arena), .stop = .end_word };
        }
        if (stop.allow_else and isElseWord(self)) {
            return .{ .children = try children.toOwnedSlice(self.arena), .stop = .else_word };
        }
        try children.append(self.arena, try parseSvgContainerChild(self));
    }
}

fn parseSvgContainerChild(self: *Parser) ParseError!ast.SvgChild {
    const tok = self.current();
    switch (tok.kind) {
        .lt => {
            const node = try parseSvgNode(self);
            return .{ .span = node.span, .kind = .{ .node = node } };
        },
        .l_brace => {
            const lb = self.advance();
            const saved = self.allow_struct_lit;
            self.allow_struct_lit = true;
            self.skipNewlines();
            const e = self.parseExpr() catch |err| {
                self.allow_struct_lit = saved;
                return err;
            };
            self.allow_struct_lit = saved;
            self.skipNewlines();
            const rb = try self.expect(.r_brace, "'}'");
            return .{ .span = lb.span.join(rb.span), .kind = .{ .expr = e } };
        },
        .kw_if, .kw_for, .kw_match => return parseSvgControl(self),
        else => {
            try self.diags.addErrorFmt(self.gpa, tok.span, "expected SVG tag, 'if', 'for', 'match', or '{{expr}}' inside container, found '{s}'", .{
                self.textOf(tok),
            });
            return error.SyntaxError;
        },
    }
}

fn parseSvgControl(self: *Parser) ParseError!ast.SvgChild {
    return switch (self.current().kind) {
        .kw_if => parseSvgIf(self),
        .kw_for => parseSvgFor(self),
        .kw_match => parseSvgMatch(self),
        else => return self.failAt(self.current().span, "expected SVG control flow"),
    };
}

fn parseLegacySvgGroup(self: *Parser) ParseError!struct { children: []const ast.SvgChild, span: Span } {
    self.markLegacyBrace();
    _ = try self.expect(.l_brace, "'{'");
    const body = try parseSvgContainerBody(self, .{});
    self.markLegacyBrace();
    const close = try self.expect(.r_brace, "'}'");
    return .{ .children = body.children, .span = close.span };
}

fn parseSvgIf(self: *Parser) ParseError!ast.SvgChild {
    const kw = try self.expect(.kw_if, "'if'");
    const cond = try self.parseIfCond();
    self.skipNewlines();
    if (self.current().kind == .l_brace) return parseLegacySvgIf(self, kw, cond);
    _ = try block_syntax.expectWord(self, "then", "after 'if' condition");
    const opener = block_syntax.Opener{ .span = kw.span, .kind = "if" };
    const first = try parseSvgContainerBody(self, .{ .require_end = true, .allow_else = true });
    var end_sp: Span = undefined;
    var else_ch: []const ast.SvgChild = &.{};
    if (first.stop == .else_word) {
        _ = self.advance();
        const second = try parseSvgContainerBody(self, .{ .require_end = true });
        if (second.stop != .end_word) return block_syntax.failMissingEnd(self, opener);
        end_sp = self.advance().span;
        else_ch = second.children;
    } else if (first.stop == .end_word) {
        end_sp = self.advance().span;
    } else {
        return block_syntax.failMissingEnd(self, opener);
    }
    return .{
        .span = kw.span.join(end_sp),
        .kind = .{ .svg_if = .{
            .cond = cond,
            .then_children = first.children,
            .else_children = else_ch,
        } },
    };
}

fn parseLegacySvgIf(self: *Parser, kw: Token, cond: ast.IfCond) ParseError!ast.SvgChild {
    const then_group = try parseLegacySvgGroup(self);
    var end_sp = then_group.span;
    var else_ch: []const ast.SvgChild = &.{};

    if (self.peekNonNewlineKind(0) == .kw_else) {
        self.skipNewlines();
        _ = self.advance();
        self.skipNewlines();
        if (self.current().kind == .kw_if) {
            const nested = try parseSvgIf(self);
            end_sp = nested.span;
            else_ch = try self.arena.dupe(ast.SvgChild, &.{nested});
        } else {
            const else_group = try parseLegacySvgGroup(self);
            else_ch = else_group.children;
            end_sp = else_group.span;
        }
    }
    return .{
        .span = kw.span.join(end_sp),
        .kind = .{ .svg_if = .{
            .cond = cond,
            .then_children = then_group.children,
            .else_children = else_ch,
        } },
    };
}

fn parseSvgFor(self: *Parser) ParseError!ast.SvgChild {
    const kw = try self.expect(.kw_for, "'for'");
    const var_a = try self.expectIdent("loop variable");
    var var_b: ?[]const u8 = null;
    if (self.current().kind == .comma) {
        _ = self.advance();
        var_b = self.textOf(try self.expectIdent("second loop variable"));
    }
    _ = try self.expect(.kw_in, "'in'");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = false;
    const iter = self.parseExpr() catch |err| {
        self.allow_struct_lit = saved;
        return err;
    };
    var key_expr: ?*ast.Expr = null;
    if (self.current().kind == .kw_key) {
        _ = self.advance();
        key_expr = self.parseExpr() catch |err| {
            self.allow_struct_lit = saved;
            return err;
        };
    }
    self.allow_struct_lit = saved;
    self.skipNewlines();
    if (self.current().kind == .l_brace) {
        const group = try parseLegacySvgGroup(self);
        return .{
            .span = kw.span.join(group.span),
            .kind = .{ .svg_for = .{
                .var_a = self.textOf(var_a),
                .var_b = var_b,
                .iter = iter,
                .key_expr = key_expr,
                .children = group.children,
            } },
        };
    }
    _ = try block_syntax.expectWord(self, "do", "after 'for' iterable");
    const opener = block_syntax.Opener{ .span = kw.span, .kind = "for" };
    const body = try parseSvgContainerBody(self, .{ .require_end = true });
    if (body.stop != .end_word) return block_syntax.failMissingEnd(self, opener);
    const close = self.advance();
    return .{
        .span = kw.span.join(close.span),
        .kind = .{ .svg_for = .{
            .var_a = self.textOf(var_a),
            .var_b = var_b,
            .iter = iter,
            .key_expr = key_expr,
            .children = body.children,
        } },
    };
}

fn parseSvgMatch(self: *Parser) ParseError!ast.SvgChild {
    const kw = try self.expect(.kw_match, "'match'");
    const saved = self.allow_struct_lit;
    self.allow_struct_lit = false;
    const scrutinee = self.parseExpr() catch |err| {
        self.allow_struct_lit = saved;
        return err;
    };
    self.allow_struct_lit = saved;
    self.skipNewlines();

    var arms: std.ArrayListUnmanaged(ast.SvgMatchArm) = .empty;
    if (self.current().kind == .l_brace) {
        self.markLegacyBrace();
        _ = self.advance();
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const pat = try parser_expr.parseMatchPat(self);
            _ = try self.expect(.fat_arrow, "'=>'");
            self.skipNewlines();
            var arm_ch: []const ast.SvgChild = &.{};
            var arm_end = pat.span;
            if (self.current().kind == .l_brace) {
                self.markLegacyBrace();
                _ = self.advance();
                arm_ch = try parseSvgContainerChildren(self);
                self.markLegacyBrace();
                arm_end = (try self.expect(.r_brace, "'}'")).span;
            } else {
                const node = try parseSvgNode(self);
                arm_end = node.span;
                arm_ch = try self.arena.dupe(ast.SvgChild, &.{.{ .span = node.span, .kind = .{ .node = node } }});
            }
            try arms.append(self.arena, .{
                .span = pat.span.join(arm_end),
                .pattern = pat,
                .children = arm_ch,
            });
            if (self.current().kind == .comma) _ = self.advance();
        }
        self.markLegacyBrace();
        const close = try self.expect(.r_brace, "'}'");
        return .{
            .span = kw.span.join(close.span),
            .kind = .{ .svg_match = .{
                .scrutinee = scrutinee,
                .arms = try arms.toOwnedSlice(self.arena),
            } },
        };
    }

    const opener = block_syntax.Opener{ .span = kw.span, .kind = "match" };
    var close_tok: Token = undefined;
    while (true) {
        self.skipSeparators();
        if (block_syntax.isEndWord(self)) {
            close_tok = self.advance();
            break;
        }
        if (block_syntax.atWord(self, "case")) {
            _ = self.advance();
            self.skipNewlines();
            try arms.append(self.arena, try parseSvgCaseArm(self));
            continue;
        }
        if (self.current().kind == .lt_slash or self.current().kind == .r_brace or self.current().kind == .eof) {
            return block_syntax.failMissingEnd(self, opener);
        }
        return self.failAt(self.current().span, "expected 'case' or 'end' to close match");
    }
    return .{
        .span = kw.span.join(close_tok.span),
        .kind = .{ .svg_match = .{
            .scrutinee = scrutinee,
            .arms = try arms.toOwnedSlice(self.arena),
        } },
    };
}

fn parseSvgCaseArm(self: *Parser) ParseError!ast.SvgMatchArm {
    const pat = try parser_expr.parseMatchPat(self);
    _ = try self.expect(.fat_arrow, "'=>'");
    self.skipNewlines();
    var arm_ch: []const ast.SvgChild = &.{};
    var arm_end = pat.span;
    if (block_syntax.atWord(self, "do")) {
        _ = self.advance();
        const opener = block_syntax.Opener{ .span = pat.span, .kind = "match arm" };
        const body = try parseSvgContainerBody(self, .{ .require_end = true });
        if (body.stop != .end_word) return block_syntax.failMissingEnd(self, opener);
        const close = self.advance();
        arm_end = close.span;
        arm_ch = body.children;
    } else {
        const node = try parseSvgNode(self);
        arm_end = node.span;
        arm_ch = try self.arena.dupe(ast.SvgChild, &.{.{ .span = node.span, .kind = .{ .node = node } }});
    }
    return .{
        .span = pat.span.join(arm_end),
        .pattern = pat,
        .children = arm_ch,
    };
}

fn isWhitespaceOnlyNewline(s: []const u8) bool {
    var has_nl = false;
    for (s) |ch| {
        if (ch == '\n' or ch == '\r') {
            has_nl = true;
        } else if (ch != ' ' and ch != '\t') {
            return false;
        }
    }
    return has_nl;
}

fn trimSvgTextEdgeNewlines(s: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = s.len;
    var head: usize = 0;
    while (head < end and (s[head] == ' ' or s[head] == '\t' or s[head] == '\r')) head += 1;
    if (head < end and s[head] == '\n') {
        head += 1;
        while (head < end and (s[head] == ' ' or s[head] == '\t')) head += 1;
        start = head;
    }
    if (start == end) return s[0..0];
    var tail = end;
    while (tail > start and (s[tail - 1] == ' ' or s[tail - 1] == '\t' or s[tail - 1] == '\r')) tail -= 1;
    if (tail > start and s[tail - 1] == '\n') {
        end = tail - 1;
    }
    return s[start..end];
}
