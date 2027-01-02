const std = @import("std");
const ir = @import("ir.zig");
const ast = @import("ast.zig");
const checker = @import("checker.zig");
const compiler = @import("compiler.zig");
const formatter = @import("fmt.zig");
const parser = @import("parser.zig");
const Span = @import("span.zig").Span;
const Allocator = std.mem.Allocator;
const Text = []const u8;
const max_text = 4 * 1024 * 1024;
const Position = struct { line: u32 = 0, character: u32 = 0 };
const Range = struct { start: Position, end: Position };
const Diagnostic = struct { range: Range, severity: u8 = 1, source: Text = "vex", message: Text };
const Symbol = struct { name: Text, kind: u8, range: Range, selectionRange: Range };
const Document = struct { uri: Text, text: ?Text = null };
const Params = struct {
    textDocument: ?Document = null,
    contentChanges: []const struct { text: Text } = &.{},
    position: Position = .{},
};
const Request = struct {
    method: Text,
    id: ?std.json.Value = null,
    params: ?Params = null,
};

fn eql(a: Text, b: Text) bool {
    return std.mem.eql(u8, a, b);
}

fn position(text: Text, offset: usize) Position {
    const prefix = text[0..@min(text.len, offset)];
    const last = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |index| index + 1 else 0;
    return .{
        .line = @intCast(std.mem.countScalar(u8, prefix, '\n')),
        .character = @intCast(std.unicode.calcUtf16LeLen(prefix[last..]) catch 0),
    };
}

fn offsetAt(text: Text, pos: Position) ?usize {
    var line: usize = 0;
    var start: usize = 0;
    while (line < pos.line) : (line += 1) {
        start += (std.mem.indexOfScalar(u8, text[start..], '\n') orelse return null) + 1;
    }
    var units: usize = 0;
    while (units < pos.character) {
        if (start >= text.len or text[start] == '\n') return null;
        const len = std.unicode.utf8ByteSequenceLength(text[start]) catch return null;
        units += if (len == 4) @as(usize, 2) else 1;
        start += len;
    }
    return start;
}

fn range(text: Text, span: Span) Range {
    return .{ .start = position(text, span.start), .end = position(text, span.end) };
}

fn nameSpan(text: Text, name: Text) Span {
    const start: u32 = @intCast(@intFromPtr(name.ptr) - @intFromPtr(text.ptr));
    return .{ .start = start, .end = start + @as(u32, @intCast(name.len)) };
}

fn symbolKind(decl: ast.Decl) u8 {
    return switch (decl.kind) {
        .fn_decl => 12,
        .struct_decl => 23,
        .enum_decl => 10,
        .const_decl => 14,
        .view_decl => 5,
        .store_decl => 2,
        .extern_decl => 2,
        .test_decl => 12,
        .invalid => 0,
    };
}

fn describe(a: Allocator, source: Text, decl: ast.Decl) !Text {
    const raw = decl.span.slice(source);
    const end = std.mem.indexOfScalar(u8, raw, if (decl.kind == .const_decl) '=' else '{') orelse raw.len;
    const signature = std.mem.trim(u8, raw[0..end], " \t\r\n");
    var first: usize = decl.span.start;
    while (first > 0 and source[first - 1] == '\n') {
        const prior = if (std.mem.lastIndexOfScalar(u8, source[0 .. first - 1], '\n')) |i| i + 1 else 0;
        if (!std.mem.startsWith(u8, source[prior..], "//")) break;
        first = prior;
    }
    return std.fmt.allocPrint(a, "{s}{s}", .{ source[first..decl.span.start], signature });
}

fn importPath(a: Allocator, path: Text, relative: Text) !Text {
    const target = if (std.mem.endsWith(u8, relative, ".vex")) relative else try std.fmt.allocPrint(a, "{s}.vex", .{relative});
    return std.fs.path.resolvePosix(a, &.{ std.fs.path.dirname(path) orelse ".", target });
}

fn fileUri(a: Allocator, path: Text) !Text {
    const component = std.Uri.Component{ .raw = path };
    return std.fmt.allocPrint(a, "file://{f}", .{std.fmt.alt(component, .formatPath)});
}

fn writeType(writer: *std.Io.Writer, module: *const ir.Module, id: ir.TypeId) std.Io.Writer.Error!void {
    switch (module.types[id]) {
        .number => try writer.writeAll("Number"),
        .bool_ty => try writer.writeAll("Bool"),
        .text => try writer.writeAll("Text"),
        .void_ty => try writer.writeAll("Void"),
        .error_ty => try writer.writeAll("Error"),
        .never => try writer.writeAll("Never"),
        .none_lit => try writer.writeAll("none"),
        .invalid => try writer.writeAll("<invalid>"),
        .struct_ty => |idx| try writer.writeAll(module.structs[idx].name),
        .enum_ty => |idx| try writer.writeAll(module.enums[idx].name),
        .opaque_ty => |idx| try writer.writeAll(module.opaques[idx].name),
        .optional => |inner| {
            try writeType(writer, module, inner);
            try writer.writeByte('?');
        },
        .list => |inner| {
            try writer.writeAll("List<");
            try writeType(writer, module, inner);
            try writer.writeByte('>');
        },
        .map => |pair| {
            try writer.writeAll("Map<");
            try writeType(writer, module, pair.key);
            try writer.writeAll(", ");
            try writeType(writer, module, pair.val);
            try writer.writeByte('>');
        },
        .task => try writer.writeAll("Task"),
        .fn_ty => |func| {
            try writer.writeAll("function(");
            for (func.params, 0..) |param, index| {
                if (index > 0) try writer.writeAll(", ");
                try writeType(writer, module, param);
            }
            try writer.writeByte(')');
            switch (func.ret) {
                .void_ret => {},
                .single => |ty| {
                    try writer.writeAll(" -> ");
                    try writeType(writer, module, ty);
                },
                .fallible => |value| {
                    try writer.writeAll(" -> ");
                    if (value) |ty| {
                        try writeType(writer, module, ty);
                        try writer.writeAll(", ");
                    }
                    try writer.writeAll("Error?");
                },
            }
        },
    }
}

const Binding = struct {
    name: Text,
    annotation: ?ast.TypeExpr,
    owner: ?Text = null,
};

fn findBinding(decl: ast.Decl, word: Text, offset: usize) ?Binding {
    if (offset < decl.span.start or offset >= decl.span.end) return null;
    const params = switch (decl.kind) {
        .fn_decl => |func| func.params,
        .view_decl => |view| view.params,
        else => return null,
    };
    if (decl.kind == .fn_decl) {
        const function = decl.kind.fn_decl;
        for (function.body.stmts) |statement| {
            if (statement.span.start > offset) break;
            if (statement.kind != .binding) continue;
            const binding = statement.kind.binding;
            const names = [_]?ast.Pattern{ binding.first, binding.second };
            for (names) |pattern| {
                const item = pattern orelse continue;
                const name = item.name orelse continue;
                if (eql(word, name)) return .{ .name = name, .annotation = item.type_ann, .owner = function.name };
            }
        }
    }
    for (params) |param| {
        if (eql(word, param.name)) return .{ .name = param.name, .annotation = param.type_expr };
    }
    return null;
}

fn inferredType(module: *const ir.Module, binding: Binding) ?ir.TypeId {
    if (binding.owner) |owner| {
        for (module.functions) |func| {
            if (!eql(func.name, owner)) continue;
            for (func.body) |stmt| {
                if (stmt.kind != .let_local) continue;
                const local = stmt.kind.let_local;
                if (eql(func.locals[local.local_id].name, binding.name)) return local.value.ty;
            }
        }
    } else {
        for (module.consts) |constant| {
            if (eql(constant.name, binding.name)) return constant.value.ty;
        }
    }
    return null;
}

const Server = struct {
    gpa: Allocator,
    io: std.Io,
    documents: compiler.Documents = .empty,
    shutdown: bool = false,

    fn deinit(self: *Server) void {
        var it = self.documents.iterator();
        while (it.next()) |entry| {
            self.gpa.free(entry.key_ptr.*);
            self.gpa.free(entry.value_ptr.*);
        }
        self.documents.deinit(self.gpa);
    }

    fn update(self: *Server, path: Text, text: Text) !void {
        if (text.len > max_text) return error.DocumentTooLarge;
        const copy = try self.gpa.dupe(u8, text);
        errdefer self.gpa.free(copy);
        if (self.documents.getPtr(path)) |old| {
            self.gpa.free(old.*);
            old.* = copy;
        } else {
            const key = try self.gpa.dupe(u8, path);
            errdefer self.gpa.free(key);
            try self.documents.put(self.gpa, key, copy);
        }
    }

    fn send(self: *Server, value: anytype) !void {
        var message: std.Io.Writer.Allocating = .init(self.gpa);
        defer message.deinit();
        try std.json.Stringify.value(value, .{}, &message.writer);
        var header: [64]u8 = undefined;
        const prefix = try std.fmt.bufPrint(&header, "Content-Length: {d}\r\n\r\n", .{message.written().len});
        const out = std.Io.File.stdout();
        try out.writeStreamingAll(self.io, prefix);
        try out.writeStreamingAll(self.io, message.written());
    }

    fn reply(self: *Server, request: Request, result: anytype) !void {
        if (request.id) |id| try self.send(.{ .jsonrpc = "2.0", .id = id, .result = result });
    }

    fn reject(self: *Server, request: Request, code: i32, message: Text) !void {
        if (request.id) |id| try self.send(.{ .jsonrpc = "2.0", .id = id, .@"error" = .{ .code = code, .message = message } });
    }

    fn publish(self: *Server, uri: Text, diagnostics: []const Diagnostic) !void {
        try self.send(.{ .jsonrpc = "2.0", .method = "textDocument/publishDiagnostics", .params = .{
            .uri = uri,
            .diagnostics = diagnostics,
        } });
    }

    fn check(self: *Server, a: Allocator, uri: Text, path: Text, text: Text) !void {
        var bag = compiler.DiagnosticBag{};
        defer bag.deinit(a);
        compiler.checkDocument(a, self.io, path, &bag, &self.documents) catch |err| {
            if (!bag.hasErrors()) return err;
        };
        var entries: std.ArrayListUnmanaged(Diagnostic) = .empty;
        for (bag.items.items) |item| {
            const message = if (bag.failed_import) |file| try std.fmt.allocPrint(a, "{s}: {s}", .{ file, item.message }) else item.message;
            try entries.append(a, .{ .range = range(text, if (bag.failed_import == null) item.span else .empty), .message = message });
        }
        try self.publish(uri, entries.items);
    }

    fn respondSymbol(self: *Server, a: Allocator, req: Request, uri: Text, source: Text, decl: ast.Decl, name: Text) !void {
        if (eql(req.method, "textDocument/hover")) {
            return self.reply(req, .{ .contents = .{ .kind = "plaintext", .value = try describe(a, source, decl) } });
        }
        return self.reply(req, .{ .uri = uri, .range = range(source, nameSpan(source, name)) });
    }

    fn bindingLabel(self: *Server, a: Allocator, path: Text, source: Text, binding: Binding) !Text {
        if (binding.annotation) |annotation| {
            return std.fmt.allocPrint(a, "{s}: {s}", .{ binding.name, annotation.span.slice(source) });
        }
        var bag = compiler.DiagnosticBag{};
        defer bag.deinit(a);
        var analysis = compiler.analyzeDocument(a, self.io, path, &bag, &self.documents) catch return binding.name;
        defer analysis.deinit();
        const module = &analysis.compiled.module;
        const ty = inferredType(module, binding) orelse return binding.name;
        var label: std.Io.Writer.Allocating = .init(a);
        try label.writer.print("{s}: ", .{binding.name});
        try writeType(&label.writer, module, ty);
        return label.toOwnedSlice();
    }

    fn fieldOwner(self: *Server, a: Allocator, path: Text, binding: Binding) ?Text {
        if (binding.annotation) |annotation| {
            return if (annotation.kind == .named) annotation.kind.named else null;
        }
        var bag = compiler.DiagnosticBag{};
        defer bag.deinit(a);
        var analysis = compiler.analyzeDocument(a, self.io, path, &bag, &self.documents) catch return null;
        defer analysis.deinit();
        const module = &analysis.compiled.module;
        const ty = inferredType(module, binding) orelse return null;
        const value = module.types[ty];
        if (value != .struct_ty) return null;
        return a.dupe(u8, module.structs[value.struct_ty].name) catch null;
    }

    fn respondField(self: *Server, a: Allocator, req: Request, path: Text, source: Text, decl: ast.Decl, word: Text) !void {
        if (decl.kind == .struct_decl) {
            for (decl.kind.struct_decl.fields) |field| {
                if (!eql(field.name, word)) continue;
                if (eql(req.method, "textDocument/hover")) {
                    return self.reply(req, .{ .contents = .{ .kind = "plaintext", .value = field.span.slice(source) } });
                }
                return self.reply(req, .{ .uri = try fileUri(a, path), .range = range(source, nameSpan(source, field.name)) });
            }
        }
        return self.reply(req, null);
    }

    fn lookup(self: *Server, a: Allocator, req: Request, path: Text, source: Text, parsed: ast.ParsedAst, pos: Position) !void {
        const offset = offsetAt(source, pos) orelse return self.reply(req, null);
        // Check `use` path navigation directly
        for (parsed.program.uses) |use| {
            const target = try importPath(a, path, use.path);
            const span = nameSpan(source, use.path);
            if (offset >= span.start and offset < span.end and eql(req.method, "textDocument/definition")) {
                return self.reply(req, .{ .uri = try fileUri(a, target), .range = range("", .empty) });
            }
        }

        // Build checker semantic side-table across direct imports + recovered entry document
        var units: std.ArrayListUnmanaged(checker.SourceUnit) = .empty;
        var imported_asts: std.ArrayListUnmanaged(ast.ParsedAst) = .empty;
        var imported_sources: std.ArrayListUnmanaged(struct { path: Text, source: Text }) = .empty;
        defer {
            for (imported_asts.items) |*imp| imp.deinit();
        }
        for (parsed.program.uses) |use| {
            const target = importPath(a, path, use.path) catch continue;
            const content = self.documents.get(target) orelse std.Io.Dir.cwd().readFileAlloc(self.io, target, a, .limited(max_text)) catch continue;
            var imp_diags = compiler.DiagnosticBag{};
            defer imp_diags.deinit(a);
            const imported = parser.parseRecovering(a, content, &imp_diags) catch continue;
            try imported_asts.append(a, imported);
            try imported_sources.append(a, .{ .path = target, .source = content });
            try units.append(a, .{
                .path = target,
                .source = content,
                .program = imported_asts.items[imported_asts.items.len - 1].program,
                .is_entry = false,
            });
        }
        try units.append(a, .{
            .path = path,
            .source = source,
            .program = parsed.program,
            .is_entry = true,
        });

        var sem = try checker.analyze(self.gpa, units.items);
        defer sem.deinit();
        if (sem.hitAt(@intCast(offset))) |hit| {
            if (eql(req.method, "textDocument/hover")) {
                if (hit.label.len > 0) {
                    return self.reply(req, .{ .contents = .{ .kind = "plaintext", .value = hit.label } });
                }
            } else if (hit.def_path.len > 0 and hit.def_span.end > hit.def_span.start) {
                const def_source = if (eql(hit.def_path, path))
                    source
                else blk: {
                    for (imported_sources.items) |isrc| {
                        if (eql(isrc.path, hit.def_path)) break :blk isrc.source;
                    }
                    break :blk source;
                };
                return self.reply(req, .{
                    .uri = try fileUri(a, hit.def_path),
                    .range = range(def_source, hit.def_span),
                });
            }
        }

        var word: Text = "";
        var receiver: ?Text = null;
        for (parsed.tokens, 0..) |token, index| {
            if (token.span.start <= offset and offset < token.span.end) {
                word = token.span.slice(source);
                if (index >= 2 and parsed.tokens[index - 1].kind == .dot and parsed.tokens[index - 1].role == .postfix) {
                    receiver = parsed.tokens[index - 2].span.slice(source);
                }
                break;
            }
        }
        const field = word;
        var resolved_receiver = false;
        for (parsed.program.decls) |decl| {
            if (findBinding(decl, receiver orelse word, offset)) |binding| {
                if (receiver != null) {
                    word = self.fieldOwner(a, path, binding) orelse return self.reply(req, null);
                    resolved_receiver = true;
                    break;
                }
                if (eql(req.method, "textDocument/definition")) return self.reply(req, .{
                    .uri = try fileUri(a, path),
                    .range = range(source, nameSpan(source, binding.name)),
                });
                const label = try self.bindingLabel(a, path, source, binding);
                return self.reply(req, .{ .contents = .{ .kind = "plaintext", .value = label } });
            }
        }
        if (receiver != null and !resolved_receiver) return self.reply(req, null);
        for (parsed.program.decls) |decl| {
            const name = compiler.declSymbolName(decl) orelse continue;
            if (receiver != null) {
                if (eql(word, name)) return self.respondField(a, req, path, source, decl, field);
                continue;
            }
            if (eql(word, name) and decl.kind == .const_decl and decl.kind.const_decl.type_ann == null and eql(req.method, "textDocument/hover")) {
                const label = try self.bindingLabel(a, path, source, .{ .name = name, .annotation = null });
                return self.reply(req, .{ .contents = .{ .kind = "plaintext", .value = label } });
            }
            if (eql(word, name)) return self.respondSymbol(a, req, try fileUri(a, path), source, decl, name);
        }
        for (parsed.program.uses) |use| {
            const target = try importPath(a, path, use.path);
            var wanted = word;
            for (use.items) |item| {
                if (eql(item.alias orelse item.name, word)) wanted = item.name;
            }
            const content = self.documents.get(target) orelse std.Io.Dir.cwd().readFileAlloc(self.io, target, a, .limited(max_text)) catch continue;
            var diagnostics = compiler.DiagnosticBag{};
            var imported = parser.parse(a, content, &diagnostics) catch continue;
            defer imported.deinit();
            for (imported.program.decls) |decl| {
                const name = compiler.declSymbolName(decl) orelse continue;
                if (!eql(wanted, name)) continue;
                if (receiver != null) return self.respondField(a, req, target, content, decl, field);
                return self.respondSymbol(a, req, try fileUri(a, target), content, decl, name);
            }
        }
        return self.reply(req, null);
    }

    fn handle(self: *Server, a: Allocator, req: Request) !void {
        const method = req.method;
        if (self.shutdown) return self.reject(req, -32600, "Server shut down");
        if (eql(method, "initialize")) return self.reply(req, .{ .capabilities = .{
            .positionEncoding = "utf-16",
            .textDocumentSync = .{ .openClose = true, .change = 1, .save = true },
            .hoverProvider = true,
            .definitionProvider = true,
            .documentSymbolProvider = true,
            .documentFormattingProvider = true,
        } });
        if (eql(method, "shutdown")) {
            self.shutdown = true;
            return self.reply(req, null);
        }
        const params = req.params orelse return self.reject(req, -32601, "Method not found");
        const doc = params.textDocument orelse return self.reject(req, -32601, "Method not found");
        const uri = try std.Uri.parse(doc.uri);
        if (!eql(uri.scheme, "file")) return self.reject(req, -32602, "Expected file URI");
        const path = try uri.path.toRawMaybeAlloc(a);
        if (eql(method, "textDocument/didClose")) {
            if (self.documents.fetchRemove(path)) |old| {
                self.gpa.free(old.key);
                self.gpa.free(old.value);
            }
            return self.publish(doc.uri, &.{});
        }
        if (eql(method, "textDocument/didOpen")) {
            try self.update(path, doc.text orelse return error.MissingText);
        } else if (eql(method, "textDocument/didChange")) {
            if (params.contentChanges.len == 0) return;
            try self.update(path, params.contentChanges[params.contentChanges.len - 1].text);
        }
        const source = self.documents.get(path) orelse return self.reject(req, -32602, "Document is not open");
        if (eql(method, "textDocument/didOpen") or eql(method, "textDocument/didChange") or eql(method, "textDocument/didSave")) {
            return self.check(a, doc.uri, path, source);
        }
        var diagnostics = compiler.DiagnosticBag{};
        if (eql(method, "textDocument/formatting")) {
            const Edit = struct { range: Range, newText: Text };
            const formatted = formatter.format(a, source, &diagnostics) catch return self.reply(req, &[_]Edit{});
            if (eql(source, formatted)) return self.reply(req, &[_]Edit{});
            return self.reply(req, &[_]Edit{.{ .range = .{ .start = .{}, .end = position(source, source.len) }, .newText = formatted }});
        }
        var parsed = parser.parseRecovering(a, source, &diagnostics) catch return self.reply(req, null);
        defer parsed.deinit();
        if (eql(method, "textDocument/documentSymbol")) {
            var symbols: std.ArrayListUnmanaged(Symbol) = .empty;
            for (parsed.program.decls) |decl| {
                const name = compiler.declSymbolName(decl) orelse continue;
                try symbols.append(a, .{
                    .name = name,
                    .kind = symbolKind(decl),
                    .range = range(source, decl.span),
                    .selectionRange = range(source, nameSpan(source, name)),
                });
            }
            return self.reply(req, symbols.items);
        }
        if (eql(method, "textDocument/hover") or eql(method, "textDocument/definition")) {
            return self.lookup(a, req, path, source, parsed, params.position);
        }
        return self.reject(req, -32601, "Method not found");
    }
};

fn readMessage(a: Allocator, reader: *std.Io.Reader) !?Text {
    var length: ?usize = null;
    while (try reader.takeDelimiter('\n')) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) break;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.InvalidHeader;
        if (std.ascii.eqlIgnoreCase(line[0..colon], "Content-Length")) {
            length = try std.fmt.parseInt(usize, std.mem.trim(u8, line[colon + 1 ..], " \t"), 10);
        }
    } else return null;
    const size = length orelse return error.MissingLength;
    if (size > 8 * max_text) return error.MessageTooLarge;
    const body = try a.alloc(u8, size);
    try reader.readSliceAll(body);
    return body;
}

pub fn run(gpa: Allocator, io: std.Io) !void {
    var server = Server{ .gpa = gpa, .io = io };
    defer server.deinit();
    var buffer: [8192]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(io, &buffer);
    while (true) {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const body = try readMessage(a, &input.interface) orelse return;
        const request = std.json.parseFromSliceLeaky(Request, a, body, .{ .ignore_unknown_fields = true }) catch continue;
        if (eql(request.method, "exit")) return;
        server.handle(a, request) catch |err| try server.reject(request, -32603, @errorName(err));
    }
}
