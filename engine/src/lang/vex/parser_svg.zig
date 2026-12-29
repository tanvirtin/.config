const std = @import("std");
const core = @import("parser.zig");
const parser_expr = @import("parser_expr.zig");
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

/// Raw text mode inside `<text>` and `<tspan>`: preserves English words (including
/// `if`, `for`, `match`) verbatim while parsing `{expr}` interpolations and `<tspan>` tags.
fn parseSvgTextChildren(self: *Parser, after_gt: u32) ParseError![]const ast.SvgChild {
    var children: std.ArrayListUnmanaged(ast.SvgChild) = .empty;
    var cursor: u32 = after_gt;

    while (cursor < self.source.len) {
        const text_start = cursor;
        var ctrl_pos: ?u32 = null;
        while (cursor < self.source.len and self.source[cursor] != '<' and self.source[cursor] != '{') {
            if (self.source[cursor] == '\n') {
                var look = cursor + 1;
                while (look < self.source.len and (self.source[look] == ' ' or self.source[look] == '\t' or self.source[look] == '\r')) {
                    look += 1;
                }
                if (look < self.source.len and isSvgTextControlStart(self.source, look)) {
                    cursor = look;
                    ctrl_pos = look;
                    break;
                }
            }
            cursor += 1;
        }
        if (cursor > text_start) {
            const raw = self.source[text_start..cursor];
            // Strip indentation-only newline chunks around child tags/expressions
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

        // Advance token stream to match `cursor`
        syncTokenPosToOffset(self, cursor);

        if (ctrl_pos != null) {
            const ctrl_child = switch (self.current().kind) {
                .kw_if => try parseSvgIf(self),
                .kw_for => try parseSvgFor(self),
                .kw_match => try parseSvgMatch(self),
                else => return self.failAt(self.current().span, "expected control flow in SVG text"),
            };
            try children.append(self.arena, ctrl_child);
            cursor = ctrl_child.span.end;
            continue;
        }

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
            // Closing tag `</text>` or `</tspan>`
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
    var children: std.ArrayListUnmanaged(ast.SvgChild) = .empty;
    while (true) {
        self.skipSeparators();
        const k = self.current().kind;
        if (k == .lt_slash or k == .r_brace or k == .eof) break;
        try children.append(self.arena, try parseSvgContainerChild(self));
    }
    return children.toOwnedSlice(self.arena);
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
        .kw_if => return parseSvgIf(self),
        .kw_for => return parseSvgFor(self),
        .kw_match => return parseSvgMatch(self),
        else => {
            try self.diags.addErrorFmt(self.gpa, tok.span, "expected SVG tag, 'if', 'for', 'match', or '{{expr}}' inside container, found '{s}'", .{
                self.textOf(tok),
            });
            return error.SyntaxError;
        },
    }
}

fn parseSvgIf(self: *Parser) ParseError!ast.SvgChild {
    const kw = try self.expect(.kw_if, "'if'");
    const cond = try self.parseIfCond();
    self.skipNewlines();
    _ = try self.expect(.l_brace, "'{'");
    const then_ch = try parseSvgContainerChildren(self);
    var end_sp = (try self.expect(.r_brace, "'}'")).span;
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
            _ = try self.expect(.l_brace, "'{'");
            else_ch = try parseSvgContainerChildren(self);
            end_sp = (try self.expect(.r_brace, "'}'")).span;
        }
    }
    return .{
        .span = kw.span.join(end_sp),
        .kind = .{ .svg_if = .{
            .cond = cond,
            .then_children = then_ch,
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
    _ = try self.expect(.l_brace, "'{'");
    const ch = try parseSvgContainerChildren(self);
    const close = try self.expect(.r_brace, "'}'");
    return .{
        .span = kw.span.join(close.span),
        .kind = .{ .svg_for = .{
            .var_a = self.textOf(var_a),
            .var_b = var_b,
            .iter = iter,
            .key_expr = key_expr,
            .children = ch,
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
    _ = try self.expect(.l_brace, "'{'");

    var arms: std.ArrayListUnmanaged(ast.SvgMatchArm) = .empty;
    while (true) {
        self.skipSeparators();
        if (self.current().kind == .r_brace) break;
        const pat = try parser_expr.parseMatchPat(self);
        _ = try self.expect(.fat_arrow, "'=>'");
        self.skipNewlines();
        var arm_ch: []const ast.SvgChild = &.{};
        var arm_end = pat.span;
        if (self.current().kind == .l_brace) {
            _ = self.advance();
            arm_ch = try parseSvgContainerChildren(self);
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
    const close = try self.expect(.r_brace, "'}'");
    return .{
        .span = kw.span.join(close.span),
        .kind = .{ .svg_match = .{
            .scrutinee = scrutinee,
            .arms = try arms.toOwnedSlice(self.arena),
        } },
    };
}

fn isSvgTextControlStart(source: []const u8, pos: u32) bool {
    const rest = source[pos..];
    const kw_len: usize = if (std.mem.startsWith(u8, rest, "if ") or std.mem.startsWith(u8, rest, "if\t"))
        2
    else if (std.mem.startsWith(u8, rest, "for ") or std.mem.startsWith(u8, rest, "for\t"))
        3
    else if (std.mem.startsWith(u8, rest, "match ") or std.mem.startsWith(u8, rest, "match\t"))
        5
    else
        return false;

    var i: usize = kw_len;
    while (i < rest.len and (rest[i] == ' ' or rest[i] == '\t')) : (i += 1) {}
    if (i >= rest.len or rest[i] == '{' or rest[i] == '\n') return false;
    while (i < rest.len and rest[i] != '\n') : (i += 1) {
        if (rest[i] == '{') return true;
        if (rest[i] == '<') return false;
    }
    return false;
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
