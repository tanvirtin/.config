const std = @import("std");
const span_mod = @import("span.zig");
const diag_mod = @import("diagnostic.zig");
const tok_mod = @import("token.zig");
const lex_mod = @import("lexer.zig");
const ast = @import("ast.zig");

const Span = span_mod.Span;
const Token = tok_mod.Token;
const Kind = tok_mod.Kind;

pub const ParseError = error{
    SyntaxError,
    OutOfMemory,
};

pub fn parse(
    gpa: std.mem.Allocator,
    source: []const u8,
    diags: *diag_mod.Bag,
) !ast.ParsedAst {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();

    const tokens = try lex_mod.Lexer.tokenize(source, arena.allocator(), gpa, diags);
    var p = Parser{
        .gpa = gpa,
        .arena = arena.allocator(),
        .source = source,
        .tokens = tokens,
        .diags = diags,
    };

    const program = p.parseProgram() catch |err| switch (err) {
        error.SyntaxError => return error.SyntaxError,
        error.OutOfMemory => return error.OutOfMemory,
    };

    if (diags.hasErrors()) return error.SyntaxError;

    return .{
        .arena = arena,
        .program = program,
        .tokens = tokens,
    };
}

const Parser = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    source: []const u8,
    tokens: []Token,
    pos: usize = 0,
    diags: *diag_mod.Bag,
    allow_struct_lit: bool = true,

    fn current(self: *const Parser) Token {
        if (self.pos >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[self.pos];
    }

    fn peekKind(self: *const Parser, offset: usize) Kind {
        const idx = self.pos + offset;
        if (idx >= self.tokens.len) return .eof;
        return self.tokens[idx].kind;
    }

    fn peekNonNewlineKind(self: *const Parser, offset: usize) Kind {
        var idx = self.pos;
        var seen: usize = 0;
        while (idx < self.tokens.len) : (idx += 1) {
            if (self.tokens[idx].kind == .newline) continue;
            if (seen == offset) return self.tokens[idx].kind;
            seen += 1;
        }
        return .eof;
    }

    fn advance(self: *Parser) Token {
        const tok = self.current();
        if (self.pos < self.tokens.len - 1) self.pos += 1;
        return tok;
    }

    fn skipNewlines(self: *Parser) void {
        while (self.current().kind == .newline) {
            self.pos += 1;
        }
    }

    fn skipSeparators(self: *Parser) void {
        while (self.current().kind == .newline or self.current().kind == .semicolon) {
            self.pos += 1;
        }
    }

    fn textOf(self: *const Parser, tok: Token) []const u8 {
        return tok.span.slice(self.source);
    }

    fn expect(self: *Parser, kind: Kind, expected: []const u8) ParseError!Token {
        const tok = self.current();
        if (tok.kind == kind) return self.advance();
        try self.diags.addErrorFmt(self.gpa, tok.span, "expected {s}, found '{s}'", .{
            expected,
            self.textOf(tok),
        });
        return error.SyntaxError;
    }

    fn expectIdent(self: *Parser, context: []const u8) ParseError!Token {
        return self.expect(.ident, context);
    }

    fn expectFieldName(self: *Parser) ParseError!Token {
        return switch (self.current().kind) {
            .kw_event, .kw_key, .kw_state, .kw_panel, .kw_popup, .kw_view, .kw_timer, .kw_port, .kw_statusline => self.advance(),
            else => self.expectIdent("field name"),
        };
    }

    fn failAt(self: *Parser, sp: Span, msg: []const u8) ParseError {
        try self.diags.addError(self.gpa, sp, msg);
        return error.SyntaxError;
    }

    fn parseProgram(self: *Parser) ParseError!ast.Program {
        var uses: std.ArrayListUnmanaged(ast.UseDecl) = .empty;
        var decls: std.ArrayListUnmanaged(ast.Decl) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .eof) break;
            if (self.current().kind == .kw_use) {
                try uses.append(self.arena, try self.parseUseDecl());
                continue;
            }
            const d = try self.parseDecl();
            try decls.append(self.arena, d);
        }
        return .{
            .uses = try uses.toOwnedSlice(self.arena),
            .decls = try decls.toOwnedSlice(self.arena),
        };
    }

    fn parseUseDecl(self: *Parser) ParseError!ast.UseDecl {
        const kw = try self.expect(.kw_use, "'use'");
        const path_start = self.current().span.start;
        var path_end = path_start;
        // Parse module path: `./foo/bar`, `../shared/icons`, or `foo/bar`
        while (true) {
            const k = self.current().kind;
            if (k == .dot or k == .dot_dot or k == .slash or k == .ident or k == .minus) {
                self.tokens[self.pos].role = .path;
                const tok = self.advance();
                path_end = tok.span.end;
                // Stop if next token has whitespace before it (not contiguous path)
                if (self.current().span.start > path_end) break;
            } else {
                break;
            }
        }
        if (path_end == path_start) {
            return self.failAt(self.current().span, "expected module path after 'use'");
        }
        const path_sp: Span = .{ .start = path_start, .end = path_end };
        const mod_path = path_sp.slice(self.source);

        var items: std.ArrayListUnmanaged(ast.ImportItem) = .empty;
        var alias: ?[]const u8 = null;
        var end_sp = path_sp;

        if (self.current().kind == .l_brace) {
            _ = self.advance();
            while (true) {
                self.skipNewlines();
                if (self.current().kind == .r_brace) break;
                const itok = try self.expectIdent("imported symbol name");
                var ialias: ?[]const u8 = null;
                var iend = itok.span;
                if (self.current().kind == .kw_as) {
                    _ = self.advance();
                    const atok = try self.expectIdent("import alias");
                    ialias = self.textOf(atok);
                    iend = atok.span;
                }
                try items.append(self.arena, .{
                    .span = itok.span.join(iend),
                    .name = self.textOf(itok),
                    .alias = ialias,
                });
                self.skipNewlines();
                if (self.current().kind == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
            const rb = try self.expect(.r_brace, "'}'");
            end_sp = rb.span;
        } else if (self.current().kind == .kw_as) {
            _ = self.advance();
            const atok = try self.expectIdent("module alias");
            alias = self.textOf(atok);
            end_sp = atok.span;
        }

        return .{
            .span = kw.span.join(end_sp),
            .path = mod_path,
            .items = try items.toOwnedSlice(self.arena),
            .alias = alias,
        };
    }

    fn parseDecl(self: *Parser) ParseError!ast.Decl {
        const start = self.current().span;
        var is_exported = false;
        if (self.current().kind == .kw_export) {
            _ = self.advance();
            is_exported = true;
            self.skipNewlines();
        }
        return switch (self.current().kind) {
            .kw_const => try self.parseConstDecl(start, is_exported),
            .kw_struct => try self.parseStructDecl(start, is_exported),
            .kw_enum => try self.parseEnumDecl(start, is_exported),
            .kw_fn => try self.parseFnDecl(start, is_exported),
            .kw_extern => try self.parseExternDecl(start, is_exported),
            .kw_store => try self.parseStoreDecl(start, is_exported),
            .kw_view => try self.parseViewDecl(start, is_exported, .view),
            .kw_statusline => try self.parseViewDecl(start, is_exported, .statusline),
            .kw_popup => try self.parseViewDecl(start, is_exported, .popup),
            .kw_panel => try self.parseViewDecl(start, is_exported, .panel),
            else => {
                try self.diags.addErrorFmt(self.gpa, self.current().span, "expected top-level declaration, found '{s}'", .{
                    self.textOf(self.current()),
                });
                return error.SyntaxError;
            },
        };
    }

    fn parseConstDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_const, "'const'");
        const name_tok = try self.expectIdent("constant name");
        var type_ann: ?ast.TypeExpr = null;
        if (self.current().kind == .colon) {
            _ = self.advance();
            type_ann = try self.parseType();
        }
        _ = try self.expect(.eq, "'='");
        self.skipNewlines();
        const val = try self.parseExpr();
        return .{
            .span = start.join(val.span),
            .is_exported = is_exported,
            .kind = .{ .const_decl = .{
                .name = self.textOf(name_tok),
                .type_ann = type_ann,
                .value = val,
            } },
        };
    }

    fn parseStructDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_struct, "'struct'");
        const name_tok = try self.expectIdent("struct name");
        self.skipNewlines();
        _ = try self.expect(.l_brace, "'{'");

        var fields: std.ArrayListUnmanaged(ast.StructField) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const fname = try self.expectFieldName();
            _ = try self.expect(.colon, "':'");
            const ftype = try self.parseType();
            var default_val: ?*ast.Expr = null;
            if (self.current().kind == .eq) {
                _ = self.advance();
                self.skipNewlines();
                default_val = try self.parseExpr();
            }
            const end_sp = if (default_val) |dv| dv.span else ftype.span;
            try fields.append(self.arena, .{
                .span = fname.span.join(end_sp),
                .name = self.textOf(fname),
                .type_expr = ftype,
                .default = default_val,
            });
            if (self.current().kind == .comma) _ = self.advance();
        }
        const close_tok = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close_tok.span),
            .is_exported = is_exported,
            .kind = .{ .struct_decl = .{
                .name = self.textOf(name_tok),
                .fields = try fields.toOwnedSlice(self.arena),
            } },
        };
    }

    fn parseEnumDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_enum, "'enum'");
        const name_tok = try self.expectIdent("enum name");
        var backing: ast.EnumBacking = .none;
        if (self.current().kind == .colon) {
            _ = self.advance();
            const b_tok = try self.expectIdent("backing type ('Text' or 'Number')");
            const b_name = self.textOf(b_tok);
            if (std.mem.eql(u8, b_name, "Text")) {
                backing = .text;
            } else if (std.mem.eql(u8, b_name, "Number")) {
                backing = .number;
            } else {
                return self.failAt(b_tok.span, "enum backing type must be 'Text' or 'Number'");
            }
        }
        self.skipNewlines();
        _ = try self.expect(.l_brace, "'{'");

        var variants: std.ArrayListUnmanaged(ast.EnumVariant) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const vname = try self.expectIdent("enum variant name");
            var end_sp = vname.span;
            var params: []const ast.Param = &.{};
            var explicit_val: ?*ast.Expr = null;

            if (self.current().kind == .l_paren) {
                params = try self.parseParamList();
                end_sp = self.tokens[self.pos - 1].span;
            } else if (self.current().kind == .eq) {
                _ = self.advance();
                explicit_val = try self.parseExpr();
                end_sp = explicit_val.?.span;
            }
            try variants.append(self.arena, .{
                .span = vname.span.join(end_sp),
                .name = self.textOf(vname),
                .params = params,
                .explicit_value = explicit_val,
            });
            if (self.current().kind == .comma) _ = self.advance();
        }
        const close_tok = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close_tok.span),
            .is_exported = is_exported,
            .kind = .{ .enum_decl = .{
                .name = self.textOf(name_tok),
                .backing = backing,
                .variants = try variants.toOwnedSlice(self.arena),
            } },
        };
    }

    fn parseFnDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_fn, "'fn'");
        const name_tok = try self.expectIdent("function name");
        const params = try self.parseParamList();
        const ret = try self.parseOptionalReturnSig();
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = start.join(body.span),
            .is_exported = is_exported,
            .kind = .{ .fn_decl = .{
                .name = self.textOf(name_tok),
                .params = params,
                .ret = ret,
                .body = body,
            } },
        };
    }

    fn parseExternDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_extern, "'extern'");
        var checked = false;
        if (self.current().kind == .kw_checked) {
            _ = self.advance();
            checked = true;
        }
        const first_str = try self.expect(.string, "module path or \"c\"");
        const first_val = try lex_mod.unescapeString(self.arena, self.textOf(first_str));
        var kind: ast.ExternKind = .lua;
        var target: []const u8 = first_val;
        if (std.mem.eql(u8, first_val, "c") and self.current().kind == .string) {
            kind = .c_ffi;
            const lib_tok = self.advance();
            target = try lex_mod.unescapeString(self.arena, self.textOf(lib_tok));
        }
        self.skipNewlines();
        _ = try self.expect(.l_brace, "'{'");

        var members: std.ArrayListUnmanaged(ast.ExternMember) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const mstart = self.current().span;
            switch (self.current().kind) {
                .kw_opaque => {
                    _ = self.advance();
                    const tname = try self.expectIdent("opaque type name");
                    try members.append(self.arena, .{
                        .span = mstart.join(tname.span),
                        .kind = .{ .opaque_type = self.textOf(tname) },
                    });
                },
                .kw_fn => {
                    _ = self.advance();
                    const fname = try self.expectIdent("extern function name");
                    const params = try self.parseParamList();
                    const ret = try self.parseOptionalReturnSig();
                    var symbol: ?[]const u8 = null;
                    var end_sp = self.tokens[self.pos - 1].span;
                    if (self.current().kind == .eq) {
                        _ = self.advance();
                        const sym_tok = try self.expect(.string, "extern symbol name");
                        symbol = try lex_mod.unescapeString(self.arena, self.textOf(sym_tok));
                        end_sp = sym_tok.span;
                    }
                    try members.append(self.arena, .{
                        .span = mstart.join(end_sp),
                        .kind = .{ .fn_decl = .{
                            .name = self.textOf(fname),
                            .symbol = symbol,
                            .params = params,
                            .ret = ret,
                        } },
                    });
                },
                .kw_event => {
                    _ = self.advance();
                    const ename = try self.expectIdent("event name");
                    const params = try self.parseParamList();
                    _ = try self.expect(.eq, "'='");
                    const sub_fn = try self.expectIdent("subscribe function name");
                    _ = try self.expect(.l_paren, "'('");
                    var sub_args: std.ArrayListUnmanaged(*ast.Expr) = .empty;
                    while (true) {
                        self.skipNewlines();
                        if (self.current().kind == .r_paren) break;
                        try sub_args.append(self.arena, try self.parseExpr());
                        self.skipNewlines();
                        if (self.current().kind == .comma) {
                            _ = self.advance();
                        } else {
                            break;
                        }
                    }
                    const rp = try self.expect(.r_paren, "')'");
                    try members.append(self.arena, .{
                        .span = mstart.join(rp.span),
                        .kind = .{ .event_decl = .{
                            .name = self.textOf(ename),
                            .params = params,
                            .subscribe = .{
                                .func_name = self.textOf(sub_fn),
                                .args = try sub_args.toOwnedSlice(self.arena),
                            },
                        } },
                    });
                },
                else => return self.failAt(self.current().span, "expected 'opaque', 'fn', or 'event' inside extern block"),
            }
        }
        const close = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close.span),
            .is_exported = is_exported,
            .kind = .{ .extern_decl = .{
                .checked = checked,
                .kind = kind,
                .target = target,
                .members = try members.toOwnedSlice(self.arena),
            } },
        };
    }

    fn parseStoreDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_store, "'store'");
        const name_tok = try self.expectIdent("store name");
        self.skipNewlines();
        _ = try self.expect(.l_brace, "'{'");

        var members: std.ArrayListUnmanaged(ast.StoreMember) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const mstart = self.current().span;
            switch (self.current().kind) {
                .kw_state => {
                    _ = self.advance();
                    const sname = try self.expectIdent("state field name");
                    _ = try self.expect(.colon, "':'");
                    const sty = try self.parseType();
                    _ = try self.expect(.eq, "'='");
                    self.skipNewlines();
                    const init_e = try self.parseExpr();
                    try members.append(self.arena, .{
                        .span = mstart.join(init_e.span),
                        .kind = .{ .state_decl = .{
                            .name = self.textOf(sname),
                            .type_expr = sty,
                            .init = init_e,
                        } },
                    });
                },
                .kw_derive => {
                    _ = self.advance();
                    const dname = try self.expectIdent("derive field name");
                    var dty: ?ast.TypeExpr = null;
                    if (self.current().kind == .colon) {
                        _ = self.advance();
                        dty = try self.parseType();
                    }
                    _ = try self.expect(.eq, "'='");
                    self.skipNewlines();
                    const val_e = try self.parseExpr();
                    try members.append(self.arena, .{
                        .span = mstart.join(val_e.span),
                        .kind = .{ .derive_decl = .{
                            .name = self.textOf(dname),
                            .type_ann = dty,
                            .value = val_e,
                        } },
                    });
                },
                .kw_on => {
                    _ = self.advance();
                    var triggers: std.ArrayListUnmanaged(ast.OnTrigger) = .empty;
                    while (true) {
                        self.skipNewlines();
                        const ttok = try self.expectIdent("lifecycle or event trigger");
                        const tname = self.textOf(ttok);
                        if (std.mem.eql(u8, tname, "mount")) {
                            try triggers.append(self.arena, .mount);
                        } else if (std.mem.eql(u8, tname, "unmount")) {
                            try triggers.append(self.arena, .unmount);
                        } else if (self.current().kind == .dot) {
                            _ = self.advance();
                            const ev_tok = try self.expectIdent("event name");
                            try triggers.append(self.arena, .{ .event_path = .{
                                .qualifier = tname,
                                .name = self.textOf(ev_tok),
                            } });
                        } else {
                            try triggers.append(self.arena, .{ .event_path = .{
                                .qualifier = null,
                                .name = tname,
                            } });
                        }
                        if (self.current().kind == .comma) {
                            _ = self.advance();
                        } else {
                            break;
                        }
                    }
                    self.skipNewlines();
                    const body = try self.parseBlock();
                    try members.append(self.arena, .{
                        .span = mstart.join(body.span),
                        .kind = .{ .on_decl = .{
                            .triggers = try triggers.toOwnedSlice(self.arena),
                            .body = body,
                        } },
                    });
                },
                .kw_fn => {
                    const fd = try self.parseFnDecl(mstart, false);
                    try members.append(self.arena, .{
                        .span = fd.span,
                        .kind = .{ .fn_decl = fd.kind.fn_decl },
                    });
                },
                else => return self.failAt(self.current().span, "expected 'state', 'derive', 'on', or 'fn' inside store"),
            }
        }
        const close = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close.span),
            .is_exported = is_exported,
            .kind = .{ .store_decl = .{
                .name = self.textOf(name_tok),
                .members = try members.toOwnedSlice(self.arena),
            } },
        };
    }

    fn parseViewDecl(self: *Parser, start: Span, is_exported: bool, host_kind: ast.HostKind) ParseError!ast.Decl {
        _ = self.advance(); // view / statusline / popup / panel
        const name_tok = try self.expectIdent("view name");
        var params: []const ast.Param = &.{};
        var configs: []const ast.HostConfig = &.{};
        if (self.current().kind == .l_paren) {
            if (host_kind == .view) {
                params = try self.parseParamList();
            } else {
                configs = try self.parseHostConfigList();
            }
        }
        self.skipNewlines();
        _ = try self.expect(.l_brace, "'{'");

        var members: std.ArrayListUnmanaged(ast.ViewMember) = .empty;
        while (true) {
            self.skipSeparators();
            const k = self.current().kind;
            if (k == .lt or k == .r_brace or k == .eof) break;
            const mstart = self.current().span;
            switch (k) {
                .kw_state => {
                    _ = self.advance();
                    const sname = try self.expectIdent("state field name");
                    _ = try self.expect(.colon, "':'");
                    const sty = try self.parseType();
                    _ = try self.expect(.eq, "'='");
                    self.skipNewlines();
                    const init_e = try self.parseExpr();
                    try members.append(self.arena, .{
                        .span = mstart.join(init_e.span),
                        .kind = .{ .state_decl = .{
                            .name = self.textOf(sname),
                            .type_expr = sty,
                            .init = init_e,
                        } },
                    });
                },
                .kw_derive => {
                    _ = self.advance();
                    const dname = try self.expectIdent("derive field name");
                    var dty: ?ast.TypeExpr = null;
                    if (self.current().kind == .colon) {
                        _ = self.advance();
                        dty = try self.parseType();
                    }
                    _ = try self.expect(.eq, "'='");
                    self.skipNewlines();
                    const val_e = try self.parseExpr();
                    try members.append(self.arena, .{
                        .span = mstart.join(val_e.span),
                        .kind = .{ .derive_decl = .{
                            .name = self.textOf(dname),
                            .type_ann = dty,
                            .value = val_e,
                        } },
                    });
                },
                .kw_timer => {
                    const td = try self.parseTimerDecl();
                    try members.append(self.arena, .{
                        .span = td.span,
                        .kind = .{ .timer_decl = td },
                    });
                },
                .kw_fn => {
                    const fd = try self.parseFnDecl(mstart, false);
                    try members.append(self.arena, .{
                        .span = fd.span,
                        .kind = .{ .fn_decl = fd.kind.fn_decl },
                    });
                },
                .kw_const => {
                    const cd = try self.parseConstDecl(mstart, false);
                    try members.append(self.arena, .{
                        .span = cd.span,
                        .kind = .{ .const_decl = cd.kind.const_decl },
                    });
                },
                else => return self.failAt(self.current().span, "expected state, derive, timer, fn, const, or <svg> inside view"),
            }
        }
        const root = try self.parseSvgNode();
        self.skipSeparators();
        const close = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close.span),
            .is_exported = is_exported,
            .kind = .{ .view_decl = .{
                .name = self.textOf(name_tok),
                .host_kind = host_kind,
                .params = params,
                .host_configs = configs,
                .members = try members.toOwnedSlice(self.arena),
                .root = root,
            } },
        };
    }

    fn parseHostConfigList(self: *Parser) ParseError![]const ast.HostConfig {
        _ = try self.expect(.l_paren, "'('");
        var list: std.ArrayListUnmanaged(ast.HostConfig) = .empty;
        while (true) {
            self.skipNewlines();
            if (self.current().kind == .r_paren) break;
            const ktok = self.advance();
            if (ktok.kind != .ident and ktok.kind != .kw_key) {
                return self.failAt(ktok.span, "expected host config key");
            }
            _ = try self.expect(.colon, "':'");
            self.skipNewlines();
            const val = try self.parseExpr();
            try list.append(self.arena, .{
                .span = ktok.span.join(val.span),
                .name = self.textOf(ktok),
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
        return list.toOwnedSlice(self.arena);
    }

    fn parseTimerDecl(self: *Parser) ParseError!ast.TimerDecl {
        const kw = try self.expect(.kw_timer, "'timer'");
        const ntok = try self.expectIdent("timer name");
        const mode_tok = try self.expectIdent("'every' or 'after'");
        const mode_str = self.textOf(mode_tok);
        const tkind: ast.TimerKind = if (std.mem.eql(u8, mode_str, "every"))
            .every
        else if (std.mem.eql(u8, mode_str, "after"))
            .after
        else
            return self.failAt(mode_tok.span, "expected 'every' or 'after' after timer name");

        const saved = self.allow_struct_lit;
        self.allow_struct_lit = false;
        const delay = self.parseExpr() catch |err| {
            self.allow_struct_lit = saved;
            return err;
        };
        var when_cond: ?*ast.Expr = null;
        if (self.current().kind == .kw_when) {
            _ = self.advance();
            when_cond = self.parseExpr() catch |err| {
                self.allow_struct_lit = saved;
                return err;
            };
        }
        self.allow_struct_lit = saved;
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = kw.span.join(body.span),
            .name = self.textOf(ntok),
            .kind = tkind,
            .delay = delay,
            .when_cond = when_cond,
            .body = body,
        };
    }

    fn parseParamList(self: *Parser) ParseError![]const ast.Param {
        _ = try self.expect(.l_paren, "'('");
        var params: std.ArrayListUnmanaged(ast.Param) = .empty;
        while (true) {
            self.skipNewlines();
            if (self.current().kind == .r_paren) break;
            const pname = try self.expectIdent("parameter name");
            _ = try self.expect(.colon, "':'");
            const ptype = try self.parseType();
            var default_val: ?*ast.Expr = null;
            if (self.current().kind == .eq) {
                _ = self.advance();
                default_val = try self.parseExpr();
            }
            const end_sp = if (default_val) |dv| dv.span else ptype.span;
            try params.append(self.arena, .{
                .span = pname.span.join(end_sp),
                .name = self.textOf(pname),
                .type_expr = ptype,
                .default = default_val,
            });
            self.skipNewlines();
            if (self.current().kind == .comma) {
                _ = self.advance();
            } else {
                break;
            }
        }
        _ = try self.expect(.r_paren, "')'");
        return params.toOwnedSlice(self.arena);
    }

    fn parseOptionalReturnSig(self: *Parser) ParseError!ast.ReturnSig {
        if (self.current().kind != .arrow) return .void_ret;
        _ = self.advance();
        self.skipNewlines();
        const first = try self.parseType();
        if (self.current().kind == .comma) {
            _ = self.advance();
            self.skipNewlines();
            const err_ty = try self.parseType();
            if (!isOptionalErrorType(err_ty)) {
                return self.failAt(err_ty.span, "second return value must be 'Error?'");
            }
            return .{ .fallible = first };
        }
        if (isOptionalErrorType(first)) {
            return .{ .fallible = null };
        }
        return .{ .single = first };
    }

    fn isOptionalErrorType(t: ast.TypeExpr) bool {
        return switch (t.kind) {
            .optional => |inner| switch (inner.kind) {
                .named => |n| std.mem.eql(u8, n, "Error"),
                else => false,
            },
            else => false,
        };
    }

    fn parseType(self: *Parser) ParseError!ast.TypeExpr {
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
            ret_ptr.* = try self.parseOptionalReturnSig();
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

    fn parseBlock(self: *Parser) ParseError!ast.Block {
        const open_tok = try self.expect(.l_brace, "'{'");
        var stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        var tail: ?*ast.Expr = null;

        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace or self.current().kind == .eof) break;

            const s = try self.parseStmt();
            const had_semi = self.current().kind == .semicolon;
            self.skipSeparators();

            if (self.current().kind == .r_brace and !had_semi) {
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

        const close_tok = try self.expect(.r_brace, "'}'");
        return .{
            .span = open_tok.span.join(close_tok.span),
            .stmts = try stmts.toOwnedSlice(self.arena),
            .tail = tail,
        };
    }

    fn parseStmt(self: *Parser) ParseError!ast.Stmt {
        return switch (self.current().kind) {
            .kw_const => try self.parseBindingStmt(true),
            .kw_let => try self.parseBindingStmt(false),
            .kw_defer => try self.parseDeferStmt(),
            .kw_return => try self.parseReturnStmt(),
            .kw_break => blk: {
                const tok = self.advance();
                break :blk .{ .span = tok.span, .kind = .break_stmt };
            },
            .kw_continue => blk: {
                const tok = self.advance();
                break :blk .{ .span = tok.span, .kind = .continue_stmt };
            },
            .kw_if => try self.parseIfStmtOrExpr(),
            .kw_while => try self.parseWhileStmt(),
            .kw_for => try self.parseForStmt(),
            else => try self.parseExprOrAssignStmt(),
        };
    }

    fn parseBindingStmt(self: *Parser, is_const: bool) ParseError!ast.Stmt {
        const kw = self.advance();
        const first = try self.parsePattern();
        var second: ?ast.Pattern = null;
        if (self.current().kind == .comma) {
            _ = self.advance();
            second = try self.parsePattern();
        }
        _ = try self.expect(.eq, "'='");
        self.skipNewlines();
        const val = try self.parseExpr();
        return .{
            .span = kw.span.join(val.span),
            .kind = .{ .binding = .{
                .is_const = is_const,
                .first = first,
                .second = second,
                .value = val,
            } },
        };
    }

    fn parsePattern(self: *Parser) ParseError!ast.Pattern {
        const tok = try self.expectIdent("variable name or '_'");
        const raw = self.textOf(tok);
        const name: ?[]const u8 = if (std.mem.eql(u8, raw, "_")) null else raw;
        var type_ann: ?ast.TypeExpr = null;
        var end_sp = tok.span;
        if (self.current().kind == .colon) {
            _ = self.advance();
            type_ann = try self.parseType();
            end_sp = type_ann.?.span;
        }
        return .{
            .span = tok.span.join(end_sp),
            .name = name,
            .type_ann = type_ann,
        };
    }

    fn parseDeferStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = self.advance();
        const inner = try self.arena.create(ast.Stmt);
        if (self.current().kind == .l_brace) {
            const blk = try self.parseBlock();
            inner.* = .{ .span = blk.span, .kind = .{ .block_stmt = blk } };
        } else {
            inner.* = try self.parseStmt();
        }
        return .{
            .span = kw.span.join(inner.span),
            .kind = .{ .defer_stmt = inner },
        };
    }

    fn parseReturnStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = self.advance();
        if (self.current().kind == .newline or self.current().kind == .semicolon or
            self.current().kind == .r_brace or self.current().kind == .eof)
        {
            return .{
                .span = kw.span,
                .kind = .{ .return_stmt = .{ .first = null, .second = null } },
            };
        }
        const first = try self.parseExpr();
        var second: ?*ast.Expr = null;
        var end_sp = first.span;
        if (self.current().kind == .comma) {
            _ = self.advance();
            self.skipNewlines();
            second = try self.parseExpr();
            end_sp = second.?.span;
        }
        return .{
            .span = kw.span.join(end_sp),
            .kind = .{ .return_stmt = .{ .first = first, .second = second } },
        };
    }

    fn parseIfCond(self: *Parser) ParseError!ast.IfCond {
        const saved = self.allow_struct_lit;
        self.allow_struct_lit = false;
        defer self.allow_struct_lit = saved;

        if (self.current().kind == .kw_let) {
            _ = self.advance();
            const name_tok = try self.expectIdent("binding name");
            _ = try self.expect(.eq, "'='");
            const val = try self.parseExpr();
            return .{ .let_bind = .{
                .name = self.textOf(name_tok),
                .value = val,
            } };
        }
        return .{ .expr = try self.parseExpr() };
    }

    fn parseIfStmtOrExpr(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_if, "'if'");
        const cond = try self.parseIfCond();
        self.skipNewlines();
        const then_blk = try self.parseBlock();
        var end_sp = then_blk.span;
        var else_branch: ?ast.ElseBranch = null;

        if (self.peekNonNewlineKind(0) == .kw_else) {
            self.skipNewlines();
            _ = self.advance();
            self.skipNewlines();
            if (self.current().kind == .kw_if) {
                const nested = try self.arena.create(ast.Stmt);
                nested.* = try self.parseIfStmtOrExpr();
                end_sp = nested.span;
                else_branch = .{ .else_if = nested };
            } else {
                const eb = try self.parseBlock();
                end_sp = eb.span;
                else_branch = .{ .block = eb };
            }
        }

        // If the `if` has an else branch and both branches yield tail expressions,
        // it may be used as a block's tail expression. Represent as expr_stmt when
        // both sides are expression-producing, else as if_stmt.
        if (else_branch) |eb| {
            if (then_blk.tail != null) {
                if (try self.elseBranchToExpr(eb)) |else_e| {
                    const expr_node = try self.arena.create(ast.Expr);
                    expr_node.* = .{
                        .span = kw.span.join(end_sp),
                        .kind = .{ .if_expr = .{
                            .cond = cond,
                            .then_block = then_blk,
                            .else_expr = else_e,
                        } },
                    };
                    return .{
                        .span = expr_node.span,
                        .kind = .{ .expr_stmt = expr_node },
                    };
                }
            }
        }

        return .{
            .span = kw.span.join(end_sp),
            .kind = .{ .if_stmt = .{
                .cond = cond,
                .then_block = then_blk,
                .else_branch = else_branch,
            } },
        };
    }

    fn elseBranchToExpr(self: *Parser, eb: ast.ElseBranch) ParseError!?*ast.Expr {
        switch (eb) {
            .block => |blk| {
                if (blk.tail == null) return null;
                const e = try self.arena.create(ast.Expr);
                e.* = .{ .span = blk.span, .kind = .{ .block = blk } };
                return e;
            },
            .else_if => |stmt_ptr| {
                return switch (stmt_ptr.kind) {
                    .expr_stmt => |e| e,
                    else => null,
                };
            },
        }
    }

    fn parseWhileStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_while, "'while'");
        const saved = self.allow_struct_lit;
        self.allow_struct_lit = false;
        const cond = self.parseExpr() catch |err| {
            self.allow_struct_lit = saved;
            return err;
        };
        self.allow_struct_lit = saved;
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = kw.span.join(body.span),
            .kind = .{ .while_stmt = .{ .cond = cond, .body = body } },
        };
    }

    fn parseForStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_for, "'for'");
        const var_a = try self.expectIdent("loop variable");
        var var_b: ?[]const u8 = null;
        if (self.current().kind == .comma) {
            _ = self.advance();
            const vb_tok = try self.expectIdent("second loop variable");
            var_b = self.textOf(vb_tok);
        }
        _ = try self.expect(.kw_in, "'in'");

        const saved = self.allow_struct_lit;
        self.allow_struct_lit = false;
        const iter = self.parseExpr() catch |err| {
            self.allow_struct_lit = saved;
            return err;
        };
        self.allow_struct_lit = saved;

        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = kw.span.join(body.span),
            .kind = .{ .for_stmt = .{
                .var_a = self.textOf(var_a),
                .var_b = var_b,
                .iter = iter,
                .body = body,
            } },
        };
    }

    fn parseExprOrAssignStmt(self: *Parser) ParseError!ast.Stmt {
        const expr = try self.parseExpr();
        const assign_op: ?ast.AssignOp = switch (self.current().kind) {
            .eq => .assign,
            .plus_eq => .add_assign,
            .minus_eq => .sub_assign,
            .star_eq => .mul_assign,
            .slash_eq => .div_assign,
            else => null,
        };
        if (assign_op) |op| {
            _ = self.advance();
            self.skipNewlines();
            const val = try self.parseExpr();
            return .{
                .span = expr.span.join(val.span),
                .kind = .{ .assign = .{
                    .target = expr,
                    .op = op,
                    .value = val,
                } },
            };
        }
        return .{
            .span = expr.span,
            .kind = .{ .expr_stmt = expr },
        };
    }

    fn parseExpr(self: *Parser) ParseError!*ast.Expr {
        return self.parsePrec(1);
    }

    fn parsePrec(self: *Parser, min_prec: u8) ParseError!*ast.Expr {
        var lhs = try self.parseUnary();

        while (true) {
            const info = binaryOpInfo(self.current().kind) orelse break;
            if (info.prec < min_prec) break;
            _ = self.advance();
            self.skipNewlines();
            const next_min = if (info.right_assoc) info.prec else info.prec + 1;
            const rhs = try self.parsePrec(next_min);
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

    fn parseUnary(self: *Parser) ParseError!*ast.Expr {
        const op: ?ast.UnaryOp = switch (self.current().kind) {
            .minus => .neg,
            .bang, .kw_not => .not,
            .kw_try => .try_op,
            else => null,
        };
        if (op) |uop| {
            if (self.current().kind == .minus or self.current().kind == .bang) self.tokens[self.pos].role = .prefix;
            const tok = self.advance();
            const operand = try self.parseUnary();
            const node = try self.arena.create(ast.Expr);
            node.* = .{
                .span = tok.span.join(operand.span),
                .kind = .{ .unary = .{ .op = uop, .operand = operand } },
            };
            return node;
        }
        return self.parsePostfix();
    }

    fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();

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
                    const args = try self.parseArgList();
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
                const val = lex_mod.parseNumberLiteral(self.textOf(tok)) catch {
                    return self.failAt(tok.span, "invalid number literal");
                };
                const node = try self.arena.create(ast.Expr);
                node.* = .{ .span = tok.span, .kind = .{ .number = val } };
                return node;
            },
            .string => {
                _ = self.advance();
                const unescaped = try lex_mod.unescapeString(self.arena, self.textOf(tok));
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
                    args = try self.parseArgList();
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
                if (self.allow_struct_lit and isUpperIdent(name) and self.peekKind(1) == .l_brace) {
                    if (std.mem.eql(u8, name, "Map")) {
                        return self.parseMapLit();
                    }
                    return self.parseStructLit();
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
            .l_bracket => return self.parseListLit(),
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
            .kw_if => return self.parseIfExpr(),
            .kw_match => return self.parseMatchExpr(),
            .kw_fn => return self.parseClosureExpr(),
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

        const then_blk = try self.parseBlock();
        self.skipNewlines();
        _ = try self.expect(.kw_else, "'else' in if expression");
        self.skipNewlines();
        const else_expr = if (self.current().kind == .kw_if)
            try self.parseIfExpr()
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
        _ = try self.expect(.l_brace, "'{'");

        var arms: std.ArrayListUnmanaged(ast.MatchArm) = .empty;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace) break;
            const pat = try self.parseMatchPat();
            _ = try self.expect(.fat_arrow, "'=>'");
            self.skipNewlines();
            const body = try self.parseExpr();
            try arms.append(self.arena, .{
                .span = pat.span.join(body.span),
                .pattern = pat,
                .body = body,
            });
            if (self.current().kind == .comma) _ = self.advance();
        }
        const close = try self.expect(.r_brace, "'}'");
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

    fn parseMatchPat(self: *Parser) ParseError!ast.MatchPat {
        const tok = self.current();
        switch (tok.kind) {
            .number => {
                _ = self.advance();
                const val = lex_mod.parseNumberLiteral(self.textOf(tok)) catch {
                    return self.failAt(tok.span, "invalid number in match pattern");
                };
                return .{ .span = tok.span, .kind = .{ .number = val } };
            },
            .minus => {
                _ = self.advance();
                const ntok = try self.expect(.number, "number");
                const val = lex_mod.parseNumberLiteral(self.textOf(ntok)) catch {
                    return self.failAt(ntok.span, "invalid number in match pattern");
                };
                return .{ .span = tok.span.join(ntok.span), .kind = .{ .number = -val } };
            },
            .string => {
                _ = self.advance();
                const s = try lex_mod.unescapeString(self.arena, self.textOf(tok));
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
                    binds = try self.parseIdentList();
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
                        binds = try self.parseIdentList();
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

    fn parseIdentList(self: *Parser) ParseError![]const []const u8 {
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
        } else {
            body = try self.parseBlock();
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

    fn parseSvgNode(self: *Parser) ParseError!*ast.Expr {
        const first = self.pos;
        const node = try self.parseSvgElement();
        self.tokens[first].role = .svg_open;
        self.tokens[self.pos - 1].role = .svg_close;
        return node;
    }

    fn parseSvgElement(self: *Parser) ParseError!*ast.Expr {
        const open_lt = try self.expect(.lt, "'<'");
        if (self.current().kind == .gt) {
            _ = self.advance();
            const children = try self.parseSvgContainerChildren();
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
        const tag = try self.parseSvgTagName();
        var attrs: std.ArrayListUnmanaged(ast.SvgAttr) = .empty;

        while (true) {
            self.skipNewlines();
            if (self.current().kind == .slash_gt or self.current().kind == .gt or self.current().kind == .eof) break;
            const aname = try self.parseSvgAttrName();
            var aval: ast.SvgAttrVal = .bool_true;
            var end_sp = aname.span;
            if (self.current().kind == .eq) {
                _ = self.advance();
                if (self.current().kind == .string) {
                    const stok = self.advance();
                    const s = try lex_mod.unescapeString(self.arena, self.textOf(stok));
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
            try self.parseSvgTextChildren(open_gt.span.end)
        else
            try self.parseSvgContainerChildren();

        _ = try self.expect(.lt_slash, "'</'");
        const close_tag = try self.parseSvgTagName();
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
            self.syncTokenPosToOffset(cursor);

            if (ctrl_pos != null) {
                const ctrl_child = switch (self.current().kind) {
                    .kw_if => try self.parseSvgIf(),
                    .kw_for => try self.parseSvgFor(),
                    .kw_match => try self.parseSvgMatch(),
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
                const child_node = try self.parseSvgNode();
                try children.append(self.arena, .{
                    .span = child_node.span,
                    .kind = .{ .node = child_node },
                });
                cursor = child_node.span.end;
            }
        }
        self.syncTokenPosToOffset(cursor);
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
            try children.append(self.arena, try self.parseSvgContainerChild());
        }
        return children.toOwnedSlice(self.arena);
    }

    fn parseSvgContainerChild(self: *Parser) ParseError!ast.SvgChild {
        const tok = self.current();
        switch (tok.kind) {
            .lt => {
                const node = try self.parseSvgNode();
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
            .kw_if => return self.parseSvgIf(),
            .kw_for => return self.parseSvgFor(),
            .kw_match => return self.parseSvgMatch(),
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
        const then_ch = try self.parseSvgContainerChildren();
        var end_sp = (try self.expect(.r_brace, "'}'")).span;
        var else_ch: []const ast.SvgChild = &.{};

        if (self.peekNonNewlineKind(0) == .kw_else) {
            self.skipNewlines();
            _ = self.advance();
            self.skipNewlines();
            if (self.current().kind == .kw_if) {
                const nested = try self.parseSvgIf();
                end_sp = nested.span;
                else_ch = try self.arena.dupe(ast.SvgChild, &.{nested});
            } else {
                _ = try self.expect(.l_brace, "'{'");
                else_ch = try self.parseSvgContainerChildren();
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
        const ch = try self.parseSvgContainerChildren();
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
            const pat = try self.parseMatchPat();
            _ = try self.expect(.fat_arrow, "'=>'");
            self.skipNewlines();
            var arm_ch: []const ast.SvgChild = &.{};
            var arm_end = pat.span;
            if (self.current().kind == .l_brace) {
                _ = self.advance();
                arm_ch = try self.parseSvgContainerChildren();
                arm_end = (try self.expect(.r_brace, "'}'")).span;
            } else {
                const node = try self.parseSvgNode();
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
};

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

fn isUpperIdent(name: []const u8) bool {
    return name.len > 0 and name[0] >= 'A' and name[0] <= 'Z';
}
