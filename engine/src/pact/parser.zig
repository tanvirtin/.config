const std = @import("std");
const span_mod = @import("span.zig");
const token_mod = @import("token.zig");
const diagnostic_mod = @import("diagnostic.zig");
const lexer_mod = @import("lexer.zig");
const ast = @import("ast.zig");

pub const Span = span_mod.Span;
pub const Tag = token_mod.Tag;
pub const Token = token_mod.Token;
pub const DiagnosticList = diagnostic_mod.DiagnosticList;

const max_nesting_depth: usize = 64;

pub const ParseError = error{
    OutOfMemory,
    InvalidSyntax,
};

pub const Parser = struct {
    allocator: std.mem.Allocator,
    lexer: lexer_mod.Lexer,
    diagnostics: *DiagnosticList,
    depth: usize = 0,
    paren_depth: usize = 0,

    pub fn init(allocator: std.mem.Allocator, source: []const u8, diagnostics: *DiagnosticList) Parser {
        return .{
            .allocator = allocator,
            .lexer = lexer_mod.Lexer.init(source),
            .diagnostics = diagnostics,
        };
    }

    pub fn parseModuleLeaky(self: *Parser) ParseError!ast.Module {
        var imports: std.ArrayListUnmanaged(ast.ImportDecl) = .empty;
        var models: std.ArrayListUnmanaged(ast.ModelDecl) = .empty;
        var ports: std.ArrayListUnmanaged(ast.PortDecl) = .empty;
        var defs: std.ArrayListUnmanaged(ast.ElementNode) = .empty;
        var components: std.ArrayListUnmanaged(ast.ComponentDecl) = .empty;

        while (true) {
            const tok = self.peekCode();
            switch (tok.tag) {
                .eof => break,
                .kw_use => try imports.append(self.allocator, try self.parseImport()),
                .kw_model => try models.append(self.allocator, try self.parseModel()),
                .kw_port => try ports.append(self.allocator, try self.parsePort()),
                .lt => {
                    const elem = try self.parseElement();
                    if (!std.mem.eql(u8, elem.tag, "defs")) {
                        return self.fail(elem.span, "top-level SVG element must be <defs>");
                    }
                    try defs.append(self.allocator, elem);
                },
                .kw_export, .kw_component, .kw_view, .kw_statusline, .kw_popup => {
                    try components.append(self.allocator, try self.parseComponent());
                },
                else => return self.failFmt(tok.span, "unexpected token '{s}' at top level", .{tok.lexeme}),
            }
        }

        return .{
            .imports = try imports.toOwnedSlice(self.allocator),
            .models = try models.toOwnedSlice(self.allocator),
            .ports = try ports.toOwnedSlice(self.allocator),
            .defs = try defs.toOwnedSlice(self.allocator),
            .components = try components.toOwnedSlice(self.allocator),
        };
    }

    fn parseTypeExpr(self: *Parser) ParseError!struct { expr: ast.TypeExpr, span: Span } {
        const tok = self.peekCode();
        if (tok.tag == .string) {
            const first = self.nextCode();
            var values: std.ArrayListUnmanaged([]const u8) = .empty;
            try values.append(self.allocator, try self.decodeString(first));
            var end_span = first.span;
            while (self.peekCode().tag == .pipe) {
                _ = self.nextCode();
                const next_str = try self.expectCode(.string, "string literal in union type");
                try values.append(self.allocator, try self.decodeString(next_str));
                end_span = next_str.span;
            }
            var result: ast.TypeExpr = .{ .string_union = try values.toOwnedSlice(self.allocator) };
            if (self.peekCode().tag == .question) {
                const q = self.nextCode();
                const ptr = try self.allocator.create(ast.TypeExpr);
                ptr.* = result;
                result = .{ .optional = ptr };
                end_span = q.span;
            }
            return .{
                .expr = result,
                .span = Span.join(first.span, end_span),
            };
        }

        const name_tok = try self.expectCode(.identifier, "type name");
        var result: ast.TypeExpr = .{ .named = name_tok.lexeme };
        var end_span = name_tok.span;

        if (std.mem.eql(u8, name_tok.lexeme, "List") and self.peekCode().tag == .lt) {
            _ = self.nextCode();
            const inner = try self.parseTypeExpr();
            const close = try self.expectCode(.gt, "'>'");
            const ptr = try self.allocator.create(ast.TypeExpr);
            ptr.* = inner.expr;
            result = .{ .list = ptr };
            end_span = close.span;
        } else if (self.peekCode().tag == .lt) {
            _ = self.nextCode();
            _ = try self.parseTypeExpr();
            const close = try self.expectCode(.gt, "'>'");
            end_span = close.span;
        }

        if (self.peekCode().tag == .question) {
            const q = self.nextCode();
            const ptr = try self.allocator.create(ast.TypeExpr);
            ptr.* = result;
            result = .{ .optional = ptr };
            end_span = q.span;
        }

        return .{
            .expr = result,
            .span = Span.join(name_tok.span, end_span),
        };
    }

    fn parseModel(self: *Parser) ParseError!ast.ModelDecl {
        const kw = try self.expectCode(.kw_model, "'model'");
        const name = try self.expectCode(.identifier, "model name");
        _ = try self.expectCode(.lbrace, "'{'");

        var fields: std.ArrayListUnmanaged(ast.ModelField) = .empty;
        while (self.peekCode().tag != .rbrace) {
            if (self.peekCode().tag == .eof) return self.fail(kw.span, "unterminated model declaration");
            const field_name = try self.expectFieldName("model field name");
            _ = try self.expectCode(.colon, "':'");
            const field_type = try self.parseTypeExpr();
            if (self.peekCode().tag == .comma or self.peekCode().tag == .semicolon) _ = self.nextCode();
            try fields.append(self.allocator, .{
                .name = field_name.lexeme,
                .type_expr = field_type.expr,
                .span = Span.join(field_name.span, field_type.span),
            });
        }
        const close = try self.expectCode(.rbrace, "'}'");

        return .{
            .name = name.lexeme,
            .fields = try fields.toOwnedSlice(self.allocator),
            .span = Span.join(kw.span, close.span),
        };
    }

    fn parsePort(self: *Parser) ParseError!ast.PortDecl {
        const kw = try self.expectCode(.kw_port, "'port'");
        const name = try self.expectCode(.identifier, "port name");
        _ = try self.expectCode(.lbrace, "'{'");

        var sources: std.ArrayListUnmanaged(ast.PortSource) = .empty;
        var intents: std.ArrayListUnmanaged(ast.PortIntent) = .empty;

        while (self.peekCode().tag != .rbrace) {
            const tok = self.peekCode();
            switch (tok.tag) {
                .kw_in => {
                    const start = self.nextCode();
                    const src_name = try self.expectFieldName("port source name");
                    _ = try self.expectCode(.colon, "':'");
                    const src_type = try self.parseTypeExpr();
                    if (self.peekCode().tag == .semicolon) _ = self.nextCode();
                    try sources.append(self.allocator, .{
                        .name = src_name.lexeme,
                        .type_expr = src_type.expr,
                        .span = Span.join(start.span, src_type.span),
                    });
                },
                .kw_out => {
                    const start = self.nextCode();
                    const intent_name = try self.expectFieldName("port intent name");
                    _ = try self.expectCode(.lparen, "'('");
                    var params: std.ArrayListUnmanaged(ast.PortIntentParam) = .empty;
                    if (self.peekCode().tag != .rparen) {
                        while (true) {
                            const p_name = try self.expectFieldName("intent parameter name");
                            _ = try self.expectCode(.colon, "':'");
                            const p_type = try self.parseTypeExpr();
                            try params.append(self.allocator, .{
                                .name = p_name.lexeme,
                                .type_expr = p_type.expr,
                                .span = Span.join(p_name.span, p_type.span),
                            });
                            if (self.peekCode().tag == .comma) {
                                _ = self.nextCode();
                                if (self.peekCode().tag == .rparen) break;
                                continue;
                            }
                            break;
                        }
                    }
                    const close_p = try self.expectCode(.rparen, "')'");
                    if (self.peekCode().tag == .semicolon) _ = self.nextCode();
                    try intents.append(self.allocator, .{
                        .name = intent_name.lexeme,
                        .params = try params.toOwnedSlice(self.allocator),
                        .span = Span.join(start.span, close_p.span),
                    });
                },
                .eof => return self.fail(kw.span, "unterminated port declaration"),
                else => return self.failFmt(tok.span, "expected 'in' or 'out' inside port '{s}', found '{s}'", .{ name.lexeme, tok.lexeme }),
            }
        }
        const close = try self.expectCode(.rbrace, "'}'");

        return .{
            .name = name.lexeme,
            .sources = try sources.toOwnedSlice(self.allocator),
            .intents = try intents.toOwnedSlice(self.allocator),
            .span = Span.join(kw.span, close.span),
        };
    }

    fn parseImport(self: *Parser) ParseError!ast.ImportDecl {
        const start = try self.expectCode(.kw_use, "'use'");
        var names: std.ArrayListUnmanaged([]const u8) = .empty;
        const braced = self.peekCode().tag == .lbrace;
        if (braced) _ = self.nextCode();

        const first = try self.expectCode(.identifier, "imported symbol name");
        try names.append(self.allocator, first.lexeme);
        while (self.peekCode().tag == .comma) {
            _ = self.nextCode();
            if (braced and self.peekCode().tag == .rbrace) break;
            const name_tok = try self.expectCode(.identifier, "imported symbol name");
            try names.append(self.allocator, name_tok.lexeme);
        }
        if (braced) _ = try self.expectCode(.rbrace, "'}'");

        _ = try self.expectCode(.kw_from, "'from'");
        const path_tok = try self.expectCode(.string, "module path string");
        const path = try self.decodeString(path_tok);
        if (self.peekCode().tag == .semicolon) _ = self.nextCode();

        return .{
            .names = try names.toOwnedSlice(self.allocator),
            .path = path,
            .span = Span.join(start.span, path_tok.span),
        };
    }

    fn parseComponent(self: *Parser) ParseError!ast.ComponentDecl {
        var exported = false;
        var start_span: ?Span = null;
        if (self.peekCode().tag == .kw_export) {
            const tok = self.nextCode();
            exported = true;
            start_span = tok.span;
        }

        const kind_tok = self.nextCode();
        const host_kind: ast.HostKind = switch (kind_tok.tag) {
            .kw_component => .component,
            .kw_view => .view,
            .kw_statusline => .statusline,
            .kw_popup => .popup,
            else => return self.fail(kind_tok.span, "expected 'component', 'view', 'statusline', or 'popup'"),
        };
        const is_view = host_kind != .component;
        if (host_kind == .statusline or host_kind == .popup) exported = true;
        const first_span = start_span orelse kind_tok.span;

        const name_tok = try self.expectCode(.identifier, "component name");

        var params: std.ArrayListUnmanaged(ast.Param) = .empty;
        var host_options: std.ArrayListUnmanaged(ast.HostOption) = .empty;

        if (host_kind == .statusline or host_kind == .popup) {
            if (self.peekCode().tag == .lparen) {
                _ = self.nextCode();
                if (self.peekCode().tag != .rparen) {
                    while (true) {
                        const opt_name = try self.expectFieldName("host option name");
                        _ = try self.expectCode(.equal, "'='");
                        const opt_val = try self.parseExpr();
                        try host_options.append(self.allocator, .{
                            .name = opt_name.lexeme,
                            .value = opt_val,
                            .span = Span.join(opt_name.span, opt_val.span),
                        });
                        if (self.peekCode().tag == .comma) {
                            _ = self.nextCode();
                            if (self.peekCode().tag == .rparen) break;
                            continue;
                        }
                        break;
                    }
                }
                _ = try self.expectCode(.rparen, "')'");
            }
        } else {
            _ = try self.expectCode(.lparen, "'('");
            if (self.peekCode().tag != .rparen) {
                while (true) {
                    const p_name = try self.expectCode(.identifier, "parameter name");
                    var p_type: []const u8 = "Any";
                    var p_end = p_name.span;
                    if (self.peekCode().tag == .colon) {
                        _ = self.nextCode();
                        const type_tok = try self.parseTypeName();
                        p_type = type_tok.name;
                        p_end = type_tok.span;
                    }
                    var default_expr: ?*const ast.Expr = null;
                    if (self.peekCode().tag == .equal) {
                        _ = self.nextCode();
                        default_expr = try self.parseExpr();
                        p_end = default_expr.?.span;
                    }
                    try params.append(self.allocator, .{
                        .name = p_name.lexeme,
                        .type_name = p_type,
                        .default = default_expr,
                        .span = Span.join(p_name.span, p_end),
                    });
                    if (self.peekCode().tag == .comma) {
                        _ = self.nextCode();
                        if (self.peekCode().tag == .rparen) break;
                        continue;
                    }
                    break;
                }
            }
            _ = try self.expectCode(.rparen, "')'");
        }
        _ = try self.expectCode(.lbrace, "'{'");

        var states: std.ArrayListUnmanaged(ast.StateDecl) = .empty;
        var derives: std.ArrayListUnmanaged(ast.DeriveDecl) = .empty;
        var timers: std.ArrayListUnmanaged(ast.TimerDecl) = .empty;
        var body: std.ArrayListUnmanaged(ast.TemplateNode) = .empty;

        while (true) {
            const tok = self.peekCode();
            switch (tok.tag) {
                .rbrace => {
                    const end = self.nextCode();
                    return .{
                        .exported = exported,
                        .is_view = is_view,
                        .host_kind = host_kind,
                        .host_options = try host_options.toOwnedSlice(self.allocator),
                        .name = name_tok.lexeme,
                        .params = try params.toOwnedSlice(self.allocator),
                        .states = try states.toOwnedSlice(self.allocator),
                        .derives = try derives.toOwnedSlice(self.allocator),
                        .timers = try timers.toOwnedSlice(self.allocator),
                        .body = try body.toOwnedSlice(self.allocator),
                        .span = Span.join(first_span, end.span),
                    };
                },
                .kw_state => try states.append(self.allocator, try self.parseStateDecl()),
                .kw_derive => try derives.append(self.allocator, try self.parseDeriveDecl()),
                .kw_timer => try timers.append(self.allocator, try self.parseTimerDecl()),
                .lt => try body.append(self.allocator, .{ .element = try self.parseElement() }),
                .kw_for => try body.append(self.allocator, try self.parseForLoop()),
                .kw_when => try body.append(self.allocator, try self.parseWhenBranch()),
                .eof => return self.fail(tok.span, "unterminated component block"),
                else => return self.failFmt(tok.span, "unexpected token '{s}' inside component body", .{tok.lexeme}),
            }
        }
    }

    fn parseTypeName(self: *Parser) ParseError!struct { name: []const u8, span: Span } {
        const start = try self.expectCode(.identifier, "type name");
        var end_pos = start.span.end;
        if (self.peekCode().tag == .lt) {
            _ = self.nextCode();
            const inner = try self.parseTypeName();
            end_pos = inner.span.end;
            const close = try self.expectCode(.gt, "'>'");
            end_pos = close.span.end;
        }
        if (self.peekCode().tag == .question) {
            const q = self.nextCode();
            end_pos = q.span.end;
        }
        return .{
            .name = self.lexer.source[start.span.start..end_pos],
            .span = .{ .start = start.span.start, .end = end_pos },
        };
    }

    fn parseStateDecl(self: *Parser) ParseError!ast.StateDecl {
        const kw = try self.expectCode(.kw_state, "'state'");
        const name = try self.expectCode(.identifier, "state name");
        var type_name: ?[]const u8 = null;
        if (self.peekCode().tag == .colon) {
            _ = self.nextCode();
            const t = try self.parseTypeName();
            type_name = t.name;
        }
        _ = try self.expectCode(.equal, "'='");
        const init_expr = try self.parseExpr();
        if (self.peekCode().tag == .semicolon) _ = self.nextCode();
        return .{
            .name = name.lexeme,
            .type_name = type_name,
            .init = init_expr,
            .span = Span.join(kw.span, init_expr.span),
        };
    }

    fn parseDeriveDecl(self: *Parser) ParseError!ast.DeriveDecl {
        const kw = try self.expectCode(.kw_derive, "'derive'");
        const name = try self.expectCode(.identifier, "derived value name");
        _ = try self.expectCode(.equal, "'='");
        const value = try self.parseExpr();
        if (self.peekCode().tag == .semicolon) _ = self.nextCode();
        return .{
            .name = name.lexeme,
            .value = value,
            .span = Span.join(kw.span, value.span),
        };
    }

    fn parseTimerDecl(self: *Parser) ParseError!ast.TimerDecl {
        const kw = try self.expectCode(.kw_timer, "'timer'");
        const name = try self.expectCode(.identifier, "timer name");
        const mode_tok = try self.expectCode(.identifier, "'every' or 'after'");
        const mode: ast.TimerMode = if (std.mem.eql(u8, mode_tok.lexeme, "every"))
            .every
        else if (std.mem.eql(u8, mode_tok.lexeme, "after"))
            .after
        else
            return self.failFmt(mode_tok.span, "expected 'every' or 'after', found '{s}'", .{mode_tok.lexeme});

        const delay_ms = try self.parseExpr();
        var condition: ?*const ast.Expr = null;
        if (self.peekCode().tag == .kw_when) {
            _ = self.nextCode();
            condition = try self.parseExpr();
        }
        _ = try self.expectCode(.lbrace, "'{'");
        const action = try self.parseExpr();
        if (self.peekCode().tag == .semicolon) _ = self.nextCode();
        const close = try self.expectCode(.rbrace, "'}'");
        if (self.peekCode().tag == .semicolon) _ = self.nextCode();
        return .{
            .name = name.lexeme,
            .mode = mode,
            .delay_ms = delay_ms,
            .condition = condition,
            .action = action,
            .span = Span.join(kw.span, close.span),
        };
    }

    fn parseElement(self: *Parser) ParseError!ast.ElementNode {
        try self.enterDepth();
        defer self.depth -= 1;

        const open = try self.expectCode(.lt, "'<'");
        const tag_tok = self.lexer.nextTagAttribute();
        if (tag_tok.tag != .identifier) {
            return self.failFmt(tag_tok.span, "expected element tag name, found '{s}'", .{tag_tok.lexeme});
        }
        const is_component = tag_tok.lexeme.len > 0 and tag_tok.lexeme[0] >= 'A' and tag_tok.lexeme[0] <= 'Z';

        var attrs: std.ArrayListUnmanaged(ast.Attribute) = .empty;
        var events: std.ArrayListUnmanaged(ast.EventBinding) = .empty;

        while (true) {
            const attr_tok = self.peekTagAttribute();
            if (attr_tok.tag == .slash_gt) {
                const close = self.nextCode();
                return .{
                    .tag = tag_tok.lexeme,
                    .is_component = is_component,
                    .attrs = try attrs.toOwnedSlice(self.allocator),
                    .events = try events.toOwnedSlice(self.allocator),
                    .children = &.{},
                    .span = Span.join(open.span, close.span),
                };
            }
            if (attr_tok.tag == .gt) {
                _ = self.nextCode();
                break;
            }
            if (attr_tok.tag == .eof) {
                return self.failFmt(open.span, "unterminated opening tag '<{s}'", .{tag_tok.lexeme});
            }

            const name_tok = self.lexer.nextTagAttribute();
            if (name_tok.tag != .identifier) {
                return self.failFmt(name_tok.span, "expected attribute name, found '{s}'", .{name_tok.lexeme});
            }

            if (std.mem.startsWith(u8, name_tok.lexeme, "on:")) {
                const event_name = name_tok.lexeme["on:".len..];
                if (event_name.len == 0) return self.fail(name_tok.span, "missing event name after 'on:'");
                _ = try self.expectCode(.equal, "'='");
                _ = try self.expectCode(.lbrace, "'{'");
                const handler = try self.parseExpr();
                const close_brace = try self.expectCode(.rbrace, "'}'");
                try events.append(self.allocator, .{
                    .event = event_name,
                    .handler = handler,
                    .span = Span.join(name_tok.span, close_brace.span),
                });
                continue;
            }

            var value: ast.AttrValue = .bare_true;
            var end_span = name_tok.span;
            if (self.peekCode().tag == .equal) {
                _ = self.nextCode();
                const val_tok = self.peekCode();
                if (val_tok.tag == .string) {
                    const str_tok = self.nextCode();
                    value = .{ .string = try self.decodeString(str_tok) };
                    end_span = str_tok.span;
                } else if (val_tok.tag == .lbrace) {
                    _ = self.nextCode();
                    const expr = try self.parseExpr();
                    const close_brace = try self.expectCode(.rbrace, "'}'");
                    value = .{ .expr = expr };
                    end_span = close_brace.span;
                } else {
                    return self.failFmt(val_tok.span, "attribute '{s}' requires a string or {{expression}}", .{name_tok.lexeme});
                }
            }

            try attrs.append(self.allocator, .{
                .name = name_tok.lexeme,
                .value = value,
                .span = Span.join(name_tok.span, end_span),
            });
        }

        const is_text_element = std.mem.eql(u8, tag_tok.lexeme, "text") or std.mem.eql(u8, tag_tok.lexeme, "tspan");
        const children = try self.parseChildren(is_text_element, false);

        const close_open = try self.expectCode(.lt_slash, "'</'");
        const close_tag = self.lexer.nextTagAttribute();
        if (close_tag.tag != .identifier) {
            return self.failFmt(close_tag.span, "expected closing tag name, found '{s}'", .{close_tag.lexeme});
        }
        if (!std.mem.eql(u8, close_tag.lexeme, tag_tok.lexeme)) {
            return self.failFmt(
                close_tag.span,
                "mismatched closing tag '</{s}>', expected '</{s}>'",
                .{ close_tag.lexeme, tag_tok.lexeme },
            );
        }
        const close_gt = try self.expectCode(.gt, "'>'");
        _ = close_open;

        return .{
            .tag = tag_tok.lexeme,
            .is_component = is_component,
            .attrs = try attrs.toOwnedSlice(self.allocator),
            .events = try events.toOwnedSlice(self.allocator),
            .children = children,
            .span = Span.join(open.span, close_gt.span),
        };
    }

    fn parseChildren(self: *Parser, allow_raw_text: bool, stop_at_rbrace: bool) ParseError![]const ast.TemplateNode {
        var children: std.ArrayListUnmanaged(ast.TemplateNode) = .empty;

        while (true) {
            if (allow_raw_text) {
                if (self.peekIndentedControlFlow()) |kw_pos| {
                    self.lexer.pos = kw_pos;
                    if (self.lexer.peekKeywordInChildren()) |kw| {
                        if (kw == .kw_for) {
                            try children.append(self.allocator, try self.parseForLoop());
                            continue;
                        }
                        if (kw == .kw_when) {
                            try children.append(self.allocator, try self.parseWhenBranch());
                            continue;
                        }
                    }
                }
            }

            if (!allow_raw_text) {
                self.lexer.skipWhitespaceAndComments();
            }

            const c = self.lexer.peekChar() orelse break;
            if (stop_at_rbrace and c == '}') break;

            if (c == '<') {
                if (self.lexer.pos + 1 < self.lexer.source.len and self.lexer.source[self.lexer.pos + 1] == '/') {
                    break;
                }
                try children.append(self.allocator, .{ .element = try self.parseElement() });
                continue;
            }

            if (c == '{') {
                const open = self.nextCode();
                const expr = try self.parseExpr();
                const close = try self.expectCode(.rbrace, "'}'");
                try children.append(self.allocator, .{ .expr = .{
                    .expr = expr,
                    .span = Span.join(open.span, close.span),
                } });
                continue;
            }

            if (allow_raw_text) {
                if (self.peekIndentedControlFlow()) |kw_pos| {
                    self.lexer.pos = kw_pos;
                    if (self.lexer.peekKeywordInChildren()) |kw| {
                        if (kw == .kw_for) {
                            try children.append(self.allocator, try self.parseForLoop());
                            continue;
                        }
                        if (kw == .kw_when) {
                            try children.append(self.allocator, try self.parseWhenBranch());
                            continue;
                        }
                    }
                }
            }

            if (!allow_raw_text) {
                if (self.lexer.peekKeywordInChildren()) |kw| {
                    if (kw == .kw_for) {
                        try children.append(self.allocator, try self.parseForLoop());
                        continue;
                    }
                    if (kw == .kw_when) {
                        try children.append(self.allocator, try self.parseWhenBranch());
                        continue;
                    }
                }
                const bad = self.nextCode();
                return self.failFmt(bad.span, "unexpected token '{s}' in element children", .{bad.lexeme});
            }

            if (self.lexer.scanTemplateText()) |chunk| {
                const has_newline = std.mem.indexOfAny(u8, chunk.lexeme, "\r\n") != null;
                const trimmed = std.mem.trim(u8, chunk.lexeme, " \t\r\n");
                if (!has_newline or trimmed.len > 0) {
                    const normalized = try self.normalizeTextChunk(chunk.lexeme);
                    if (normalized.len > 0) {
                        try children.append(self.allocator, .{ .text = .{
                            .value = normalized,
                            .span = chunk.span,
                        } });
                    }
                }
            } else {
                break;
            }
        }

        return children.toOwnedSlice(self.allocator);
    }

    fn peekIndentedControlFlow(self: *const Parser) ?usize {
        var idx = self.lexer.pos;
        var saw_newline = false;
        while (idx < self.lexer.source.len) : (idx += 1) {
            const ch = self.lexer.source[idx];
            if (ch == '\n') {
                saw_newline = true;
            } else if (ch == ' ' or ch == '\t' or ch == '\r') {
                continue;
            } else {
                break;
            }
        }
        if (!saw_newline) return null;
        const rest = self.lexer.source[idx..];
        if (std.mem.startsWith(u8, rest, "when ") or std.mem.startsWith(u8, rest, "for ")) {
            return idx;
        }
        return null;
    }

    fn parseForLoop(self: *Parser) ParseError!ast.TemplateNode {
        try self.enterDepth();
        defer self.depth -= 1;

        const kw = try self.expectCode(.kw_for, "'for'");
        const item = try self.expectCode(.identifier, "loop variable name");
        _ = try self.expectCode(.kw_in, "'in'");
        const iterable = try self.parseExpr();
        _ = try self.expectCode(.kw_key, "'key'");
        const key_expr = try self.parseExpr();
        _ = try self.expectCode(.lbrace, "'{'");
        const body = try self.parseChildren(false, true);
        const close = try self.expectCode(.rbrace, "'}'");

        return .{ .for_loop = .{
            .item = item.lexeme,
            .iterable = iterable,
            .key = key_expr,
            .body = body,
            .span = Span.join(kw.span, close.span),
        } };
    }

    fn parseWhenBranch(self: *Parser) ParseError!ast.TemplateNode {
        try self.enterDepth();
        defer self.depth -= 1;

        const kw = try self.expectCode(.kw_when, "'when'");
        if (self.peekCode().tag == .kw_let) {
            _ = self.nextCode();
            const binding = try self.expectCode(.identifier, "binding name after 'when let'");
            _ = try self.expectCode(.equal, "'='");
            const value = try self.parseExpr();
            _ = try self.expectCode(.lbrace, "'{'");
            const then_body = try self.parseChildren(false, true);
            var end = try self.expectCode(.rbrace, "'}'");

            var else_body: []const ast.TemplateNode = &.{};
            if (self.peekCode().tag == .kw_else) {
                _ = self.nextCode();
                _ = try self.expectCode(.lbrace, "'{'");
                else_body = try self.parseChildren(false, true);
                end = try self.expectCode(.rbrace, "'}'");
            }

            return .{ .when_let = .{
                .binding = binding.lexeme,
                .value = value,
                .then_body = then_body,
                .else_body = else_body,
                .span = Span.join(kw.span, end.span),
            } };
        }

        const condition = try self.parseExpr();
        _ = try self.expectCode(.lbrace, "'{'");
        const then_body = try self.parseChildren(false, true);
        var end = try self.expectCode(.rbrace, "'}'");

        var else_body: []const ast.TemplateNode = &.{};
        if (self.peekCode().tag == .kw_else) {
            _ = self.nextCode();
            _ = try self.expectCode(.lbrace, "'{'");
            else_body = try self.parseChildren(false, true);
            end = try self.expectCode(.rbrace, "'}'");
        }

        return .{ .when_branch = .{
            .condition = condition,
            .then_body = then_body,
            .else_body = else_body,
            .span = Span.join(kw.span, end.span),
        } };
    }

    fn parseExpr(self: *Parser) ParseError!*const ast.Expr {
        try self.enterDepth();
        defer self.depth -= 1;

        if (self.peekCode().tag == .kw_if) {
            return self.parseIfExpr();
        }

        const lhs = try self.parseTernary();
        if (self.peekCode().tag == .equal) {
            _ = self.nextCode();
            const target_name = switch (lhs.kind) {
                .ident => |name| name,
                else => return self.fail(lhs.span, "left-hand side of assignment must be a state identifier"),
            };
            const rhs = try self.parseExpr();
            return self.allocExpr(Span.join(lhs.span, rhs.span), .{
                .assign = .{ .target = target_name, .value = rhs },
            });
        }
        return lhs;
    }

    fn parseIfExpr(self: *Parser) ParseError!*const ast.Expr {
        const kw = try self.expectCode(.kw_if, "'if'");
        const cond = try self.parseTernary();
        _ = try self.expectCode(.kw_then, "'then'");
        const then_expr = try self.parseExpr();
        _ = try self.expectCode(.kw_else, "'else'");
        const else_expr = try self.parseExpr();
        return self.allocExpr(Span.join(kw.span, else_expr.span), .{
            .conditional = .{ .condition = cond, .then_expr = then_expr, .else_expr = else_expr },
        });
    }

    fn parseTernary(self: *Parser) ParseError!*const ast.Expr {
        const cond = try self.parseOr();
        if (self.peekCode().tag == .question) {
            _ = self.nextCode();
            const then_expr = try self.parseExpr();
            _ = try self.expectCode(.colon, "':'");
            const else_expr = try self.parseExpr();
            return self.allocExpr(Span.join(cond.span, else_expr.span), .{
                .conditional = .{ .condition = cond, .then_expr = then_expr, .else_expr = else_expr },
            });
        }
        return cond;
    }

    fn parseOr(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseAnd();
        while (self.peekCode().tag == .or_or) {
            _ = self.nextCode();
            const right = try self.parseAnd();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = .@"or", .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseAnd(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseEquality();
        while (self.peekCode().tag == .and_and) {
            _ = self.nextCode();
            const right = try self.parseEquality();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = .@"and", .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseEquality(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseComparison();
        while (true) {
            const op: ast.BinaryOp = switch (self.peekCode().tag) {
                .eq_eq => .eq,
                .not_eq => .neq,
                else => break,
            };
            _ = self.nextCode();
            const right = try self.parseComparison();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = op, .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseComparison(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseAdditive();
        while (true) {
            const next_tok = self.peekCode();
            if (next_tok.tag == .lt and self.paren_depth == 0 and self.hasNewlineBefore(next_tok.span.start)) {
                break;
            }
            const op: ast.BinaryOp = switch (next_tok.tag) {
                .lt => .lt,
                .lt_eq => .lte,
                .gt => .gt,
                .gt_eq => .gte,
                else => break,
            };
            _ = self.nextCode();
            const right = try self.parseAdditive();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = op, .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseAdditive(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseMultiplicative();
        while (true) {
            const op: ast.BinaryOp = switch (self.peekCode().tag) {
                .plus => .add,
                .minus => .sub,
                else => break,
            };
            _ = self.nextCode();
            const right = try self.parseMultiplicative();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = op, .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseMultiplicative(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parseUnary();
        while (true) {
            const op: ast.BinaryOp = switch (self.peekCode().tag) {
                .star => .mul,
                .slash => .div,
                else => break,
            };
            _ = self.nextCode();
            const right = try self.parseUnary();
            expr = try self.allocExpr(Span.join(expr.span, right.span), .{
                .binary = .{ .op = op, .left = expr, .right = right },
            });
        }
        return expr;
    }

    fn parseUnary(self: *Parser) ParseError!*const ast.Expr {
        const tok = self.peekCode();
        if (tok.tag == .bang or tok.tag == .minus) {
            _ = self.nextCode();
            const operand = try self.parseUnary();
            return self.allocExpr(Span.join(tok.span, operand.span), .{
                .unary = .{
                    .op = if (tok.tag == .bang) .not else .negate,
                    .operand = operand,
                },
            });
        }
        return self.parsePostfix();
    }

    fn parsePostfix(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            switch (self.peekCode().tag) {
                .dot => {
                    _ = self.nextCode();
                    const field = try self.expectFieldName("field name");
                    expr = try self.allocExpr(Span.join(expr.span, field.span), .{
                        .member = .{ .object = expr, .field = field.lexeme },
                    });
                },
                .lparen => {
                    _ = self.nextCode();
                    var args: std.ArrayListUnmanaged(*const ast.Expr) = .empty;
                    if (self.peekCode().tag != .rparen) {
                        while (true) {
                            try args.append(self.allocator, try self.parseExpr());
                            if (self.peekCode().tag == .comma) {
                                _ = self.nextCode();
                                if (self.peekCode().tag == .rparen) break;
                                continue;
                            }
                            break;
                        }
                    }
                    const close = try self.expectCode(.rparen, "')'");
                    expr = try self.allocExpr(Span.join(expr.span, close.span), .{
                        .call = .{
                            .callee = expr,
                            .args = try args.toOwnedSlice(self.allocator),
                        },
                    });
                },
                .lbracket => {
                    _ = self.nextCode();
                    const key_expr = try self.parseExpr();
                    const close = try self.expectCode(.rbracket, "']'");
                    expr = try self.allocExpr(Span.join(expr.span, close.span), .{
                        .index = .{ .object = expr, .key = key_expr },
                    });
                },
                else => break,
            }
        }
        return expr;
    }

    fn parsePrimary(self: *Parser) ParseError!*const ast.Expr {
        const tok = self.nextCode();
        switch (tok.tag) {
            .string => return self.allocExpr(tok.span, .{ .string = try self.decodeString(tok) }),
            .number => return self.allocExpr(tok.span, .{ .number = tok.lexeme }),
            .kw_true => return self.allocExpr(tok.span, .{ .boolean = true }),
            .kw_false => return self.allocExpr(tok.span, .{ .boolean = false }),
            .kw_none => return self.allocExpr(tok.span, .none),
            .identifier => return self.allocExpr(tok.span, .{ .ident = tok.lexeme }),
            .lparen => {
                self.paren_depth += 1;
                defer self.paren_depth -= 1;
                const inner = try self.parseExpr();
                _ = try self.expectCode(.rparen, "')'");
                return inner;
            },
            .lbracket => {
                var items: std.ArrayListUnmanaged(*const ast.Expr) = .empty;
                if (self.peekCode().tag != .rbracket) {
                    while (true) {
                        try items.append(self.allocator, try self.parseExpr());
                        if (self.peekCode().tag == .comma) {
                            _ = self.nextCode();
                            if (self.peekCode().tag == .rbracket) break;
                            continue;
                        }
                        break;
                    }
                }
                const close = try self.expectCode(.rbracket, "']'");
                return self.allocExpr(Span.join(tok.span, close.span), .{
                    .array = try items.toOwnedSlice(self.allocator),
                });
            },
            .lbrace => {
                var fields: std.ArrayListUnmanaged(ast.RecordField) = .empty;
                if (self.peekCode().tag != .rbrace) {
                    while (true) {
                        const field_name = try self.expectFieldName("record field name");
                        _ = try self.expectCode(.colon, "':'");
                        const val = try self.parseExpr();
                        try fields.append(self.allocator, .{
                            .name = field_name.lexeme,
                            .value = val,
                            .span = Span.join(field_name.span, val.span),
                        });
                        if (self.peekCode().tag == .comma) {
                            _ = self.nextCode();
                            if (self.peekCode().tag == .rbrace) break;
                            continue;
                        }
                        break;
                    }
                }
                const close = try self.expectCode(.rbrace, "'}'");
                return self.allocExpr(Span.join(tok.span, close.span), .{
                    .record = try fields.toOwnedSlice(self.allocator),
                });
            },
            else => return self.failFmt(tok.span, "expected expression, found '{s}'", .{tok.lexeme}),
        }
    }

    fn normalizeTextChunk(self: *Parser, raw: []const u8) ParseError![]const u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        var prev_space = false;
        for (raw) |c| {
            if (c == '\r' or c == '\n' or c == '\t') {
                if (!prev_space) {
                    try out.append(self.allocator, ' ');
                    prev_space = true;
                }
            } else if (c == ' ') {
                if (!prev_space) {
                    try out.append(self.allocator, ' ');
                    prev_space = true;
                }
            } else {
                try out.append(self.allocator, c);
                prev_space = false;
            }
        }
        return out.toOwnedSlice(self.allocator);
    }

    fn decodeString(self: *Parser, tok: Token) ParseError![]const u8 {
        if (tok.lexeme.len < 2) return self.fail(tok.span, "unterminated string literal");
        const inner = tok.lexeme[1 .. tok.lexeme.len - 1];
        var out: std.ArrayListUnmanaged(u8) = .empty;
        var i: usize = 0;
        while (i < inner.len) : (i += 1) {
            if (inner[i] == '\\' and i + 1 < inner.len) {
                i += 1;
                const escaped: u8 = switch (inner[i]) {
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    '\\' => '\\',
                    '"' => '"',
                    '\'' => '\'',
                    else => return self.failFmt(tok.span, "unsupported escape '\\{c}'", .{inner[i]}),
                };
                try out.append(self.allocator, escaped);
            } else {
                try out.append(self.allocator, inner[i]);
            }
        }
        return out.toOwnedSlice(self.allocator);
    }

    fn allocExpr(self: *Parser, span: Span, kind: ast.Expr.Kind) ParseError!*const ast.Expr {
        const node = try self.allocator.create(ast.Expr);
        node.* = .{ .span = span, .kind = kind };
        return node;
    }

    fn enterDepth(self: *Parser) ParseError!void {
        if (self.depth >= max_nesting_depth) {
            const pos: u32 = @intCast(@min(self.lexer.pos, self.lexer.source.len));
            return self.fail(Span.point(pos), "maximum nesting depth exceeded");
        }
        self.depth += 1;
    }

    fn hasNewlineBefore(self: *const Parser, target_pos: u32) bool {
        const start = @min(self.lexer.pos, self.lexer.source.len);
        const end = @min(@as(usize, target_pos), self.lexer.source.len);
        if (end <= start) return false;
        return std.mem.indexOfScalar(u8, self.lexer.source[start..end], '\n') != null;
    }

    fn peekCode(self: *const Parser) Token {
        var copy = self.lexer;
        return copy.nextCode();
    }

    fn peekTagAttribute(self: *const Parser) Token {
        var copy = self.lexer;
        return copy.nextTagAttribute();
    }

    fn nextCode(self: *Parser) Token {
        return self.lexer.nextCode();
    }

    fn expectFieldName(self: *Parser, label: []const u8) ParseError!Token {
        const tok = self.nextCode();
        if (tok.tag == .identifier or isContextualKeyword(tok.tag)) return tok;
        return self.failFmt(tok.span, "expected {s}, found '{s}'", .{ label, tok.lexeme });
    }

    fn isContextualKeyword(tag: Tag) bool {
        return switch (tag) {
            .kw_use,
            .kw_from,
            .kw_export,
            .kw_model,
            .kw_port,
            .kw_out,
            .kw_component,
            .kw_view,
            .kw_statusline,
            .kw_popup,
            .kw_state,
            .kw_derive,
            .kw_in,
            .kw_key,
            .kw_when,
            .kw_let,
            => true,
            else => false,
        };
    }

    fn expectCode(self: *Parser, expected: Tag, label: []const u8) ParseError!Token {
        const tok = self.nextCode();
        if (tok.tag != expected) {
            return self.failFmt(tok.span, "expected {s}, found '{s}'", .{ label, tok.lexeme });
        }
        return tok;
    }

    fn fail(self: *Parser, span: Span, message: []const u8) ParseError {
        try self.diagnostics.addError(self.allocator, span, message);
        return error.InvalidSyntax;
    }

    fn failFmt(self: *Parser, span: Span, comptime fmt: []const u8, args: anytype) ParseError {
        try self.diagnostics.addErrorFmt(self.allocator, span, fmt, args);
        return error.InvalidSyntax;
    }
};

test "Parser parses SVG-templated component with defs, state, derive, loops, and events" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var diags: DiagnosticList = .{};

    const src =
        \\use Badge from "./Badge.pact"
        \\
        \\<defs>
        \\  <g id="card" stroke="#444" rx={4} />
        \\</defs>
        \\
        \\export component ToolRow(call: Call) {
        \\  state expanded: Bool = false
        \\  derive tone = if call.status == "failed" then theme.error else theme.accent
        \\  <g direction="column" on:activate={expanded = !expanded}>
        \\    <svg width={2} height={1} viewBox="0 0 16 16" fallback="*">
        \\      <circle cx={8} cy={8} r={5} fill={tone} />
        \\    </svg>
        \\    <text fill={tone} font-weight="bold">{call.title}</text>
        \\    <Badge label={call.status} />
        \\    when expanded {
        \\      for diff in call.diffs key diff.path {
        \\        <rect style="#card">
        \\          <text>{diff.path}</text>
        \\        </rect>
        \\      }
        \\    }
        \\  </g>
        \\}
    ;

    var parser = Parser.init(arena.allocator(), src, &diags);
    const mod = try parser.parseModuleLeaky();
    try std.testing.expect(!diags.hasErrors());
    try std.testing.expectEqual(@as(usize, 1), mod.imports.len);
    try std.testing.expectEqual(@as(usize, 1), mod.defs.len);
    try std.testing.expectEqual(@as(usize, 1), mod.components.len);
    try std.testing.expectEqualStrings("ToolRow", mod.components[0].name);
    try std.testing.expectEqual(@as(usize, 1), mod.components[0].states.len);
    try std.testing.expectEqual(@as(usize, 1), mod.components[0].derives.len);
}
