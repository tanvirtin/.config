const std = @import("std");
const lexer = @import("lexer.zig");
const diag_mod = @import("diagnostic.zig");

const max_depth: usize = 64;
const max_header_tokens: usize = 256;

pub const Decl = struct {
    name: []const u8,
    start: usize,
};

pub const NodeKind = enum {
    component,
    function,
    tag,
    loop,
    match_block,
};

pub const Node = struct {
    kind: NodeKind,
    start: usize,
    end: usize,
    parent: ?usize = null,
    name: ?[]const u8 = null,
    recovered: bool = false,
};

pub const MissingEnd = struct {
    at: usize,
    opener: usize,
    nested: ?usize,
    insertion: usize,
};

pub const Tree = struct {
    nodes: std.ArrayListUnmanaged(Node) = .empty,
    missing_end: ?MissingEnd = null,
    replacement: ?[]u8 = null,
    errors: usize = 0,

    pub fn deinit(self: *Tree, alloc: std.mem.Allocator) void {
        if (self.replacement) |text| alloc.free(text);
        self.replacement = null;
        self.nodes.deinit(alloc);
    }

    pub fn requireClean(self: Tree) !void {
        if (self.errors > 0 or self.missing_end != null) return error.RecoveredSyntax;
    }
};

const Frame = struct {
    at: usize,
    tag: bool,
    nested: ?usize = null,
    name: ?[]const u8 = null,
    decl: bool = false,
    node_index: ?usize = null,
};

pub const Result = struct {
    at: ?usize = null,
    opener: ?usize = null,
    nested: ?usize = null,
    insertion: ?usize = null,
    trailing_decl: ?Decl = null,
    errors: usize = 0,

    pub fn canEmit(self: Result) bool {
        return self.errors == 0;
    }
};

fn lineStart(source: []const u8, at: usize) usize {
    var i = at;
    while (i > 0 and source[i - 1] != '\n') i -= 1;
    return i;
}

fn startsLine(source: []const u8, at: usize) bool {
    var i = at;
    while (i > 0) {
        i -= 1;
        switch (source[i]) {
            '\n' => return true,
            ' ', '\t', '\r' => {},
            else => return false,
        }
    }
    return true;
}

fn indentOf(source: []const u8, at: usize) []const u8 {
    const start = lineStart(source, at);
    var end = start;
    while (end < at and (source[end] == ' ' or source[end] == '\t')) end += 1;
    return source[start..end];
}

fn isWord(t: lexer.Token, source: []const u8, word: []const u8) bool {
    return t.kind == .ident and std.mem.eql(u8, source[t.span.start..t.span.end], word);
}

const Scan = struct {
    res: *Result,
    tree: ?*Tree = null,
    alloc: std.mem.Allocator = undefined,
    n: usize = 0,
    stack: [max_depth]Frame = undefined,

    fn fail(self: *Scan, at: usize) void {
        self.res.errors += 1;
        if (self.res.at == null) self.res.at = at;
    }

    fn push(self: *Scan, frame: Frame, kind: NodeKind, parent: ?usize) !void {
        if (self.n == max_depth) return error.TooDeep;
        var stored = frame;
        if (self.tree) |tree| {
            const index = tree.nodes.items.len;
            try tree.nodes.append(self.alloc, .{
                .kind = kind,
                .start = frame.at,
                .end = frame.at,
                .parent = parent,
                .name = frame.name,
            });
            stored.node_index = index;
        }
        self.stack[self.n] = stored;
        self.n += 1;
    }

    fn parentIndex(self: *const Scan) ?usize {
        var i = self.n;
        while (i > 0) : (i -= 1) {
            if (self.stack[i - 1].node_index) |index| return index;
        }
        return null;
    }

    fn balancedHeader(toks: []const lexer.Token, start: usize) !?usize {
        if (start >= toks.len or toks[start].kind != .l_paren) return null;
        const limit = @min(toks.len, start + max_header_tokens);
        var i = start;
        var depth: usize = 0;
        while (i < limit) : (i += 1) {
            switch (toks[i].kind) {
                .l_paren => {
                    depth += 1;
                    if (depth > max_depth) return error.TooDeep;
                },
                .r_paren => {
                    if (depth == 0) return null;
                    depth -= 1;
                    if (depth == 0) return i;
                },
                else => {},
            }
        }
        return null;
    }

    fn unwindToMismatch(self: *Scan) void {
        while (self.n > 0) : (self.n -= 1) {
            const frame = self.stack[self.n - 1];
            if (frame.tag and frame.name != null) {
                self.n -= 1;
                break;
            }
        }
    }

    fn popLang(self: *Scan, source: []const u8, at: usize) void {
        if (self.n == 0 or self.stack[self.n - 1].tag) {
            self.fail(at);
            return;
        }
        const popped = self.stack[self.n - 1];
        self.n -= 1;
        if (popped.node_index) |node_index| {
            if (self.tree) |tree| {
                var end = at + 3;
                if (end > source.len) end = source.len;
                tree.nodes.items[node_index].end = end;
            }
        }
        if (self.n > 0 and !self.stack[self.n - 1].tag) self.stack[self.n - 1].nested = popped.at;
        if (self.n == 0 and popped.decl) {
            if (popped.name) |name| self.res.trailing_decl = .{ .name = name, .start = popped.at };
        }
    }

    fn closeTag(self: *Scan, source: []const u8, toks: []const lexer.Token, i: usize) void {
        const t = toks[i];
        if (i + 2 >= toks.len or toks[i + 1].kind != .ident or toks[i + 2].kind != .gt) {
            self.fail(t.span.start);
            return;
        }
        const closing = source[toks[i + 1].span.start..toks[i + 1].span.end];

        var depth = self.n;
        var found: ?usize = null;
        while (depth > 0) : (depth -= 1) {
            if (self.stack[depth - 1].tag) {
                found = depth - 1;
                break;
            }
        }
        const index = found orelse {
            self.fail(t.span.start);
            return;
        };
        const opener = self.stack[index];
        if (opener.name == null or !std.mem.eql(u8, closing, opener.name.?)) {
            self.fail(t.span.start);
            self.unwindToMismatch();
            return;
        }
        const closing_end = toks[i + 2].span.end;
        while (self.n > index + 1) {
            self.n -= 1;
            const frame = self.stack[self.n];
            if (frame.node_index) |node_index| {
                if (self.tree) |tree| {
                    tree.nodes.items[node_index].recovered = true;
                    tree.nodes.items[node_index].end = t.span.start;
                }
            }
            if (self.res.at == null) {
                self.res.at = t.span.start;
                self.res.opener = frame.at;
                self.res.nested = frame.nested;
                self.res.insertion = if (startsLine(source, t.span.start)) lineStart(source, t.span.start) else t.span.start;
            }
            self.res.errors += 1;
        }
        if (opener.node_index) |node_index| {
            if (self.tree) |tree| tree.nodes.items[node_index].end = closing_end;
        }
        self.n = index;
    }

    fn tagBoundary(toks: []const lexer.Token, source: []const u8, i: usize) bool {
        if (startsLine(source, toks[i].span.start)) return true;
        if (i == 0) return true;
        return switch (toks[i - 1].kind) {
            .newline, .fat_arrow, .gt, .slash_gt => true,
            else => false,
        };
    }

    fn scanTokens(self: *Scan, source: []const u8, toks: []const lexer.Token) !void {
        var i: usize = 0;
        while (i < toks.len) : (i += 1) {
            const t = toks[i];
            if (t.kind == .lt and i + 1 < toks.len and toks[i + 1].kind == .ident and tagBoundary(toks, source, i)) {
                try self.push(.{
                    .at = t.span.start,
                    .tag = true,
                    .name = source[toks[i + 1].span.start..toks[i + 1].span.end],
                }, .tag, self.parentIndex());
                i += 1;
                continue;
            }
            if (t.kind == .slash_gt) {
                if (self.n > 0 and self.stack[self.n - 1].tag) {
                    const frame = self.stack[self.n - 1];
                    if (frame.node_index) |node_index| {
                        if (self.tree) |tree| tree.nodes.items[node_index].end = t.span.end;
                    }
                    self.n -= 1;
                } else {
                    self.fail(t.span.start);
                }
                continue;
            }
            if (t.kind == .lt_slash) {
                self.closeTag(source, toks, i);
                i += 2;
                continue;
            }
            const named_header = isWord(t, source, "component") or t.kind == .kw_function;
            if (named_header) {
                if (i + 1 >= toks.len or toks[i + 1].kind != .ident) {
                    self.fail(t.span.start);
                    i += 1;
                    continue;
                }
                const name = source[toks[i + 1].span.start..toks[i + 1].span.end];
                const close = (try balancedHeader(toks, i + 2)) orelse {
                    self.fail(t.span.start);
                    i += 1;
                    continue;
                };
                const kind: NodeKind = if (t.kind == .kw_function) .function else .component;
                try self.push(.{
                    .at = t.span.start,
                    .tag = false,
                    .name = name,
                    .decl = t.kind == .kw_function and self.n == 0,
                }, kind, self.parentIndex());
                i = close;
                continue;
            }
            if (t.kind == .kw_for or t.kind == .kw_match) {
                try self.push(.{ .at = t.span.start, .tag = false }, if (t.kind == .kw_for) .loop else .match_block, self.parentIndex());
                continue;
            }
            if (isWord(t, source, "end")) {
                self.popLang(source, t.span.start);
                continue;
            }
        }
    }
};

fn parseInternal(source: []const u8, alloc: std.mem.Allocator, tree: ?*Tree) !Result {
    var bag = diag_mod.Bag{};
    defer bag.deinit(alloc);
    const toks = try lexer.Lexer.tokenize(source, alloc, alloc, &bag);
    defer alloc.free(toks);

    var res = Result{};
    res.errors += bag.items.items.len;
    var scan = Scan{ .res = &res, .tree = tree, .alloc = alloc };

    try scan.scanTokens(source, toks);

    while (scan.n > 0) {
        scan.n -= 1;
        const frame = scan.stack[scan.n];
        if (frame.node_index) |node_index| {
            if (tree) |t| {
                t.nodes.items[node_index].end = source.len;
                t.nodes.items[node_index].recovered = true;
            }
        }
        if (res.at == null) {
            res.at = source.len;
            if (!frame.tag) res.opener = frame.at;
            res.nested = frame.nested;
            res.insertion = source.len;
        }
        res.errors += 1;
    }
    return res;
}

pub fn parse(source: []const u8, alloc: std.mem.Allocator) !Result {
    return parseInternal(source, alloc, null);
}

pub fn parseTree(source: []const u8, alloc: std.mem.Allocator) !Tree {
    var tree = Tree{};
    errdefer tree.deinit(alloc);
    const res = try parseInternal(source, alloc, &tree);
    tree.errors = res.errors;
    if (res.errors == 0) return tree;
    const at = res.at orelse return tree;
    const insertion = res.insertion orelse at;
    const opener = res.opener orelse return tree;
    const indent = indentOf(source, opener);
    const prefix = if (startsLine(source, insertion)) "" else "\n";
    const text = try std.fmt.allocPrint(alloc, "{s}{s}end\n", .{ prefix, indent });
    tree.replacement = text;
    tree.missing_end = .{
        .at = at,
        .opener = opener,
        .nested = res.nested,
        .insertion = insertion,
    };
    return tree;
}

test "golden fixtures round-trip and trailing function survives" {
    const fix = @import("parser_recovery_test.zig");
    const a = std.testing.allocator;
    const broken = try parse(fix.broken_source, a);
    try std.testing.expectEqual(@as(usize, 1), broken.errors);
    try std.testing.expect(!broken.canEmit());
    try std.testing.expectEqual(@as(?usize, fix.closing_tag_at), broken.at);
    try std.testing.expectEqual(@as(?usize, fix.row_at), broken.opener);
    try std.testing.expectEqual(@as(?usize, fix.match_at), broken.nested);
    try std.testing.expectEqual(@as(?usize, fix.closing_tag_at - 2), broken.insertion);
    const broken_decl = broken.trailing_decl orelse return error.MissingDecl;
    try std.testing.expectEqualStrings("trailing", broken_decl.name);
    try std.testing.expectEqual(fix.following_decl_at, broken_decl.start);
    const valid = try parse(fix.valid_source, a);
    try std.testing.expectEqual(@as(usize, 0), valid.errors);
    try std.testing.expect(valid.canEmit());
    try std.testing.expect(valid.at == null);
    const valid_decl = valid.trailing_decl orelse return error.MissingDecl;
    try std.testing.expectEqualStrings("trailing", valid_decl.name);
    try std.testing.expectEqual(fix.following_decl_at + fix.insertion_text.len, valid_decl.start);
}

test "stray end and eof report boundedly" {
    const a = std.testing.allocator;
    const stray = try parse("end\n", a);
    try std.testing.expect(stray.errors >= 1);
    try std.testing.expect(!stray.canEmit());
    const eof = try parse("<Col>\n for x in y do\n", a);
    try std.testing.expect(eof.errors >= 1);
    try std.testing.expectEqual(@as(?usize, "<Col>\n for x in y do\n".len), eof.at);
}

test "callback typed parameter and malformed closing tag" {
    const a = std.testing.allocator;
    const src =
        \\component Panel(onSelect: function(Text) -> Void)
        \\  <Col>
        \\  </Col>
        \\end
        \\function trailing() -> Number
        \\  1
        \\end
    ;
    const ok = try parse(src, a);
    try std.testing.expect(ok.canEmit());
    try std.testing.expectEqual(@as(usize, 0), ok.errors);
    try std.testing.expectEqual(@as(?usize, std.mem.indexOf(u8, src, "function trailing").?), if (ok.trailing_decl) |d| d.start else null);
    const bad =
        \\<Col>
        \\  for row in rows do
        \\  </Col
        \\end
    ;
    const broken = try parse(bad, a);
    try std.testing.expect(!broken.canEmit());
    try std.testing.expect(broken.errors >= 1);
    try std.testing.expectEqual(@as(?usize, std.mem.indexOf(u8, bad, "</Col").?), broken.at);
}

test "deep nested header reports TooDeep" {
    const a = std.testing.allocator;
    var ok_source: std.ArrayList(u8) = .empty;
    defer ok_source.deinit(a);
    try ok_source.appendSlice(a, "component Rows(");
    for (0..max_depth - 1) |_| try ok_source.appendSlice(a, "function(");
    for (0..max_depth - 1) |_| try ok_source.appendSlice(a, ")");
    try ok_source.appendSlice(a, ")\nend\n");
    const ok = try parse(ok_source.items, a);
    try std.testing.expectEqual(@as(usize, 0), ok.errors);
    var deep: std.ArrayList(u8) = .empty;
    defer deep.deinit(a);
    try deep.appendSlice(a, "component Rows(");
    for (0..max_depth) |_| try deep.appendSlice(a, "function(");
    for (0..max_depth) |_| try deep.appendSlice(a, ")");
    try deep.appendSlice(a, ")\nend\n");
    try std.testing.expectError(error.TooDeep, parse(deep.items, a));
}

test "tree nodes and repair round-trip" {
    const fix = @import("parser_recovery_test.zig");
    const a = std.testing.allocator;
    var valid = try parseTree(fix.valid_source, a);
    defer valid.deinit(a);
    try valid.requireClean();
    try std.testing.expectEqual(@as(usize, 0), valid.errors);
    try std.testing.expect(valid.missing_end == null);
    try std.testing.expect(valid.nodes.items.len >= 6);
    try std.testing.expectEqual(NodeKind.component, valid.nodes.items[0].kind);
    try std.testing.expectEqual(@as(?usize, null), valid.nodes.items[0].parent);
    for (valid.nodes.items, 0..) |node, i| {
        try std.testing.expect(node.end >= node.start);
        try std.testing.expect(!node.recovered);
        if (node.parent) |p| try std.testing.expect(p < i);
    }
    var broken = try parseTree(fix.broken_source, a);
    defer broken.deinit(a);
    try std.testing.expectError(error.RecoveredSyntax, broken.requireClean());
    try std.testing.expectEqual(@as(usize, fix.closing_tag_at), broken.missing_end.?.at);
    try std.testing.expectEqual(fix.row_at, broken.missing_end.?.opener);
    try std.testing.expectEqual(@as(?usize, fix.match_at), broken.missing_end.?.nested);
    try std.testing.expectEqual(fix.closing_tag_at - 2, broken.missing_end.?.insertion);
    try std.testing.expectEqualStrings(fix.insertion_text, broken.replacement.?);
    var recovered_count: usize = 0;
    for (broken.nodes.items) |node| {
        if (node.recovered) recovered_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), recovered_count);
    const insertion = broken.missing_end.?.insertion;
    const repaired = try std.mem.concat(a, u8, &.{
        fix.broken_source[0..insertion],
        broken.replacement.?,
        fix.broken_source[insertion..],
    });
    defer a.free(repaired);
    try std.testing.expectEqualStrings(fix.valid_source, repaired);
}

test "unclosed tag reports no missing end" {
    const a = std.testing.allocator;
    var tree = try parseTree("<Col>\n", a);
    defer tree.deinit(a);
    try std.testing.expect(tree.errors >= 1);
    try std.testing.expect(tree.missing_end == null);
    try std.testing.expect(tree.replacement == null);
    try std.testing.expectError(error.RecoveredSyntax, tree.requireClean());
}

test "comparison in function body parses clean" {
    const a = std.testing.allocator;
    const src =
        \\function f(x: Number) -> Bool
        \\ x < 1
        \\end
    ;
    const res = try parse(src, a);
    try std.testing.expectEqual(@as(usize, 0), res.errors);
    try std.testing.expect(res.at == null);
    var tree = try parseTree(src, a);
    defer tree.deinit(a);
    try tree.requireClean();
    try std.testing.expectEqual(@as(usize, 0), tree.errors);
}
