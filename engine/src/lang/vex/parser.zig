const std = @import("std");
const span = @import("span.zig");
const diagnostic = @import("diagnostic.zig");
const token = @import("token.zig");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_expr = @import("parser_expr.zig");
const parser_svg = @import("parser_svg.zig");

pub const Span = span.Span;
pub const Token = token.Token;
pub const Kind = token.Kind;

pub const ParseError = error{
    SyntaxError,
    OutOfMemory,
};

const max_recovery_errors: usize = 64;

pub fn parse(
    gpa: std.mem.Allocator,
    source: []const u8,
    diags: *diagnostic.Bag,
) !ast.ParsedAst {
    var parsed = try parseRecovering(gpa, source, diags);
    errdefer parsed.deinit();
    if (diags.hasErrors()) return error.SyntaxError;
    return parsed;
}

pub fn parseRecovering(
    gpa: std.mem.Allocator,
    source: []const u8,
    diags: *diagnostic.Bag,
) !ast.ParsedAst {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();

    const tokens = try lexer.Lexer.tokenize(source, arena.allocator(), gpa, diags);
    var p = Parser{
        .gpa = gpa,
        .arena = arena.allocator(),
        .source = source,
        .tokens = tokens,
        .diags = diags,
    };

    const program = p.parseProgram() catch |err| switch (err) {
        error.SyntaxError => ast.Program{ .uses = &.{}, .decls = &.{} },
        error.OutOfMemory => return error.OutOfMemory,
    };

    return .{
        .arena = arena,
        .program = program,
        .tokens = tokens,
    };
}

pub const Parser = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    source: []const u8,
    tokens: []Token,
    pos: usize = 0,
    diags: *diagnostic.Bag,
    allow_struct_lit: bool = true,

    pub fn current(self: *const Parser) Token {
        if (self.pos >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[self.pos];
    }

    pub fn peekKind(self: *const Parser, offset: usize) Kind {
        const idx = self.pos + offset;
        if (idx >= self.tokens.len) return .eof;
        return self.tokens[idx].kind;
    }

    pub fn peekNonNewlineKind(self: *const Parser, offset: usize) Kind {
        var idx = self.pos;
        var seen: usize = 0;
        while (idx < self.tokens.len) : (idx += 1) {
            if (self.tokens[idx].kind == .newline) continue;
            if (seen == offset) return self.tokens[idx].kind;
            seen += 1;
        }
        return .eof;
    }

    pub fn advance(self: *Parser) Token {
        const tok = self.current();
        if (self.pos < self.tokens.len - 1) self.pos += 1;
        return tok;
    }

    pub fn skipNewlines(self: *Parser) void {
        while (self.current().kind == .newline) {
            self.pos += 1;
        }
    }

    pub fn skipSeparators(self: *Parser) void {
        while (self.current().kind == .newline or self.current().kind == .semicolon) {
            self.pos += 1;
        }
    }

    pub fn textOf(self: *const Parser, tok: Token) []const u8 {
        return tok.span.slice(self.source);
    }

    pub fn expect(self: *Parser, kind: Kind, expected: []const u8) ParseError!Token {
        const tok = self.current();
        if (tok.kind == kind) return self.advance();
        try self.diags.addErrorFmt(self.gpa, tok.span, "expected {s}, found '{s}'", .{
            expected,
            self.textOf(tok),
        });
        return error.SyntaxError;
    }

    pub fn expectIdent(self: *Parser, context: []const u8) ParseError!Token {
        return self.expect(.ident, context);
    }

    pub fn expectFieldName(self: *Parser) ParseError!Token {
        return switch (self.current().kind) {
            .kw_event, .kw_key, .kw_state, .kw_panel, .kw_popup, .kw_view, .kw_timer, .kw_port, .kw_statusline, .kw_test => self.advance(),
            else => self.expectIdent("field name"),
        };
    }

    pub fn failAt(self: *Parser, sp: Span, msg: []const u8) ParseError {
        try self.diags.addError(self.gpa, sp, msg);
        return error.SyntaxError;
    }

    fn isDeclStart(k: Kind) bool {
        return switch (k) {
            .kw_export, .kw_use, .kw_async, .kw_fn, .kw_struct, .kw_enum, .kw_const, .kw_store, .kw_view, .kw_statusline, .kw_popup, .kw_panel, .kw_extern, .kw_test => true,
            else => false,
        };
    }

    fn isStmtStart(k: Kind) bool {
        return switch (k) {
            .kw_const, .kw_let, .kw_defer, .kw_return, .kw_break, .kw_continue, .kw_if, .kw_while, .kw_for => true,
            else => false,
        };
    }

    fn synchronizeDecl(self: *Parser, start_pos: usize) void {
        if (self.pos <= start_pos and self.current().kind != .eof) {
            _ = self.advance();
        }
        var depth: usize = 0;
        while (self.current().kind != .eof) {
            const k = self.current().kind;
            if (depth == 0 and isDeclStart(k)) break;
            if (k == .l_brace) {
                depth += 1;
            } else if (k == .r_brace) {
                if (depth > 0) {
                    depth -= 1;
                } else {
                    _ = self.advance();
                    break;
                }
            }
            _ = self.advance();
        }
    }

    fn synchronizeStmt(self: *Parser, start_pos: usize) void {
        if (self.pos <= start_pos and self.current().kind != .eof and self.current().kind != .r_brace) {
            _ = self.advance();
        }
        while (self.current().kind != .eof and self.current().kind != .r_brace) {
            const k = self.current().kind;
            if (k == .semicolon or k == .newline) {
                _ = self.advance();
                break;
            }
            if (isStmtStart(k) or isDeclStart(k)) break;
            _ = self.advance();
        }
    }

    fn parseProgram(self: *Parser) ParseError!ast.Program {
        var uses: std.ArrayListUnmanaged(ast.UseDecl) = .empty;
        var decls: std.ArrayListUnmanaged(ast.Decl) = .empty;
        var recovery_errors: usize = 0;
        while (true) {
            self.skipSeparators();
            if (self.current().kind == .eof) break;
            const start_pos = self.pos;
            const start_span = self.current().span;
            if (self.current().kind == .kw_use) {
                const u = self.parseUseDecl() catch |err| switch (err) {
                    error.SyntaxError => {
                        recovery_errors += 1;
                        if (recovery_errors >= max_recovery_errors) break;
                        self.synchronizeDecl(start_pos);
                        continue;
                    },
                    error.OutOfMemory => return error.OutOfMemory,
                };
                try uses.append(self.arena, u);
                continue;
            }
            const d = self.parseDecl() catch |err| switch (err) {
                error.SyntaxError => {
                    try decls.append(self.arena, .{ .span = start_span, .is_exported = false, .kind = .invalid });
                    recovery_errors += 1;
                    if (recovery_errors >= max_recovery_errors) break;
                    self.synchronizeDecl(start_pos);
                    continue;
                },
                error.OutOfMemory => return error.OutOfMemory,
            };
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
            const is_kw = @backingInt(k) >= @backingInt(Kind.kw_and) and @backingInt(k) <= @backingInt(Kind.kw_while);
            if (k == .dot or k == .dot_dot or k == .slash or k == .ident or k == .minus or is_kw) {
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
            .kw_test => try self.parseTestDecl(start, is_exported),
            .kw_async => blk: {
                _ = self.advance();
                self.skipNewlines();
                if (self.current().kind == .kw_fn) {
                    var decl = try self.parseFnDecl(start, is_exported);
                    decl.kind.fn_decl.is_async = true;
                    break :blk decl;
                }
                if (self.current().kind == .kw_test) {
                    var decl = try self.parseTestDecl(start, is_exported);
                    decl.kind.test_decl.is_async = true;
                    break :blk decl;
                }
                return self.failAt(self.current().span, "expected 'fn' or 'test' after 'async'");
            },
            else => {
                try self.diags.addErrorFmt(self.gpa, self.current().span, "expected top-level declaration, found '{s}'", .{
                    self.textOf(self.current()),
                });
                return error.SyntaxError;
            },
        };
    }

    fn parseTestDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        const kw = try self.expect(.kw_test, "'test'");
        if (is_exported) {
            return self.failAt(start, "'test' declarations cannot be exported");
        }
        const name_tok = try self.expect(.string, "test description string");
        const name = try lexer.unescapeString(self.arena, self.textOf(name_tok));
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = kw.span.join(body.span),
            .is_exported = false,
            .kind = .{ .test_decl = .{ .name = name, .body = body } },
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
        const first = try self.expectIdent("function name");
        var receiver: ?[]const u8 = null;
        var name_tok = first;
        if (self.current().kind == .dot) {
            self.tokens[self.pos].role = .postfix;
            _ = self.advance();
            receiver = self.textOf(first);
            name_tok = try self.expectFieldName();
        }
        const params = try self.parseParamList();
        const ret = try self.parseOptionalReturnSig();
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{
            .span = start.join(body.span),
            .is_exported = is_exported,
            .kind = .{ .fn_decl = .{
                .receiver = receiver,
                .name = self.textOf(name_tok),
                .params = params,
                .ret = ret,
                .body = body,
            } },
        };
    }

    fn parseExternDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_extern, "'extern'");
        const checked = self.current().kind == .kw_checked;
        if (checked) _ = self.advance();
        const first_str = try self.expect(.string, "module path or \"c\"");
        const first_val = try lexer.unescapeString(self.arena, self.textOf(first_str));
        var kind: ast.ExternKind = .lua;
        var target: []const u8 = first_val;
        if (std.mem.eql(u8, first_val, "c") and self.current().kind == .string) {
            kind = .c_ffi;
            const lib_tok = self.advance();
            target = try lexer.unescapeString(self.arena, self.textOf(lib_tok));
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
                .kw_fn, .kw_async => {
                    const is_async = self.advance().kind == .kw_async;
                    if (is_async) _ = try self.expect(.kw_fn, "'fn'");
                    const first = try self.expectIdent("extern function name");
                    var receiver: ?[]const u8 = null;
                    var fname = first;
                    if (self.current().kind == .dot) {
                        self.tokens[self.pos].role = .postfix;
                        _ = self.advance();
                        receiver = self.textOf(first);
                        fname = try self.expectFieldName();
                    }
                    const params = try self.parseParamList();
                    const ret = try self.parseOptionalReturnSig();
                    var symbol: ?[]const u8 = null;
                    var end_sp = self.tokens[self.pos - 1].span;
                    if (self.current().kind == .eq) {
                        _ = self.advance();
                        const sym_tok = try self.expect(.string, "extern symbol name");
                        symbol = try lexer.unescapeString(self.arena, self.textOf(sym_tok));
                        end_sp = sym_tok.span;
                    }
                    try members.append(self.arena, .{
                        .span = mstart.join(end_sp),
                        .kind = .{ .fn_decl = .{
                            .receiver = receiver,
                            .name = self.textOf(fname),
                            .is_async = is_async,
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

    fn parseAsyncMember(self: *Parser) ParseError!ast.StoreMember {
        const start = self.advance().span;
        if (self.current().kind != .kw_derive) {
            var mode: ast.ActionMode = .drop;
            if (self.current().kind == .l_paren) {
                _ = self.advance();
                const mode_tok = try self.expectIdent("async action mode");
                mode = std.meta.stringToEnum(ast.ActionMode, self.textOf(mode_tok)) orelse
                    return self.failAt(mode_tok.span, "expected 'drop', 'queue', or 'latest'");
                _ = try self.expect(.r_paren, "')'");
            }
            const decl = try self.parseFnDecl(start, false);
            var action = decl.kind.fn_decl;
            if (action.receiver != null) return self.failAt(decl.span, "store actions cannot have a receiver");
            action.is_async = true;
            action.action_mode = mode;
            return .{ .span = decl.span, .kind = .{ .fn_decl = action } };
        }
        _ = try self.expect(.kw_derive, "'derive' after 'async' in store");
        const name = try self.expectIdent("async derive name");
        _ = try self.expect(.l_paren, "'('");
        self.skipNewlines();
        const param = try self.expectIdent("key parameter");
        _ = try self.expect(.colon, "':'");
        const source = try self.expectIdent("store state key");
        const expr = try self.arena.create(ast.Expr);
        expr.* = .{ .span = source.span, .kind = .{ .ident = self.textOf(source) } };
        var capacity: ?u32 = null;
        var debounce: ?u32 = null;
        var keep: ?bool = null;
        while (self.current().kind == .comma) {
            _ = self.advance();
            self.skipNewlines();
            if (self.current().kind == .r_paren) break;
            const option = try self.expectIdent("async derive option");
            const label = self.textOf(option);
            _ = try self.expect(.colon, "':'");
            if (std.mem.eql(u8, label, "keep_previous")) {
                if (keep != null) return self.failAt(option.span, "duplicate keep_previous");
                keep = switch (self.current().kind) {
                    .kw_true => true,
                    .kw_false => false,
                    else => return self.failAt(self.current().span, "expected boolean for keep_previous"),
                };
                _ = self.advance();
            } else {
                const slot = if (std.mem.eql(u8, label, "cache")) &capacity else if (std.mem.eql(u8, label, "debounce")) &debounce else return self.failAt(option.span, "unknown async derive option");
                if (slot.* != null) return self.failAt(option.span, "duplicate async derive option");
                const number = try self.expect(.number, "nonnegative integer");
                slot.* = std.fmt.parseInt(u32, self.textOf(number), 10) catch return self.failAt(number.span, "expected nonnegative integer");
            }
        }
        self.skipNewlines();
        _ = try self.expect(.r_paren, "')'");
        _ = try self.expect(.arrow, "'->'");
        const result = try self.parseType();
        self.skipNewlines();
        const body = try self.parseBlock();
        return .{ .span = start.join(body.span), .kind = .{ .derive_decl = .{
            .name = self.textOf(name),
            .type_ann = result,
            .value = expr,
            .async_spec = .{
                .param = .{ .name = self.textOf(param), .span = param.span, .type_expr = .{ .span = param.span, .kind = .{ .named = "Text" } }, .default = null },
                .body = body,
                .capacity = capacity orelse 1,
                .debounce = debounce orelse 0,
                .keep_previous = keep orelse false,
            },
        } } };
    }

    fn parseStoreDecl(self: *Parser, start: Span, is_exported: bool) ParseError!ast.Decl {
        _ = try self.expect(.kw_store, "'store'");
        const name_tok = try self.expectIdent("store name");
        const params = if (self.current().kind == .l_paren) try self.parseParamList() else null;
        if (params) |ps| {
            if (ps.len != 1 or ps[0].default != null) return self.failAt(name_tok.span, "keyed store expects one required parameter");
        }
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
                .kw_async => try members.append(self.arena, try self.parseAsyncMember()),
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
                .kw_invariant => {
                    _ = self.advance();
                    const ltok = try self.expect(.string, "invariant label string");
                    const label = try lexer.unescapeString(self.arena, self.textOf(ltok));
                    self.skipNewlines();
                    _ = try self.expect(.l_brace, "'{'");
                    self.skipNewlines();
                    const cond = try self.parseExpr();
                    self.skipNewlines();
                    const rb = try self.expect(.r_brace, "'}'");
                    try members.append(self.arena, .{
                        .span = mstart.join(rb.span),
                        .kind = .{ .invariant_decl = .{ .label = label, .cond = cond } },
                    });
                },
                .kw_fn => {
                    const fd = try self.parseFnDecl(mstart, false);
                    try members.append(self.arena, .{
                        .span = fd.span,
                        .kind = .{ .fn_decl = fd.kind.fn_decl },
                    });
                },
                else => return self.failAt(self.current().span, "expected 'state', 'derive', 'async', 'on', 'invariant', or 'fn' inside store"),
            }
        }
        const close = try self.expect(.r_brace, "'}'");
        return .{
            .span = start.join(close.span),
            .is_exported = is_exported,
            .kind = .{ .store_decl = .{
                .name = self.textOf(name_tok),
                .key = if (params) |ps| ps[0] else null,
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

    pub fn parseParamList(self: *Parser) ParseError![]const ast.Param {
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

    pub fn parseOptionalReturnSig(self: *Parser) ParseError!ast.ReturnSig {
        return self.parseOptionalReturnSigMode(false);
    }

    pub fn parseOptionalReturnSigInType(self: *Parser) ParseError!ast.ReturnSig {
        return self.parseOptionalReturnSigMode(true);
    }

    fn isCommaErrorReturn(self: *const Parser) bool {
        if (self.current().kind != .comma) return false;
        var idx = self.pos + 1;
        while (idx < self.tokens.len and self.tokens[idx].kind == .newline) : (idx += 1) {}
        if (idx + 1 >= self.tokens.len) return false;
        const err_tok = self.tokens[idx];
        return err_tok.kind == .ident and
            std.mem.eql(u8, self.textOf(err_tok), "Error") and
            self.tokens[idx + 1].kind == .question;
    }

    fn parseOptionalReturnSigMode(self: *Parser, in_type: bool) ParseError!ast.ReturnSig {
        if (self.current().kind != .arrow) return .void_ret;
        _ = self.advance();
        self.skipNewlines();
        const first = try self.parseType();
        if (self.current().kind == .comma and (!in_type or self.isCommaErrorReturn())) {
            _ = self.advance();
            self.skipNewlines();
            const err_ty = try self.parseType();
            if (!parser_expr.isOptionalErrorType(err_ty)) {
                return self.failAt(err_ty.span, "second return value must be 'Error?'");
            }
            return .{ .fallible = first };
        }
        if (parser_expr.isOptionalErrorType(first)) {
            return .{ .fallible = null };
        }
        return .{ .single = first };
    }

    pub fn parseBlock(self: *Parser) ParseError!ast.Block {
        const open_tok = try self.expect(.l_brace, "'{'");
        var stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        var tail: ?*ast.Expr = null;
        var recovery_errors: usize = 0;

        while (true) {
            self.skipSeparators();
            if (self.current().kind == .r_brace or self.current().kind == .eof) break;

            const start_pos = self.pos;
            const start_span = self.current().span;
            const s = self.parseStmt() catch |err| switch (err) {
                error.SyntaxError => {
                    try stmts.append(self.arena, .{ .span = start_span, .kind = .invalid });
                    recovery_errors += 1;
                    if (recovery_errors >= max_recovery_errors) break;
                    self.synchronizeStmt(start_pos);
                    continue;
                },
                error.OutOfMemory => return error.OutOfMemory,
            };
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
        if (self.current().kind == .ident and std.mem.eql(u8, self.textOf(self.current()), "on_cancel")) {
            _ = self.advance();
            self.skipNewlines();
            const blk = try self.parseBlock();
            return .{
                .span = kw.span.join(blk.span),
                .kind = .{ .defer_cancel = blk },
            };
        }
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

    pub fn parseIfCond(self: *Parser) ParseError!ast.IfCond {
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

    pub fn parseType(self: *Parser) ParseError!ast.TypeExpr {
        return parser_expr.parseType(self);
    }

    pub fn parseExpr(self: *Parser) ParseError!*ast.Expr {
        return parser_expr.parseExpr(self);
    }

    pub fn parseSvgNode(self: *Parser) ParseError!*ast.Expr {
        return parser_svg.parseSvgNode(self);
    }
};
