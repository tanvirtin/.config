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
        .l_paren => left.kind != .ident and left.kind != .kw_fn,
        else => true,
    };
}

const Printer = struct {
    writer: *std.Io.Writer,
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
        for (tokens) |token| {
            if (svg_depth != 0) {
                if (token.role == .svg_open) svg_depth += 1;
                if (token.role == .svg_close) svg_depth -= 1;
                if (svg_depth == 0) {
                    try self.writer.writeAll(source[end..token.span.end]);
                    end = token.span.end;
                    self.previous = token;
                }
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
                else => {},
            }
            try self.begin(if (self.previous) |prev| needsSpace(prev, token) else false);
            self.closing_depth = null;
            try self.writer.writeAll(token.span.slice(source));
            if (token.role == .svg_open) svg_depth = 1;
            switch (token.kind) {
                .l_paren, .l_bracket, .l_brace => try self.parents.append(allocator, self.line_depth),
                else => {},
            }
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
        var printer = Printer{ .writer = &output.writer };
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
