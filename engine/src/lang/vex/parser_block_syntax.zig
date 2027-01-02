const std = @import("std");
const core = @import("parser.zig");
const ast = @import("ast.zig");
const diagnostic = @import("diagnostic.zig");

const Parser = core.Parser;
const ParseError = core.ParseError;
const Span = core.Span;
const Token = core.Token;
const Kind = core.Kind;

const Stop = union(enum) {
    r_brace,
    words: []const []const u8,
};

const end_words = [_][]const u8{"end"};
const if_stop_words = [_][]const u8{ "else", "elseif", "end" };
const else_stop_words = [_][]const u8{ "elseif", "else", "end" };

pub const Opener = struct {
    span: Span,
    kind: []const u8,
    name: ?[]const u8 = null,
};

pub fn atWord(self: *const Parser, word: []const u8) bool {
    const tok = self.current();
    return tok.kind == .ident and std.mem.eql(u8, self.textOf(tok), word);
}

pub fn isEndWord(self: *const Parser) bool {
    return atWord(self, "end");
}

pub fn atEnd(self: *const Parser) bool {
    if (self.end_block_depth == 0) return false;
    return isEndWord(self);
}

pub fn atStatementEnd(self: *const Parser) bool {
    return switch (self.current().kind) {
        .newline, .semicolon, .r_brace, .eof => true,
        .kw_else => self.end_block_depth > 0,
        else => atEnd(self) or (self.end_block_depth > 0 and atWord(self, "elseif")),
    };
}

pub fn failMissingEnd(self: *Parser, opener: Opener) ParseError {
    const tok = self.current();
    const found = if (tok.kind == .eof) "end of file" else self.textOf(tok);
    if (opener.name) |name| {
        try self.diags.addErrorFmt(self.gpa, tok.span, "expected 'end' to close {s} '{s}', found {s}", .{ opener.kind, name, found });
    } else {
        try self.diags.addErrorFmt(self.gpa, tok.span, "expected 'end' to close {s}, found {s}", .{ opener.kind, found });
    }
    return error.SyntaxError;
}

pub fn expectWord(self: *Parser, word: []const u8, context: []const u8) ParseError!Token {
    if (atWord(self, word)) return self.advance();
    const tok = self.current();
    try self.diags.addErrorFmt(self.gpa, tok.span, "expected '{s}' {s}, found '{s}'", .{
        word,
        context,
        self.textOf(tok),
    });
    return error.SyntaxError;
}

pub fn expectEndWord(self: *Parser, opener: Opener) ParseError!Token {
    if (isEndWord(self)) return self.advance();
    return failMissingEnd(self, opener);
}

fn atStopWord(self: *const Parser, words: []const []const u8) bool {
    const tok = self.current();
    if (tok.kind == .kw_else) {
        for (words) |word| {
            if (std.mem.eql(u8, word, "else")) return true;
        }
        return false;
    }
    if (tok.kind != .ident) return false;
    const text = self.textOf(tok);
    for (words) |word| {
        if (std.mem.eql(u8, text, word)) return true;
    }
    return false;
}

fn usesWords(stop: Stop) bool {
    return switch (stop) {
        .words => true,
        .r_brace => false,
    };
}

fn isDeclarationBoundary(k: Kind) bool {
    return Parser.isDeclStart(k) and !Parser.isStmtStart(k);
}

fn atClose(self: *const Parser, stop: Stop) bool {
    return switch (stop) {
        .r_brace => self.current().kind == .r_brace or self.current().kind == .eof,
        .words => |words| self.current().kind == .eof or atStopWord(self, words),
    };
}

fn synchronizeStmt(self: *Parser, start_pos: usize, stop: Stop) void {
    const closable = switch (stop) {
        .r_brace => self.current().kind == .r_brace,
        .words => |words| atStopWord(self, words),
    };
    if (self.pos <= start_pos and self.current().kind != .eof and !closable) {
        _ = self.advance();
    }
    while (self.current().kind != .eof and self.current().kind != .r_brace) {
        const k = self.current().kind;
        switch (stop) {
            .words => |words| {
                if (atStopWord(self, words)) break;
            },
            .r_brace => {},
        }
        if (k == .semicolon or k == .newline) {
            _ = self.advance();
            break;
        }
        if (Parser.isStmtStart(k) or Parser.isDeclStart(k)) break;
        _ = self.advance();
    }
}

fn parseBody(self: *Parser, stop: Stop, opener: Opener) ParseError!ast.Block {
    var open_tok: ?Token = null;
    if (usesWords(stop)) {
        self.end_block_depth += 1;
    } else {
        self.markLegacyBrace();
        open_tok = try self.expect(.l_brace, "'{'");
    }
    defer {
        switch (stop) {
            .words => self.end_block_depth -= 1,
            .r_brace => {},
        }
    }

    var stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
    var tail: ?*ast.Expr = null;
    var recovery_errors: usize = 0;
    var first_span: ?Span = null;

    while (true) {
        self.skipSeparators();
        if (atClose(self, stop)) break;
        if (usesWords(stop) and isDeclarationBoundary(self.current().kind)) {
            return failMissingEnd(self, opener);
        }
        if (first_span == null) first_span = self.current().span;
        const start_pos = self.pos;
        const start_span = self.current().span;
        const s = self.parseStmt() catch |err| switch (err) {
            error.SyntaxError => {
                try stmts.append(self.arena, .{ .span = start_span, .kind = .invalid });
                recovery_errors += 1;
                if (recovery_errors >= core.max_recovery_errors) break;
                synchronizeStmt(self, start_pos, stop);
                continue;
            },
            error.OutOfMemory => return error.OutOfMemory,
        };
        if (self.pos == start_pos and !atClose(self, stop)) {
            try stmts.append(self.arena, .{ .span = start_span, .kind = .invalid });
            recovery_errors += 1;
            if (recovery_errors >= core.max_recovery_errors) break;
            _ = self.advance();
            continue;
        }
        const had_semi = self.current().kind == .semicolon;
        self.skipSeparators();

        if (atClose(self, stop) and !had_semi) {
            switch (s.kind) {
                .expr_stmt => |e| {
                    tail = e;
                    break;
                },
                else => try stmts.append(self.arena, s),
            }
        } else {
            try stmts.append(self.arena, s);
        }
    }

    const owned = try stmts.toOwnedSlice(self.arena);
    switch (stop) {
        .r_brace => {
            self.markLegacyBrace();
            const close_tok = try self.expect(.r_brace, "'}'");
            return .{
                .span = open_tok.?.span.join(close_tok.span),
                .stmts = owned,
                .tail = tail,
            };
        },
        .words => |words| {
            if (!atStopWord(self, words)) return failMissingEnd(self, opener);
            const stop_tok = self.current();
            const body_start = first_span orelse stop_tok.span;
            const body_end = if (first_span != null and self.pos > 0) self.tokens[self.pos - 1].span else stop_tok.span;
            return .{
                .span = body_start.join(body_end),
                .stmts = owned,
                .tail = tail,
            };
        },
    }
}

pub fn parseBracedBlock(self: *Parser) ParseError!ast.Block {
    return parseBody(self, Stop.r_brace, .{ .span = self.current().span, .kind = "block" });
}

pub fn parseBranchBlock(self: *Parser, opener: Opener) ParseError!ast.Block {
    return parseBody(self, Stop{ .words = if_stop_words[0..] }, opener);
}

pub fn parseEndBlock(self: *Parser, opener: Opener) ParseError!ast.Block {
    var blk = try parseBody(self, Stop{ .words = end_words[0..] }, opener);
    if (!isEndWord(self)) return failMissingEnd(self, opener);
    const end_tok = self.advance();
    blk.span = blk.span.join(end_tok.span);
    return blk;
}

pub fn parseFunctionBlock(self: *Parser, opener_span: Span, name: []const u8) ParseError!ast.Block {
    if (self.current().kind == .l_brace) return parseBracedBlock(self);
    return parseEndBlock(self, .{ .span = opener_span, .kind = "function", .name = name });
}

fn ifExprFromBranches(
    self: *Parser,
    span: Span,
    cond: ast.IfCond,
    then_blk: ast.Block,
    else_branch: ?ast.ElseBranch,
) ParseError!ast.Stmt {
    if (else_branch) |eb| {
        if (then_blk.tail != null) {
            if (try self.elseBranchToExpr(eb)) |else_e| {
                const expr_node = try self.arena.create(ast.Expr);
                expr_node.* = .{
                    .span = span,
                    .kind = .{ .if_expr = .{
                        .cond = cond,
                        .then_block = then_blk,
                        .else_expr = else_e,
                    } },
                };
                return .{
                    .span = span,
                    .kind = .{ .expr_stmt = expr_node },
                };
            }
        }
    }
    return .{
        .span = span,
        .kind = .{ .if_stmt = .{
            .cond = cond,
            .then_block = then_blk,
            .else_branch = else_branch,
        } },
    };
}

fn parseIfEndBranch(self: *Parser, start: Span, cond: ast.IfCond) ParseError!ast.Stmt {
    _ = try expectWord(self, "then", "after 'if' condition");
    const then_blk = try parseBranchBlock(self, .{ .span = start, .kind = "if" });
    var end_sp = then_blk.span;
    var else_branch: ?ast.ElseBranch = null;

    if (atWord(self, "elseif")) {
        const etok = self.advance();
        const nested = try self.arena.create(ast.Stmt);
        const elseif_cond = try self.parseIfCond();
        nested.* = try parseIfEndBranch(self, etok.span, elseif_cond);
        end_sp = nested.span;
        else_branch = .{ .else_if = nested };
    } else if (self.current().kind == .kw_else) {
        _ = self.advance();
        const eb = try parseBody(self, Stop{ .words = else_stop_words[0..] }, .{ .span = start, .kind = "if" });
        if (atWord(self, "elseif")) return self.failAt(self.current().span, "'elseif' must appear before 'else'");
        if (self.current().kind == .kw_else) return self.failAt(self.current().span, "unexpected 'else' after 'else'");
        end_sp = eb.span;
        else_branch = .{ .block = eb };
    }

    return ifExprFromBranches(self, start.join(end_sp), cond, then_blk, else_branch);
}

pub fn parseCanonicalIf(self: *Parser, start: Span, cond: ast.IfCond) ParseError!ast.Stmt {
    var stmt = try parseIfEndBranch(self, start, cond);
    if (!isEndWord(self)) return failMissingEnd(self, .{ .span = start, .kind = "if" });
    const end_tok = self.advance();
    stmt.span = start.join(end_tok.span);
    switch (stmt.kind) {
        .expr_stmt => |expr| expr.span = stmt.span,
        else => {},
    }
    return stmt;
}

pub fn parseIfEndExpr(self: *Parser, start: Span, cond: ast.IfCond) ParseError!*ast.Expr {
    const stmt = try parseCanonicalIf(self, start, cond);
    return switch (stmt.kind) {
        .expr_stmt => |e| e,
        else => self.failAt(stmt.span, "if expression requires both branches to yield a value"),
    };
}

pub fn parseWhileEnd(self: *Parser, start: Span, cond: *ast.Expr) ParseError!ast.Stmt {
    _ = try expectWord(self, "do", "after 'while' condition");
    const body = try parseEndBlock(self, .{ .span = start, .kind = "while" });
    return .{
        .span = start.join(body.span),
        .kind = .{ .while_stmt = .{ .cond = cond, .body = body } },
    };
}

pub fn parseForEnd(self: *Parser, start: Span, var_a: []const u8, var_b: ?[]const u8, iter: *ast.Expr) ParseError!ast.Stmt {
    _ = try expectWord(self, "do", "after 'for' iterable");
    const body = try parseEndBlock(self, .{ .span = start, .kind = "for" });
    return .{
        .span = start.join(body.span),
        .kind = .{ .for_stmt = .{
            .var_a = var_a,
            .var_b = var_b,
            .iter = iter,
            .body = body,
        } },
    };
}

fn parseTestSource(alloc: std.mem.Allocator, source: []const u8, diags: *diagnostic.Bag) !ast.ParsedAst {
    return core.parseRecovering(alloc, source, diags);
}

fn firstFn(parsed: ast.ParsedAst) !ast.FnDecl {
    for (parsed.program.decls) |decl| {
        switch (decl.kind) {
            .fn_decl => |fd| return fd,
            else => {},
        }
    }
    return error.MissingFunction;
}

test "canonical end function body supplies its final expression" {
    const a = std.testing.allocator;
    const source =
        \\fn answer() -> Number
        \\  41 + 1
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqualStrings("answer", fd.name);
    try std.testing.expectEqual(@as(usize, 0), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail != null);
    try std.testing.expectEqual(source.len, fd.body.span.end);
    try std.testing.expectEqualStrings("end", source[fd.body.span.end - 3 .. fd.body.span.end]);
    try std.testing.expectEqual(@as(usize, 0), parsed.program.decls[0].span.start);
}

test "end function body keeps statements and explicit return" {
    const a = std.testing.allocator;
    const source =
        \\fn cycle(id: Text) -> Bool
        \\  let found = lookup(id)
        \\  if found { return true }
        \\  return false
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 3), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail == null);
}

test "empty end function body and same line body" {
    const a = std.testing.allocator;
    const empty_src = "fn nothing() -> Void\nend";
    var empty_diags = diagnostic.Bag{};
    defer empty_diags.deinit(a);
    var empty_parsed = try parseTestSource(a, empty_src, &empty_diags);
    defer empty_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), empty_diags.items.items.len);
    const empty_fd = try firstFn(empty_parsed);
    try std.testing.expect(empty_fd.body.stmts.len == 0);
    try std.testing.expect(empty_fd.body.tail == null);

    const inline_src = "fn answer() -> Number 7 end";
    var inline_diags = diagnostic.Bag{};
    defer inline_diags.deinit(a);
    var inline_parsed = try parseTestSource(a, inline_src, &inline_diags);
    defer inline_parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), inline_diags.items.items.len);
    const inline_fd = try firstFn(inline_parsed);
    try std.testing.expect(inline_fd.body.tail != null);
}

test "brace function bodies remain supported for migration" {
    const a = std.testing.allocator;
    const source = "fn double(x: Number) -> Number { x * 2 }";
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expect(fd.body.tail != null);
    try std.testing.expectEqualStrings("{ x * 2 }", source[fd.body.span.start..fd.body.span.end]);
}

test "end stays contextual outside new blocks" {
    const a = std.testing.allocator;
    const source = "fn finish(end: Number) -> Number { end }";
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 1), fd.params.len);
    try std.testing.expect(fd.body.tail != null);
}

test "canonical if then else end yields an expression tail" {
    const a = std.testing.allocator;
    const source =
        \\fn pick(flag: Bool) -> Number
        \\  if flag then 1 else 2 end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 0), fd.body.stmts.len);
    const tail = fd.body.tail orelse return error.MissingTail;
    try std.testing.expectEqualStrings("if", source[tail.span.start .. tail.span.start + 2]);
}

test "canonical if without else and elseif chain" {
    const a = std.testing.allocator;
    const source =
        \\fn guard(flag: Bool) -> Bool
        \\  if flag then return true end
        \\  return false
        \\end
        \\fn label(mode: Number) -> Text
        \\  if mode == 1 then
        \\    "one"
        \\  elseif mode == 2 then
        \\    "two"
        \\  else
        \\    "other"
        \\  end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    var seen: usize = 0;
    for (parsed.program.decls) |decl| {
        switch (decl.kind) {
            .fn_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "guard")) {
                    try std.testing.expectEqual(@as(usize, 2), fd.body.stmts.len);
                } else {
                    try std.testing.expect(fd.body.tail != null);
                }
                seen += 1;
            },
            else => {},
        }
    }
    try std.testing.expectEqual(@as(usize, 2), seen);
}

test "nested canonical if consumes its own end" {
    const a = std.testing.allocator;
    const source =
        \\fn pick(a: Bool, b: Bool) -> Number
        \\  if a then
        \\    if b then 1 else 2 end
        \\  else
        \\    3
        \\  end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expect(fd.body.tail != null);
}

test "canonical while do end and for in do end" {
    const a = std.testing.allocator;
    const source =
        \\fn scan(rows: List<Text>) -> Void
        \\  let index = 0
        \\  while index < 3 do
        \\    index = index + 1
        \\  end
        \\  for i, row in rows do
        \\    log(row)
        \\  end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 3), fd.body.stmts.len);
}

test "brace while for and if migration forms still parse" {
    const a = std.testing.allocator;
    const source =
        \\fn scan(rows: List<Text>) -> Number {
        \\  while false { log("x") }
        \\  for row in rows { log(row) }
        \\  if true { 1 } else { 2 }
        \\}
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expect(fd.body.tail != null);
}

test "canonical while missing end reports opener" {
    const a = std.testing.allocator;
    const source =
        \\fn spin() -> Void
        \\  while true do
        \\    work()
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close function 'spin', found end of file", first_err.message);
}

test "local const in end function body is a statement, not a missing end" {
    const a = std.testing.allocator;
    const source =
        \\fn total() -> Number
        \\  const base = 40
        \\  return base + 2
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqualStrings("total", fd.name);
    try std.testing.expectEqual(@as(usize, 2), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail == null);
}

test "missing end reports at the next declaration and recovers" {
    const a = std.testing.allocator;
    const source =
        \\fn first() -> Number
        \\  1
        \\fn second() -> Number
        \\  2
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close function 'first', found fn", first_err.message);
    try std.testing.expectEqual(@as(usize, std.mem.indexOf(u8, source, "fn second").?), first_err.span.start);
    const fd = try firstFn(parsed);
    try std.testing.expectEqualStrings("second", fd.name);
}

test "truncated end function reports missing end at end of file" {
    const a = std.testing.allocator;
    const source = "fn open() -> Number\n  1\n";
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("expected 'end' to close function 'open', found end of file", first_err.message);
    try std.testing.expectEqual(@as(usize, source.len), first_err.span.start);
}

test "same-line elseif in value conditional" {
    const a = std.testing.allocator;
    const source =
        \\fn label(n: Number) -> Text
        \\  if n == 1 then "a" elseif n == 2 then "b" else "c" end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 0), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail != null);
}

test "bare return before same-line elseif" {
    const a = std.testing.allocator;
    const source =
        \\fn pick(a: Bool, b: Bool) -> Bool
        \\  if a then return true elseif b then return true else return false end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 1), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail == null);
}

test "misplaced elseif after else reports diagnostic" {
    const a = std.testing.allocator;
    const source =
        \\fn bad(a: Bool, b: Bool) -> Number
        \\  if a then 1 else 2 elseif b then 3 end
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expect(diags.hasErrors());
    const first_err = diags.items.items[0];
    try std.testing.expectEqualStrings("'elseif' must appear before 'else'", first_err.message);
    try std.testing.expectEqual(@as(usize, std.mem.indexOf(u8, source, "elseif").?), first_err.span.start);
}

test "nested brace if expression stays supported inside end body" {
    const a = std.testing.allocator;
    const source =
        \\fn outer() -> Number
        \\  if true { 1 } else { 2 }
        \\end
    ;
    var diags = diagnostic.Bag{};
    defer diags.deinit(a);
    var parsed = try parseTestSource(a, source, &diags);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
    const fd = try firstFn(parsed);
    try std.testing.expectEqual(@as(usize, 0), fd.body.stmts.len);
    try std.testing.expect(fd.body.tail != null);
}
