const std = @import("std");
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const Bag = @import("diagnostic.zig").Bag;
const Token = @import("token.zig").Token;

fn needsSpace(left: Token, right: Token) bool {
    if (left.role == .path and right.role == .path) return false;
    if (left.role == .prefix or left.role == .type_open) return false;
    switch (right.role) {
        .postfix, .type_open, .type_close => return false,
        else => {},
    }
    switch (left.kind) {
        .l_paren, .l_bracket, .dot => return false,
        .l_brace => return right.kind != .r_brace,
        else => {},
    }
    return switch (right.kind) {
        .comma, .semicolon, .colon, .question, .r_paren, .r_bracket => false,
        .l_paren => left.kind != .ident and left.kind != .kw_function,
        else => true,
    };
}

fn tokenAtStart(tokens: []const Token, start: usize) ?usize {
    var lo: usize = 0;
    var hi: usize = tokens.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (tokens[mid].span.start < start) lo = mid + 1 else hi = mid;
    }
    if (lo < tokens.len and tokens[lo].span.start == start) return lo;
    return null;
}

fn tokenAtEnd(tokens: []const Token, end: usize) ?usize {
    var lo: usize = 0;
    var hi: usize = tokens.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (tokens[mid].span.end < end) lo = mid + 1 else hi = mid;
    }
    if (lo < tokens.len and tokens[lo].span.end == end) return lo;
    return null;
}

fn tokenEndingAtOrAfter(tokens: []const Token, end: usize) usize {
    var lo: usize = 0;
    var hi: usize = tokens.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (tokens[mid].span.end < end) lo = mid + 1 else hi = mid;
    }
    return lo;
}

const Marks = struct {
    open: []bool,
    close: []bool,
    branch_align: []bool,
};

const MarkCollector = struct {
    tokens: []const Token,
    source: []const u8,
    open: []bool,
    close: []bool,
    branch_align: []bool,

    fn markSpan(self: *MarkCollector, span: ast.Span) bool {
        const close_index = tokenAtEnd(self.tokens, span.end) orelse return false;
        if (self.tokens[close_index].kind == .r_brace) return false;
        const open_index = tokenAtStart(self.tokens, span.start) orelse return false;
        if (open_index >= close_index) return false;
        if (self.open[open_index] or self.close[close_index]) return false;
        self.open[open_index] = true;
        self.close[close_index] = true;
        return true;
    }

    fn markElse(self: *MarkCollector, span: ast.Span, then_block: ast.Block) void {
        if (then_block.span.end > span.end) return;
        var index = tokenEndingAtOrAfter(self.tokens, then_block.span.end);
        while (index < self.tokens.len) : (index += 1) {
            const token = self.tokens[index];
            if (token.span.start >= span.end) break;
            if (token.kind == .kw_else) {
                self.branch_align[index] = true;
                return;
            }
        }
    }

    fn tokenIsWord(self: *const MarkCollector, index: usize, word: []const u8) bool {
        const token = self.tokens[index];
        return token.kind == .ident and std.mem.eql(u8, token.span.slice(self.source), word);
    }

    fn markSvgElse(self: *MarkCollector, span: ast.Span, then_children: []const ast.SvgChild) void {
        var start = span.start;
        if (then_children.len > 0) start = then_children[then_children.len - 1].span.end;
        var index = tokenEndingAtOrAfter(self.tokens, start);
        while (index < self.tokens.len) : (index += 1) {
            const token = self.tokens[index];
            if (token.span.start >= span.end) break;
            if (token.kind == .kw_else or self.tokenIsWord(index, "else")) {
                self.branch_align[index] = true;
                return;
            }
        }
    }

    fn markSvgArm(self: *MarkCollector, arm: ast.SvgMatchArm) void {
        const close_index = tokenAtEnd(self.tokens, arm.span.end) orelse return;
        if (!self.tokenIsWord(close_index, "end")) return;
        _ = self.markSpan(arm.span);
    }

    fn collectSvgChild(self: *MarkCollector, child: ast.SvgChild) void {
        switch (child.kind) {
            .node => |node| self.collectExpr(node),
            .text, .expr => {},
            .svg_if => |svg_if| {
                const marked = self.markSpan(child.span);
                self.collectIfCond(svg_if.cond);
                if (marked) self.markSvgElse(child.span, svg_if.then_children);
                for (svg_if.then_children) |branch| self.collectSvgChild(branch);
                for (svg_if.else_children) |branch| self.collectSvgChild(branch);
            },
            .svg_for => |svg_for| {
                _ = self.markSpan(child.span);
                self.collectExpr(svg_for.iter);
                if (svg_for.key_expr) |key_expr| self.collectExpr(key_expr);
                for (svg_for.children) |branch| self.collectSvgChild(branch);
            },
            .svg_match => |svg_match| {
                _ = self.markSpan(child.span);
                self.collectExpr(svg_match.scrutinee);
                for (svg_match.arms) |arm| {
                    self.markSvgArm(arm);
                    for (arm.children) |branch| self.collectSvgChild(branch);
                }
            },
        }
    }

    fn collectSvgElement(self: *MarkCollector, span: ast.Span, element: ast.SvgElement) void {
        _ = self.markSpan(span);
        for (element.children) |child| self.collectSvgChild(child);
    }

    fn collectProgram(self: *MarkCollector, program: ast.Program) void {
        for (program.decls) |decl| self.collectDecl(decl);
    }

    fn collectDecl(self: *MarkCollector, decl: ast.Decl) void {
        switch (decl.kind) {
            .fn_decl => |fn_decl| {
                _ = self.markSpan(decl.span);
                self.collectBlock(fn_decl.body);
            },
            .const_decl => |const_decl| self.collectExpr(const_decl.value),
            .struct_decl => |struct_decl| {
                _ = self.markSpan(decl.span);
                for (struct_decl.fields) |field| {
                    if (field.default) |value| self.collectExpr(value);
                }
            },
            .enum_decl => |enum_decl| {
                _ = self.markSpan(decl.span);
                for (enum_decl.variants) |variant| {
                    if (variant.explicit_value) |value| self.collectExpr(value);
                }
            },
            .store_decl => |store_decl| {
                _ = self.markSpan(decl.span);
                if (store_decl.key) |key| {
                    if (key.default) |default| self.collectExpr(default);
                }
                for (store_decl.members) |member| self.collectStoreMember(member);
            },
            .view_decl => |view_decl| {
                _ = self.markSpan(decl.span);
                for (view_decl.host_configs) |config| self.collectExpr(config.value);
                for (view_decl.members) |member| self.collectViewMember(member);
                self.collectExpr(view_decl.root);
            },
            .test_decl => |test_decl| {
                _ = self.markSpan(decl.span);
                self.collectBlock(test_decl.body);
            },
            .extern_decl => |extern_decl| {
                _ = self.markSpan(decl.span);
                for (extern_decl.members) |member| {
                    switch (member.kind) {
                        .fn_decl => |fn_decl| {
                            for (fn_decl.params) |param| {
                                if (param.default) |default| self.collectExpr(default);
                            }
                        },
                        .event_decl => |event| {
                            for (event.subscribe.args) |arg| self.collectExpr(arg);
                        },
                        else => {},
                    }
                }
            },
            .invalid => {},
        }
    }

    fn collectStoreMember(self: *MarkCollector, member: ast.StoreMember) void {
        switch (member.kind) {
            .state_decl => |state| self.collectExpr(state.init),
            .derive_decl => |derive| {
                if (derive.async_spec != null) {
                    _ = self.markSpan(member.span);
                }
                self.collectExpr(derive.value);
                if (derive.async_spec) |spec| self.collectBlock(spec.body);
            },
            .on_decl => |on| {
                _ = self.markSpan(member.span);
                self.collectBlock(on.body);
            },
            .invariant_decl => |invariant| {
                _ = self.markSpan(member.span);
                self.collectExpr(invariant.cond);
            },
            .fn_decl => |fn_decl| {
                _ = self.markSpan(member.span);
                self.collectBlock(fn_decl.body);
            },
        }
    }

    fn collectViewMember(self: *MarkCollector, member: ast.ViewMember) void {
        switch (member.kind) {
            .state_decl => |state| self.collectExpr(state.init),
            .derive_decl => |derive| self.collectExpr(derive.value),
            .timer_decl => |timer| {
                _ = self.markSpan(member.span);
                self.collectExpr(timer.delay);
                if (timer.when_cond) |cond| self.collectExpr(cond);
                self.collectBlock(timer.body);
            },
            .fn_decl => |fn_decl| {
                _ = self.markSpan(member.span);
                self.collectBlock(fn_decl.body);
            },
            .const_decl => |const_decl| self.collectExpr(const_decl.value),
        }
    }

    fn collectBlock(self: *MarkCollector, block: ast.Block) void {
        for (block.stmts) |stmt| self.collectStmt(stmt);
        if (block.tail) |tail| self.collectExpr(tail);
    }

    fn collectStmt(self: *MarkCollector, stmt: ast.Stmt) void {
        switch (stmt.kind) {
            .binding => |binding| self.collectExpr(binding.value),
            .assign => |assign| {
                self.collectExpr(assign.target);
                self.collectExpr(assign.value);
            },
            .defer_stmt => |inner| self.collectStmt(inner.*),
            .defer_cancel => |block| {
                _ = self.markSpan(stmt.span);
                self.collectBlock(block);
            },
            .return_stmt => |ret| {
                if (ret.first) |first| self.collectExpr(first);
                if (ret.second) |second| self.collectExpr(second);
            },
            .if_stmt => |if_stmt| {
                self.collectIfCond(if_stmt.cond);
                self.collectBlock(if_stmt.then_block);
                if (self.markSpan(stmt.span)) {
                    self.collectIfEndTail(stmt.span, if_stmt.then_block, if_stmt.else_branch);
                } else if (if_stmt.else_branch) |branch| {
                    switch (branch) {
                        .block => |block| self.collectBlock(block),
                        .else_if => |nested| self.collectStmt(nested.*),
                    }
                }
            },
            .while_stmt => |while_stmt| {
                _ = self.markSpan(stmt.span);
                self.collectExpr(while_stmt.cond);
                self.collectBlock(while_stmt.body);
            },
            .for_stmt => |for_stmt| {
                _ = self.markSpan(stmt.span);
                self.collectExpr(for_stmt.iter);
                self.collectBlock(for_stmt.body);
            },
            .block_stmt => |block| self.collectBlock(block),
            .expr_stmt => |expr| switch (expr.kind) {
                .if_expr => |if_expr| {
                    if (self.markSpan(stmt.span)) {
                        self.collectIfCond(if_expr.cond);
                        self.collectBlock(if_expr.then_block);
                        self.collectIfExprEndTail(stmt.span, if_expr.then_block, if_expr.else_expr);
                    } else {
                        self.collectExpr(expr);
                    }
                },
                else => self.collectExpr(expr),
            },
            .break_stmt, .continue_stmt, .invalid => {},
        }
    }

    fn collectIfEndTail(self: *MarkCollector, chain_span: ast.Span, then_block: ast.Block, else_branch: ?ast.ElseBranch) void {
        const branch = else_branch orelse return;
        switch (branch) {
            .block => |block| {
                self.markElse(chain_span, then_block);
                self.collectBlock(block);
            },
            .else_if => |nested| {
                if (tokenAtStart(self.tokens, nested.span.start)) |index| self.branch_align[index] = true;
                switch (nested.kind) {
                    .if_stmt => |nested_if| {
                        self.collectIfCond(nested_if.cond);
                        self.collectBlock(nested_if.then_block);
                        self.collectIfEndTail(chain_span, nested_if.then_block, nested_if.else_branch);
                    },
                    .expr_stmt => |nested_expr| switch (nested_expr.kind) {
                        .if_expr => |nested_if| {
                            self.collectIfCond(nested_if.cond);
                            self.collectBlock(nested_if.then_block);
                            self.collectIfExprEndTail(chain_span, nested_if.then_block, nested_if.else_expr);
                        },
                        else => self.collectExpr(nested_expr),
                    },
                    else => {},
                }
            },
        }
    }

    fn collectIfExprEndTail(self: *MarkCollector, chain_span: ast.Span, then_block: ast.Block, else_expr: *ast.Expr) void {
        switch (else_expr.kind) {
            .block => |block| {
                self.markElse(chain_span, then_block);
                self.collectBlock(block);
            },
            .if_expr => |nested_if| {
                if (tokenAtStart(self.tokens, else_expr.span.start)) |index| self.branch_align[index] = true;
                self.collectIfCond(nested_if.cond);
                self.collectBlock(nested_if.then_block);
                self.collectIfExprEndTail(chain_span, nested_if.then_block, nested_if.else_expr);
            },
            else => self.collectExpr(else_expr),
        }
    }

    fn collectIfCond(self: *MarkCollector, cond: ast.IfCond) void {
        switch (cond) {
            .expr => |expr| self.collectExpr(expr),
            .let_bind => |bind| self.collectExpr(bind.value),
        }
    }

    fn collectExpr(self: *MarkCollector, expr: *ast.Expr) void {
        switch (expr.kind) {
            .unary => |unary| self.collectExpr(unary.operand),
            .try_catch => |try_catch| {
                _ = self.markSpan(expr.span);
                self.collectExpr(try_catch.try_expr);
                self.collectBlock(try_catch.catch_block);
            },
            .binary => |binary| {
                self.collectExpr(binary.lhs);
                self.collectExpr(binary.rhs);
            },
            .call => |call| {
                self.collectExpr(call.callee);
                for (call.args) |arg| self.collectExpr(arg.value);
            },
            .field => |field| self.collectExpr(field.object),
            .index => |index| {
                self.collectExpr(index.object);
                self.collectExpr(index.idx);
            },
            .block => |block| {
                if (tokenAtStart(self.tokens, expr.span.start)) |idx| {
                    if (self.tokenIsWord(idx, "do")) _ = self.markSpan(expr.span);
                }
                self.collectBlock(block);
            },
            .if_expr => |if_expr| {
                if (self.markSpan(expr.span)) self.markElse(expr.span, if_expr.then_block);
                self.collectIfCond(if_expr.cond);
                self.collectBlock(if_expr.then_block);
                self.collectExpr(if_expr.else_expr);
            },
            .match_expr => |match_expr| {
                _ = self.markSpan(expr.span);
                self.collectExpr(match_expr.scrutinee);
                for (match_expr.arms) |arm| {
                    if (arm.guard) |guard| self.collectExpr(guard);
                    self.collectExpr(arm.body);
                }
            },
            .closure => |closure| {
                const arrow = closure.body.tail != null and closure.body.stmts.len == 0 and
                    closure.body.span.start == closure.body.tail.?.span.start and
                    closure.body.span.end == closure.body.tail.?.span.end;
                if (!arrow) {
                    _ = self.markSpan(expr.span);
                }
                self.collectBlock(closure.body);
            },
            .list_lit => |items| {
                for (items) |item| self.collectExpr(item);
            },
            .map_lit => |entries| {
                for (entries) |entry| {
                    self.collectExpr(entry.key);
                    self.collectExpr(entry.value);
                }
            },
            .struct_lit => |struct_lit| {
                for (struct_lit.fields) |field| self.collectExpr(field.value);
            },
            .enum_shorthand => |shorthand| {
                for (shorthand.args) |arg| self.collectExpr(arg.value);
            },
            .number, .string, .bool_lit, .none_lit, .ident, .invalid => {},
            .svg_elem => |element| self.collectSvgElement(expr.span, element),
        }
    }
};

fn isSvgLineStart(token: Token, source: []const u8) bool {
    return switch (token.kind) {
        .lt, .lt_slash, .l_brace, .kw_if, .kw_for, .kw_match, .kw_else => true,
        .ident => blk: {
            const text = token.span.slice(source);
            break :blk std.mem.eql(u8, text, "case") or std.mem.eql(u8, text, "end");
        },
        else => false,
    };
}

const Printer = struct {
    writer: *std.Io.Writer,
    marks: Marks,
    parents: std.ArrayListUnmanaged(usize) = .empty,
    closing_depth: ?usize = null,
    line_depth: usize = 0,
    previous: ?Token = null,
    newlines: usize = 0,
    started: bool = false,

    fn begin(self: *Printer, space: bool) !void {
        if (self.previous != null) {
            if (space) try self.writer.writeByte(' ');
            return;
        }
        if (self.started) try self.writer.splatByteAll('\n', @min(2, self.newlines));
        self.line_depth = self.closing_depth orelse if (self.parents.getLastOrNull()) |parent| parent + 1 else 0;
        try self.writer.splatByteAll(' ', self.line_depth * 2);
        self.started = true;
        self.newlines = 0;
    }

    fn print(self: *Printer, allocator: std.mem.Allocator, source: []const u8, tokens: []const Token) !void {
        defer self.parents.deinit(allocator);
        var end: usize = 0;
        var svg_depth: usize = 0;
        for (tokens, 0..) |token, index| {
            const in_svg = svg_depth != 0 or token.role == .svg_open;
            if (in_svg) {
                if (token.kind == .eof) {
                    try self.writer.writeAll(source[end..token.span.start]);
                    break;
                }
                if (token.kind == .newline) {
                    try self.writer.writeAll(source[end..token.span.end]);
                    end = token.span.end;
                    self.previous = null;
                    self.newlines = 0;
                    self.started = true;
                    continue;
                }
                if (self.previous == null) {
                    if (self.newlines != 0) {
                        try self.writer.splatByteAll('\n', @min(2, self.newlines));
                        self.newlines = 0;
                    }
                    self.started = true;
                    if (self.marks.close[index]) {
                        self.line_depth = self.parents.pop() orelse return error.UnbalancedDelimiter;
                    } else if (self.marks.branch_align[index]) {
                        self.line_depth = self.parents.getLastOrNull() orelse return error.UnbalancedDelimiter;
                    } else {
                        self.line_depth = if (self.parents.getLastOrNull()) |parent| parent + 1 else 0;
                        if (token.kind == .lt_slash) self.line_depth = self.parents.getLastOrNull() orelse 0;
                    }
                    if (isSvgLineStart(token, source)) {
                        try self.writer.splatByteAll(' ', self.line_depth * 2);
                    } else {
                        try self.writer.writeAll(source[end..token.span.start]);
                    }
                } else {
                    if (self.marks.close[index]) {
                        _ = self.parents.pop() orelse return error.UnbalancedDelimiter;
                    }
                    try self.writer.writeAll(source[end..token.span.start]);
                }
                end = token.span.end;
                try self.writer.writeAll(token.span.slice(source));
                if (self.marks.open[index]) try self.parents.append(allocator, self.line_depth);
                if (token.role == .svg_open) {
                    svg_depth = if (svg_depth == 0) 1 else svg_depth + 1;
                } else if (token.role == .svg_close) {
                    if (svg_depth > 0) svg_depth -= 1;
                }
                self.previous = token;
                continue;
            }
            const comment = std.mem.trim(u8, source[end..token.span.start], " \t\r");
            if (comment.len != 0) {
                try self.begin(true);
                try self.writer.writeAll(comment);
            }
            end = token.span.end;
            switch (token.kind) {
                .eof => break,
                .newline => {
                    self.previous = null;
                    self.newlines += 1;
                    continue;
                },
                .r_paren, .r_bracket, .r_brace => self.closing_depth = self.parents.pop() orelse return error.UnbalancedDelimiter,
                else => {
                    if (self.marks.close[index]) {
                        self.closing_depth = self.parents.pop() orelse return error.UnbalancedDelimiter;
                    } else if (self.marks.branch_align[index]) {
                        self.closing_depth = self.parents.getLastOrNull() orelse return error.UnbalancedDelimiter;
                    }
                },
            }
            try self.begin(if (self.previous) |prev| needsSpace(prev, token) else false);
            self.closing_depth = null;
            try self.writer.writeAll(token.span.slice(source));
            switch (token.kind) {
                .l_paren, .l_bracket, .l_brace => try self.parents.append(allocator, self.line_depth),
                else => {},
            }
            if (self.marks.open[index]) try self.parents.append(allocator, self.line_depth);
            self.previous = token;
        }
        if (self.started) try self.writer.writeByte('\n');
    }
};

fn before(_: void, a: ast.UseDecl, b: ast.UseDecl) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn isSimpleImport(source: []const u8, decl: ast.UseDecl) bool {
    const span = decl.span;
    return (span.start == 0 or source[span.start - 1] == '\n') and
        source[span.end] == '\n' and std.mem.indexOfScalar(u8, span.slice(source), '\n') == null;
}

fn sortImports(allocator: std.mem.Allocator, source: []u8, uses: []const ast.UseDecl) !void {
    var start: usize = 0;
    while (start < uses.len) {
        var end = start + 1;
        if (isSimpleImport(source, uses[start])) {
            while (end < uses.len and uses[end].span.start == uses[end - 1].span.end + 1 and
                isSimpleImport(source, uses[end])) : (end += 1)
            {}
        }
        if (end > start + 1) {
            const sorted = try allocator.dupe(ast.UseDecl, uses[start..end]);
            defer allocator.free(sorted);
            std.mem.sort(ast.UseDecl, sorted, {}, before);
            const block = source[uses[start].span.start .. uses[end - 1].span.end + 1];
            const buffer = try allocator.alloc(u8, block.len);
            defer allocator.free(buffer);
            var writer = std.Io.Writer.fixed(buffer);
            for (sorted) |decl| {
                try writer.writeAll(decl.span.slice(source));
                try writer.writeByte('\n');
            }
            @memcpy(block, writer.buffered());
        }
        start = end;
    }
}

pub fn format(allocator: std.mem.Allocator, source: []const u8, diagnostics: *Bag) ![]u8 {
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    {
        var parsed = try parser.parse(allocator, source, diagnostics);
        defer parsed.deinit();
        const open = try allocator.alloc(bool, parsed.tokens.len);
        defer allocator.free(open);
        @memset(open, false);
        const close = try allocator.alloc(bool, parsed.tokens.len);
        defer allocator.free(close);
        @memset(close, false);
        const branch_align = try allocator.alloc(bool, parsed.tokens.len);
        defer allocator.free(branch_align);
        @memset(branch_align, false);
        var collector = MarkCollector{ .tokens = parsed.tokens, .source = source, .open = open, .close = close, .branch_align = branch_align };
        collector.collectProgram(parsed.program);
        var printer = Printer{ .writer = &output.writer, .marks = .{ .open = open, .close = close, .branch_align = branch_align } };
        try printer.print(allocator, source, parsed.tokens);
        var verified = try parser.parse(allocator, output.written(), diagnostics);
        defer verified.deinit();
        var next: usize = 0;
        for (parsed.tokens) |original| {
            if (original.kind == .newline) continue;
            while (verified.tokens[next].kind == .newline) next += 1;
            const printed = verified.tokens[next];
            if (original.kind != printed.kind or original.role != printed.role or
                !std.mem.eql(u8, original.span.slice(source), printed.span.slice(output.written()))) return error.ChangedTokens;
            next += 1;
        }
        try sortImports(allocator, output.written(), verified.program.uses);
    }
    return output.toOwnedSlice();
}

test "formats end blocks with canonical indentation" {
    const a = std.testing.allocator;
    const source =
        \\function next(d: Decision) -> Decision
        \\match d
        \\case .allow => .ask
        \\case .ask => .deny
        \\end
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function next(d: Decision) -> Decision\n  match d\n    case .allow => .ask\n    case .ask => .deny\n  end\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats nested case and rejects braces" {
    const a = std.testing.allocator;
    const nested =
        \\function pick(a: A, b: B) -> Number
        \\match a
        \\case .x => match b
        \\case .y => 1
        \\case .z => 2
        \\end
        \\case .w => 3
        \\end
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, nested, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function pick(a: A, b: B) -> Number\n  match a\n    case .x => match b\n      case .y => 1\n      case .z => 2\n    end\n    case .w => 3\n  end\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
    const braced =
        \\function double(x: Number) -> Number {
        \\return x * 2
        \\}
    ;
    var braced_diags = Bag{};
    defer braced_diags.deinit(a);
    try std.testing.expectError(error.SyntaxError, format(a, braced, &braced_diags));
}

test "formats badly indented control end blocks and else alignment" {
    const a = std.testing.allocator;
    const source =
        \\function run(n: Number) -> Number
        \\if n > 0 then
        \\while n > 0 do
        \\for i in 0..n do
        \\const y = i
        \\end
        \\n = n - 1
        \\end
        \\elseif n == 0 then
        \\while n > 0 do
        \\n = n - 1
        \\end
        \\else
        \\n = 0
        \\end
        \\return n
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function run(n: Number) -> Number\n  if n > 0 then\n    while n > 0 do\n      for i in 0 .. n do\n        const y = i\n      end\n      n = n - 1\n    end\n  elseif n == 0 then\n    while n > 0 do\n      n = n - 1\n    end\n  else\n    n = 0\n  end\n  return n\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats nested end closures with literal braces and arrow closures" {
    const a = std.testing.allocator;
    const source =
        \\function make(x: Number) -> Number
        \\const inner = function(n: Number) -> Number
        \\const r = Rule { id: "read", count: n }
        \\if r.count > x then
        \\return r.count
        \\end
        \\return x
        \\end
        \\const bump = function(n: Number) => n + 1
        \\return inner(x) + bump(x)
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function make(x: Number) -> Number\n  const inner = function(n: Number) -> Number\n    const r = Rule { id: \"read\", count: n }\n    if r.count > x then\n      return r.count\n    end\n    return x\n  end\n  const bump = function(n: Number) => n + 1\n  return inner(x) + bump(x)\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats end struct and enum declarations with nested closure defaults" {
    const a = std.testing.allocator;
    const source =
        \\struct Rule
        \\id: Text
        \\decision: Decision = .ask
        \\score: function(Number) -> Number = function(n: Number) -> Number
        \\if n > 0 then
        \\return n
        \\end
        \\return 0
        \\end
        \\end
        \\
        \\enum Decision
        \\allow
        \\ask
        \\deny
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("struct Rule\n  id: Text\n  decision: Decision = .ask\n  score: function(Number) -> Number = function(n: Number) -> Number\n    if n > 0 then\n      return n\n    end\n    return 0\n  end\nend\n\nenum Decision\n  allow\n  ask\n  deny\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats canonical test end blocks" {
    const a = std.testing.allocator;
    const source =
        \\test "guarded release"
        \\defer on_cancel do
        \\cancel_test()
        \\end
        \\defer wake()
        \\const value = fetch() catch err do
        \\report(err)
        \\end
        \\expect(value) == none
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("test \"guarded release\"\n  defer on_cancel do\n    cancel_test()\n  end\n  defer wake()\n  const value = fetch() catch err do\n    report(err)\n  end\n  expect(value) == none\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats function on_cancel and canonical catch end blocks" {
    const a = std.testing.allocator;
    const source =
        \\function guarded(x: Number) -> Number
        \\let value = load(x) catch err do
        \\report(err)
        \\return 0
        \\end
        \\defer on_cancel do
        \\cancel(x)
        \\end
        \\defer release(x)
        \\return value
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function guarded(x: Number) -> Number\n  let value = load(x) catch err do\n    report(err)\n    return 0\n  end\n  defer on_cancel do\n    cancel(x)\n  end\n  defer release(x)\n  return value\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats canonical catch end blocks" {
    const a = std.testing.allocator;
    const source =
        \\function fallback() -> Number
        \\  const value = fetch() catch do
        \\    return 0
        \\  end
        \\  return value
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function fallback() -> Number\n  const value = fetch() catch do\n    return 0\n  end\n  return value\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats canonical control blocks" {
    const a = std.testing.allocator;
    const source =
        \\function run(n: Number) -> Number
        \\  if n > 0 then
        \\    while n > 0 do
        \\      n = n - 1
        \\    end
        \\  else
        \\    n = 0
        \\  end
        \\  return n
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function run(n: Number) -> Number\n  if n > 0 then\n    while n > 0 do\n      n = n - 1\n    end\n  else\n    n = 0\n  end\n  return n\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats store end blocks with AST marks" {
    const a = std.testing.allocator;
    const source =
        \\store Permissions
        \\state rules: List<Rule> = []
        \\derive visible: List<Rule> = rules.filter(function(r: Rule) -> Bool
        \\return r.allowed
        \\end)
        \\function clear()
        \\rules = []
        \\end
        \\async(latest) function refresh(rule: Rule) -> Bool, Error?
        \\let result = await save(rule)
        \\return result, none
        \\end
        \\async derive filtered(term: Text) -> List<Rule>
        \\const found = query(term)
        \\return found
        \\end
        \\on mount, Permissions.changed
        \\refresh(none)
        \\end
        \\invariant "at least one rule"
        \\rules.len > 0
        \\end
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("store Permissions\n  state rules: List<Rule> = []\n  derive visible: List<Rule> = rules.filter(function(r: Rule) -> Bool\n    return r.allowed\n  end)\n  function clear()\n    rules = []\n  end\n  async (latest) function refresh(rule: Rule) -> Bool, Error?\n    let result = await save(rule)\n    return result, none\n  end\n  async derive filtered(term: Text) -> List<Rule>\n    const found = query(term)\n    return found\n  end\n  on mount, Permissions.changed\n    refresh(none)\n  end\n  invariant \"at least one rule\"\n    rules.len > 0\n  end\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats keyed store end form with nested control blocks" {
    const a = std.testing.allocator;
    const source =
        \\store Draft(id: Text)
        \\state query: Text = id
        \\state count: Number = 0
        \\derive upper: Text = query.upper()
        \\async(queue) function save(revision: Number) -> Number, Error?
        \\if revision > count then
        \\count = revision
        \\end
        \\while count > 0 do
        \\count = count - 1
        \\end
        \\return revision, none
        \\end
        \\on unmount
        \\if count > 0 then
        \\count = 0
        \\end
        \\end
        \\invariant "nonnegative"
        \\count >= 0
        \\end
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("store Draft(id: Text)\n  state query: Text = id\n  state count: Number = 0\n  derive upper: Text = query.upper()\n  async (queue) function save(revision: Number) -> Number, Error?\n    if revision > count then\n      count = revision\n    end\n    while count > 0 do\n      count = count - 1\n    end\n    return revision, none\n  end\n  on unmount\n    if count > 0 then\n      count = 0\n    end\n  end\n  invariant \"nonnegative\"\n    count >= 0\n  end\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats store end forms" {
    const a = std.testing.allocator;
    const source =
        \\store Draft(id: Text)
        \\  state query: Text = id
        \\  derive upper: Text = query.upper()
        \\  async derive preview(term: query) -> Text
        \\    await sleep_ms(2)
        \\    return term
        \\  end
        \\  async(queue) function save(revision: Number) -> Number, Error?
        \\    return revision, none
        \\  end
        \\  function reset()
        \\    query = id
        \\  end
        \\  on mount
        \\    reset()
        \\  end
        \\  invariant "nonempty"
        \\    query != ""
        \\  end
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("store Draft(id: Text)\n  state query: Text = id\n  derive upper: Text = query.upper()\n  async derive preview(term: query) -> Text\n    await sleep_ms(2)\n    return term\n  end\n  async (queue) function save(revision: Number) -> Number, Error?\n    return revision, none\n  end\n  function reset()\n    query = id\n  end\n  on mount\n    reset()\n  end\n  invariant \"nonempty\"\n    query != \"\"\n  end\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats end view declarations with AST marks and interpolation" {
    const a = std.testing.allocator;
    const source =
        \\view Panel
        \\state count: Number = 0
        \\derive label: Text = format_count(function() -> Number
        \\return count
        \\end)
        \\const title: Text = "Rows"
        \\timer tick every 1000 when count > 0
        \\count += 1
        \\end
        \\function format_count(value: Number) -> Text
        \\return "rows"
        \\end
        \\<svg><box data-label={label}><text>{title}: {count} {label}</text></box></svg>
        \\end
        \\
        \\export statusline TestBar
        \\<svg><text>{count}</text></svg>
        \\end
        \\
        \\export popup TestBoard(key: "<F8>", command: "VexTestBoard", width: 30, height: 5)
        \\<svg><text>{count}</text></svg>
        \\end
        \\
        \\export panel TestDock(width: 20)
        \\<svg><text>{count}</text></svg>
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("view Panel\n  state count: Number = 0\n  derive label: Text = format_count(function() -> Number\n    return count\n  end)\n  const title: Text = \"Rows\"\n  timer tick every 1000 when count > 0\n    count += 1\n  end\n  function format_count(value: Number) -> Text\n    return \"rows\"\n  end\n  <svg><box data-label={label}><text>{title}: {count} {label}</text></box></svg>\nend\n\nexport statusline TestBar\n  <svg><text>{count}</text></svg>\nend\n\nexport popup TestBoard(key: \"<F8>\", command: \"VexTestBoard\", width: 30, height: 5)\n  <svg><text>{count}</text></svg>\nend\n\nexport panel TestDock(width: 20)\n  <svg><text>{count}</text></svg>\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats end extern blocks with nested closure marks" {
    const a = std.testing.allocator;
    const source =
        \\extern checked "vim.api"
        \\opaque Buffer
        \\function nvim_create_namespace(name: Text) -> Number
        \\async function schedule(cb: function() -> Number = function() -> Number
        \\return 1
        \\end) -> Number
        \\event changed(buf: Number) = subscribe("changed", function() -> Number
        \\return 1
        \\end)
        \\end
        \\
        \\extern "c" "tin"
        \\opaque Handle
        \\function open(path: Text) -> Handle = "tin_open"
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("extern checked \"vim.api\"\n  opaque Buffer\n  function nvim_create_namespace(name: Text) -> Number\n  async function schedule(cb: function() -> Number = function() -> Number\n    return 1\n  end) -> Number\n  event changed(buf: Number) = subscribe(\"changed\", function() -> Number\n    return 1\n  end)\nend\n\nextern \"c\" \"tin\"\n  opaque Handle\n  function open(path: Text) -> Handle = \"tin_open\"\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats end view and extern forms with interpolation" {
    const a = std.testing.allocator;
    const source =
        \\extern "vim.api"
        \\  opaque Buffer
        \\  function nvim_create_namespace(name: Text) -> Number
        \\end
        \\
        \\export statusline TestBar
        \\  <svg><text>{count}</text></svg>
        \\end
        \\
        \\view Counter
        \\  state count: Number = 0
        \\  derive label: Text = format_count(count)
        \\  timer tick every 1000
        \\    count += 1
        \\  end
        \\  function format_count(value: Number) -> Text
        \\    return "rows"
        \\  end
        \\  <svg><box data-label={label}><text>{label}: {count}</text></box></svg>
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("extern \"vim.api\"\n  opaque Buffer\n  function nvim_create_namespace(name: Text) -> Number\nend\n\nexport statusline TestBar\n  <svg><text>{count}</text></svg>\nend\n\nview Counter\n  state count: Number = 0\n  derive label: Text = format_count(count)\n  timer tick every 1000\n    count += 1\n  end\n  function format_count(value: Number) -> Text\n    return \"rows\"\n  end\n  <svg><box data-label={label}><text>{label}: {count}</text></box></svg>\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats SVG end control blocks preserving interpolation and text" {
    const a = std.testing.allocator;
    const source =
        \\view Card(title: Text)
        \\state ready: Bool = true
        \\state rows: List<Text> = []
        \\<svg>
        \\<text>{title}</text>
        \\if ready then
        \\<text>{title}</text>
        \\else
        \\<text>off</text>
        \\end
        \\for line in rows key line do
        \\<text>{line}</text>
        \\end
        \\match ready
        \\case true => <text>yes</text>
        \\case false => do
        \\<text>no</text>
        \\end
        \\end
        \\</svg>
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("view Card(title: Text)\n  state ready: Bool = true\n  state rows: List<Text> = []\n  <svg>\n    <text>{title}</text>\n    if ready then\n      <text>{title}</text>\n    else\n      <text>off</text>\n    end\n    for line in rows key line do\n      <text>{line}</text>\n    end\n    match ready\n      case true => <text>yes</text>\n      case false => do\n        <text>no</text>\n      end\n    end\n  </svg>\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}

test "formats inline if expressions and do block expressions" {
    const a = std.testing.allocator;
    const source =
        \\function main() -> Number
        \\const value = do
        \\const a = 2
        \\a + 3
        \\end
        \\const label = Counter { n: if value > 0 then 1 else -1 end }.n
        \\return label
        \\end
    ;
    var diagnostics = Bag{};
    defer diagnostics.deinit(a);
    const formatted = try format(a, source, &diagnostics);
    defer a.free(formatted);
    try std.testing.expect(!diagnostics.hasErrors());
    try std.testing.expectEqualStrings("function main() -> Number\n  const value = do\n    const a = 2\n    a + 3\n  end\n  const label = Counter { n: if value > 0 then 1 else -1 end }.n\n  return label\nend\n", formatted);
    const again = try format(a, formatted, &diagnostics);
    defer a.free(again);
    try std.testing.expectEqualStrings(formatted, again);
}
