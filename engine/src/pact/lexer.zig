const std = @import("std");
const span_mod = @import("span.zig");
const token_mod = @import("token.zig");

pub const Span = span_mod.Span;
pub const Tag = token_mod.Tag;
pub const Token = token_mod.Token;

pub const Lexer = struct {
    source: []const u8,
    pos: usize = 0,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source, .pos = 0 };
    }

    pub fn skipWhitespaceAndComments(self: *Lexer) void {
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
                self.pos += 1;
                continue;
            }
            if (c == '/' and self.pos + 1 < self.source.len and self.source[self.pos + 1] == '/') {
                self.pos += 2;
                while (self.pos < self.source.len and self.source[self.pos] != '\n') {
                    self.pos += 1;
                }
                continue;
            }
            break;
        }
    }

    pub fn peekChar(self: *const Lexer) ?u8 {
        if (self.pos >= self.source.len) return null;
        return self.source[self.pos];
    }

    pub fn nextCode(self: *Lexer) Token {
        self.skipWhitespaceAndComments();
        const start = self.pos;
        if (self.pos >= self.source.len) {
            return self.makeToken(.eof, start, start);
        }

        const c = self.source[self.pos];
        self.pos += 1;

        switch (c) {
            '{' => return self.makeToken(.lbrace, start, self.pos),
            '}' => return self.makeToken(.rbrace, start, self.pos),
            '(' => return self.makeToken(.lparen, start, self.pos),
            ')' => return self.makeToken(.rparen, start, self.pos),
            '[' => return self.makeToken(.lbracket, start, self.pos),
            ']' => return self.makeToken(.rbracket, start, self.pos),
            ',' => return self.makeToken(.comma, start, self.pos),
            ':' => return self.makeToken(.colon, start, self.pos),
            '.' => return self.makeToken(.dot, start, self.pos),
            ';' => return self.makeToken(.semicolon, start, self.pos),
            '?' => return self.makeToken(.question, start, self.pos),
            '+' => return self.makeToken(.plus, start, self.pos),
            '-' => return self.makeToken(.minus, start, self.pos),
            '*' => return self.makeToken(.star, start, self.pos),
            '/' => {
                if (self.match('>')) return self.makeToken(.slash_gt, start, self.pos);
                return self.makeToken(.slash, start, self.pos);
            },
            '<' => {
                if (self.match('/')) return self.makeToken(.lt_slash, start, self.pos);
                if (self.match('=')) return self.makeToken(.lt_eq, start, self.pos);
                return self.makeToken(.lt, start, self.pos);
            },
            '>' => {
                if (self.match('=')) return self.makeToken(.gt_eq, start, self.pos);
                return self.makeToken(.gt, start, self.pos);
            },
            '=' => {
                if (self.match('=')) return self.makeToken(.eq_eq, start, self.pos);
                if (self.match('>')) return self.makeToken(.arrow, start, self.pos);
                return self.makeToken(.equal, start, self.pos);
            },
            '!' => {
                if (self.match('=')) return self.makeToken(.not_eq, start, self.pos);
                return self.makeToken(.bang, start, self.pos);
            },
            '&' => {
                if (self.match('&')) return self.makeToken(.and_and, start, self.pos);
                return self.makeToken(.invalid, start, self.pos);
            },
            '|' => {
                if (self.match('|')) return self.makeToken(.or_or, start, self.pos);
                return self.makeToken(.pipe, start, self.pos);
            },
            '"', '\'' => return self.scanString(start, c),
            else => {
                if (isIdentStart(c)) return self.scanIdent(start, false);
                if (isDigit(c)) return self.scanNumber(start);
                return self.makeToken(.invalid, start, self.pos);
            },
        }
    }

    pub fn nextTagAttribute(self: *Lexer) Token {
        self.skipWhitespaceAndComments();
        const start = self.pos;
        if (self.pos >= self.source.len) return self.makeToken(.eof, start, start);

        const c = self.source[self.pos];
        if (isIdentStart(c)) {
            self.pos += 1;
            return self.scanIdent(start, true);
        }
        return self.nextCode();
    }

    pub fn scanTemplateText(self: *Lexer) ?Token {
        const start = self.pos;
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (c == '<' or c == '{' or c == '}') break;
            self.pos += 1;
        }
        if (self.pos == start) return null;
        return self.makeToken(.text_chunk, start, self.pos);
    }

    pub fn peekKeywordInChildren(self: *const Lexer) ?Tag {
        var copy = self.*;
        copy.skipWhitespaceAndComments();
        const tok = copy.nextCode();
        if (tok.tag == .kw_for or tok.tag == .kw_when) return tok.tag;
        return null;
    }

    fn match(self: *Lexer, expected: u8) bool {
        if (self.pos < self.source.len and self.source[self.pos] == expected) {
            self.pos += 1;
            return true;
        }
        return false;
    }

    fn scanString(self: *Lexer, start: usize, quote: u8) Token {
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (c == '\\' and self.pos + 1 < self.source.len) {
                self.pos += 2;
                continue;
            }
            if (c == quote) {
                self.pos += 1;
                return self.makeToken(.string, start, self.pos);
            }
            self.pos += 1;
        }
        return self.makeToken(.invalid, start, self.pos);
    }

    fn scanIdent(self: *Lexer, start: usize, allow_hyphen_or_colon: bool) Token {
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (isIdentPart(c) or (allow_hyphen_or_colon and (c == '-' or c == ':'))) {
                self.pos += 1;
            } else {
                break;
            }
        }
        const lexeme = self.source[start..self.pos];
        if (!allow_hyphen_or_colon) {
            if (token_mod.keywordTag(lexeme)) |kw| {
                return self.makeToken(kw, start, self.pos);
            }
        }
        return self.makeToken(.identifier, start, self.pos);
    }

    fn scanNumber(self: *Lexer, start: usize) Token {
        while (self.pos < self.source.len and isDigit(self.source[self.pos])) {
            self.pos += 1;
        }
        if (self.pos + 1 < self.source.len and
            self.source[self.pos] == '.' and
            isDigit(self.source[self.pos + 1]))
        {
            self.pos += 1;
            while (self.pos < self.source.len and isDigit(self.source[self.pos])) {
                self.pos += 1;
            }
        }
        return self.makeToken(.number, start, self.pos);
    }

    fn makeToken(self: *const Lexer, tag: Tag, start: usize, end: usize) Token {
        return .{
            .tag = tag,
            .span = .{ .start = @intCast(start), .end = @intCast(end) },
            .lexeme = self.source[start..end],
        };
    }

    fn isIdentStart(c: u8) bool {
        return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
    }

    fn isIdentPart(c: u8) bool {
        return isIdentStart(c) or isDigit(c);
    }

    fn isDigit(c: u8) bool {
        return c >= '0' and c <= '9';
    }
};

test "Lexer tokenizes code, SVG attributes, and comments" {
    var lexer = Lexer.init("// comment\n<rect stroke-width={2} on:activate={x = true} />");
    try std.testing.expectEqual(Tag.lt, lexer.nextCode().tag);
    try std.testing.expectEqualStrings("rect", lexer.nextCode().lexeme);
    try std.testing.expectEqualStrings("stroke-width", lexer.nextTagAttribute().lexeme);
    try std.testing.expectEqual(Tag.equal, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.lbrace, lexer.nextCode().tag);
    try std.testing.expectEqualStrings("2", lexer.nextCode().lexeme);
    try std.testing.expectEqual(Tag.rbrace, lexer.nextCode().tag);
    try std.testing.expectEqualStrings("on:activate", lexer.nextTagAttribute().lexeme);
    try std.testing.expectEqual(Tag.equal, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.lbrace, lexer.nextCode().tag);
    try std.testing.expectEqualStrings("x", lexer.nextCode().lexeme);
    try std.testing.expectEqual(Tag.equal, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.kw_true, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.rbrace, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.slash_gt, lexer.nextCode().tag);
    try std.testing.expectEqual(Tag.eof, lexer.nextCode().tag);
}
