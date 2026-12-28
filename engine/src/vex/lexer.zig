const std = @import("std");
const span_mod = @import("span.zig");
const diag_mod = @import("diagnostic.zig");
const tok_mod = @import("token.zig");

pub const Span = span_mod.Span;
pub const Token = tok_mod.Token;
pub const Kind = tok_mod.Kind;

pub const Lexer = struct {
    source: []const u8,
    pos: usize = 0,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source, .pos = 0 };
    }

    pub fn tokenize(
        source: []const u8,
        allocator: std.mem.Allocator,
        diags: *diag_mod.Bag,
    ) ![]Token {
        var lex = Lexer.init(source);
        var out: std.ArrayListUnmanaged(Token) = .empty;
        errdefer out.deinit(allocator);

        while (true) {
            const t = try lex.nextToken(allocator, diags);
            try out.append(allocator, t);
            if (t.kind == .eof) break;
        }
        return out.toOwnedSlice(allocator);
    }

    fn peek(self: *const Lexer) ?u8 {
        if (self.pos >= self.source.len) return null;
        return self.source[self.pos];
    }

    fn peekAt(self: *const Lexer, offset: usize) ?u8 {
        const idx = self.pos + offset;
        if (idx >= self.source.len) return null;
        return self.source[idx];
    }

    fn skipSpacesAndComments(self: *Lexer) void {
        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];
            if (ch == ' ' or ch == '\t' or ch == '\r') {
                self.pos += 1;
                continue;
            }
            if (ch == '/' and self.peekAt(1) == '/') {
                self.pos += 2;
                while (self.pos < self.source.len and self.source[self.pos] != '\n') {
                    self.pos += 1;
                }
                continue;
            }
            break;
        }
    }

    fn nextToken(self: *Lexer, allocator: std.mem.Allocator, diags: *diag_mod.Bag) !Token {
        self.skipSpacesAndComments();
        if (self.pos >= self.source.len) {
            const p: u32 = @intCast(self.pos);
            return .{ .kind = .eof, .span = .{ .start = p, .end = p } };
        }

        const start: u32 = @intCast(self.pos);
        const ch = self.source[self.pos];

        if (ch == '\n') {
            self.pos += 1;
            return .{ .kind = .newline, .span = .{ .start = start, .end = @intCast(self.pos) } };
        }

        if (isIdentStart(ch)) {
            self.pos += 1;
            while (self.pos < self.source.len and isIdentCont(self.source[self.pos])) {
                self.pos += 1;
            }
            const text = self.source[start..self.pos];
            const kind = tok_mod.lookupKeyword(text) orelse .ident;
            return .{ .kind = kind, .span = .{ .start = start, .end = @intCast(self.pos) } };
        }

        if (isDigit(ch)) {
            return self.lexNumber(start);
        }

        if (ch == '"') {
            return self.lexString(start, allocator, diags);
        }

        self.pos += 1;
        const kind: Kind = switch (ch) {
            '(' => .l_paren,
            ')' => .r_paren,
            '{' => .l_brace,
            '}' => .r_brace,
            '[' => .l_bracket,
            ']' => .r_bracket,
            ',' => .comma,
            ':' => .colon,
            ';' => .semicolon,
            '%' => .percent,
            '.' => blk: {
                if (self.peek() == '.') {
                    self.pos += 1;
                    if (self.peek() == '=') {
                        self.pos += 1;
                        break :blk .dot_dot_eq;
                    }
                    break :blk .dot_dot;
                }
                break :blk .dot;
            },
            '?' => blk: {
                if (self.peek() == '?') {
                    self.pos += 1;
                    break :blk .question_question;
                }
                break :blk .question;
            },
            '!' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .bang_eq;
                }
                break :blk .bang;
            },
            '=' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .eq_eq;
                }
                if (self.peek() == '>') {
                    self.pos += 1;
                    break :blk .fat_arrow;
                }
                break :blk .eq;
            },
            '<' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .lt_eq;
                }
                if (self.peek() == '/') {
                    self.pos += 1;
                    break :blk .lt_slash;
                }
                break :blk .lt;
            },
            '>' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .gt_eq;
                }
                break :blk .gt;
            },
            '+' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .plus_eq;
                }
                break :blk .plus;
            },
            '-' => blk: {
                if (self.peek() == '>') {
                    self.pos += 1;
                    break :blk .arrow;
                }
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .minus_eq;
                }
                break :blk .minus;
            },
            '*' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .star_eq;
                }
                break :blk .star;
            },
            '/' => blk: {
                if (self.peek() == '=') {
                    self.pos += 1;
                    break :blk .slash_eq;
                }
                if (self.peek() == '>') {
                    self.pos += 1;
                    break :blk .slash_gt;
                }
                break :blk .slash;
            },
            else => blk: {
                const sp: Span = .{ .start = start, .end = @intCast(self.pos) };
                try diags.addErrorFmt(allocator, sp, "unexpected character '{c}'", .{ch});
                break :blk .invalid;
            },
        };
        return .{ .kind = kind, .span = .{ .start = start, .end = @intCast(self.pos) } };
    }

    fn lexNumber(self: *Lexer, start: u32) Token {
        if (self.source[self.pos] == '0' and (self.peekAt(1) == 'x' or self.peekAt(1) == 'X')) {
            self.pos += 2;
            while (self.pos < self.source.len and (isHexDigit(self.source[self.pos]) or self.source[self.pos] == '_')) {
                self.pos += 1;
            }
            return .{ .kind = .number, .span = .{ .start = start, .end = @intCast(self.pos) } };
        }
        while (self.pos < self.source.len and (isDigit(self.source[self.pos]) or self.source[self.pos] == '_')) {
            self.pos += 1;
        }
        if (self.peek() == '.' and self.peekAt(1) != null and isDigit(self.peekAt(1).?)) {
            self.pos += 1;
            while (self.pos < self.source.len and (isDigit(self.source[self.pos]) or self.source[self.pos] == '_')) {
                self.pos += 1;
            }
        }
        if (self.peek() == 'e' or self.peek() == 'E') {
            var next_pos = self.pos + 1;
            if (next_pos < self.source.len and (self.source[next_pos] == '+' or self.source[next_pos] == '-')) {
                next_pos += 1;
            }
            if (next_pos < self.source.len and isDigit(self.source[next_pos])) {
                self.pos = next_pos;
                while (self.pos < self.source.len and (isDigit(self.source[self.pos]) or self.source[self.pos] == '_')) {
                    self.pos += 1;
                }
            }
        }
        return .{ .kind = .number, .span = .{ .start = start, .end = @intCast(self.pos) } };
    }

    fn lexString(self: *Lexer, start: u32, allocator: std.mem.Allocator, diags: *diag_mod.Bag) !Token {
        self.pos += 1; // opening '"'
        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];
            if (ch == '"') {
                self.pos += 1;
                return .{ .kind = .string, .span = .{ .start = start, .end = @intCast(self.pos) } };
            }
            if (ch == '\n') {
                const sp: Span = .{ .start = start, .end = @intCast(self.pos) };
                try diags.addError(allocator, sp, "unterminated string literal");
                return .{ .kind = .invalid, .span = sp };
            }
            if (ch == '\\') {
                self.pos += 1;
                if (self.pos < self.source.len) self.pos += 1;
                continue;
            }
            self.pos += 1;
        }
        const sp: Span = .{ .start = start, .end = @intCast(self.pos) };
        try diags.addError(allocator, sp, "unterminated string literal");
        return .{ .kind = .invalid, .span = sp };
    }
};

pub fn unescapeString(allocator: std.mem.Allocator, raw_lit: []const u8) ![]u8 {
    if (raw_lit.len < 2 or raw_lit[0] != '"' or raw_lit[raw_lit.len - 1] != '"') {
        return allocator.dupe(u8, raw_lit);
    }
    const inner = raw_lit[1 .. raw_lit.len - 1];
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < inner.len) {
        if (inner[i] == '\\' and i + 1 < inner.len) {
            i += 1;
            switch (inner[i]) {
                'n' => try out.append(allocator, '\n'),
                't' => try out.append(allocator, '\t'),
                'r' => try out.append(allocator, '\r'),
                '\\' => try out.append(allocator, '\\'),
                '"' => try out.append(allocator, '"'),
                '0' => try out.append(allocator, 0),
                'x' => {
                    if (i + 2 < inner.len) {
                        const byte = std.fmt.parseInt(u8, inner[i + 1 .. i + 3], 16) catch 0;
                        try out.append(allocator, byte);
                        i += 2;
                    }
                },
                'u' => {
                    if (i + 1 < inner.len and inner[i + 1] == '{') {
                        if (std.mem.indexOfScalarPos(u8, inner, i + 2, '}')) |close| {
                            const cp = std.fmt.parseInt(u21, inner[i + 2 .. close], 16) catch 0xFFFD;
                            var utf8_buf: [4]u8 = undefined;
                            const n = std.unicode.utf8Encode(cp, &utf8_buf) catch 0;
                            try out.appendSlice(allocator, utf8_buf[0..n]);
                            i = close;
                        }
                    }
                },
                else => try out.append(allocator, inner[i]),
            }
            i += 1;
            continue;
        }
        try out.append(allocator, inner[i]);
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

pub fn parseNumberLiteral(raw: []const u8) !f64 {
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    for (raw) |ch| {
        if (ch == '_') continue;
        if (n >= buf.len) return error.NumberTooLong;
        buf[n] = ch;
        n += 1;
    }
    const clean = buf[0..n];
    if (clean.len > 2 and clean[0] == '0' and (clean[1] == 'x' or clean[1] == 'X')) {
        const iv = try std.fmt.parseInt(u64, clean[2..], 16);
        return @floatFromInt(iv);
    }
    return std.fmt.parseFloat(f64, clean);
}

fn isIdentStart(ch: u8) bool {
    return (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or ch == '_';
}

fn isIdentCont(ch: u8) bool {
    return isIdentStart(ch) or isDigit(ch);
}

fn isDigit(ch: u8) bool {
    return ch >= '0' and ch <= '9';
}

fn isHexDigit(ch: u8) bool {
    return isDigit(ch) or (ch >= 'a' and ch <= 'f') or (ch >= 'A' and ch <= 'F');
}
