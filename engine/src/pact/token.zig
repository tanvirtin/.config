const std = @import("std");
const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const Tag = enum {
    eof,
    invalid,

    identifier,
    string,
    number,
    text_chunk,

    lbrace,
    rbrace,
    lparen,
    rparen,
    lbracket,
    rbracket,
    comma,
    colon,
    dot,
    semicolon,
    question,
    arrow,

    equal,
    eq_eq,
    not_eq,
    lt,
    lt_eq,
    gt,
    gt_eq,
    plus,
    minus,
    star,
    slash,
    bang,
    and_and,
    or_or,
    pipe,
    lt_slash,
    slash_gt,

    kw_use,
    kw_from,
    kw_export,
    kw_model,
    kw_port,
    kw_out,
    kw_component,
    kw_view,
    kw_statusline,
    kw_popup,
    kw_state,
    kw_derive,
    kw_timer,
    kw_for,
    kw_in,
    kw_key,
    kw_when,
    kw_let,
    kw_else,
    kw_if,
    kw_then,
    kw_true,
    kw_false,
    kw_none,
};

pub const Token = struct {
    tag: Tag,
    span: Span,
    lexeme: []const u8,
};

pub fn keywordTag(ident: []const u8) ?Tag {
    const map = std.StaticStringMap(Tag).initComptime(.{
        .{ "use", .kw_use },
        .{ "from", .kw_from },
        .{ "export", .kw_export },
        .{ "model", .kw_model },
        .{ "port", .kw_port },
        .{ "out", .kw_out },
        .{ "component", .kw_component },
        .{ "view", .kw_view },
        .{ "statusline", .kw_statusline },
        .{ "popup", .kw_popup },
        .{ "state", .kw_state },
        .{ "derive", .kw_derive },
        .{ "timer", .kw_timer },
        .{ "for", .kw_for },
        .{ "in", .kw_in },
        .{ "key", .kw_key },
        .{ "when", .kw_when },
        .{ "let", .kw_let },
        .{ "else", .kw_else },
        .{ "if", .kw_if },
        .{ "then", .kw_then },
        .{ "true", .kw_true },
        .{ "false", .kw_false },
        .{ "none", .kw_none },
    });
    return map.get(ident);
}

test "keywordTag maps reserved Pact words" {
    try std.testing.expectEqual(@as(?Tag, .kw_component), keywordTag("component"));
    try std.testing.expectEqual(@as(?Tag, .kw_state), keywordTag("state"));
    try std.testing.expectEqual(@as(?Tag, null), keywordTag("svg"));
}
