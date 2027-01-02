const std = @import("std");

const parser_blocks = @import("parser_blocks.zig");

pub const broken_source =
    \\component Rows(rows: List<Rule>)
    \\  <Col>
    \\   for row in rows key row.id do
    \\     match row.decision
    \\       case .allow => <Allowed />
    \\       case _ => <Other />
    \\     end
    \\  </Col>
    \\end
    \\
    \\function trailing() -> Number
    \\  1
    \\end
;

pub const insertion_text = "   end\n";

pub const row_at: usize = 44;
pub const match_at: usize = 79;
pub const closing_tag_at: usize = 170;
pub const following_decl_at: usize = 182;

pub const valid_source =
    \\component Rows(rows: List<Rule>)
    \\  <Col>
    \\   for row in rows key row.id do
    \\     match row.decision
    \\       case .allow => <Allowed />
    \\       case _ => <Other />
    \\     end
    \\   end
    \\  </Col>
    \\end
    \\
    \\function trailing() -> Number
    \\  1
    \\end
;

test "golden spans point at structural boundaries" {
    try std.testing.expectEqualStrings("for row", broken_source[row_at .. row_at + 7]);
    try std.testing.expectEqualStrings("match row", broken_source[match_at .. match_at + 9]);
    try std.testing.expectEqualStrings("</Col>", broken_source[closing_tag_at .. closing_tag_at + 6]);
    try std.testing.expectEqualStrings("function trailing()", broken_source[following_decl_at .. following_decl_at + "function trailing()".len]);
}

test "inserting the missing end preserves the following declaration" {
    const offset = closing_tag_at - 2;
    const repaired = broken_source[0..offset] ++ insertion_text ++ broken_source[offset..];
    try std.testing.expectEqualStrings(valid_source, repaired);
    try std.testing.expectEqualStrings(broken_source[following_decl_at..], valid_source[following_decl_at + insertion_text.len ..]);
}

test "valid fixtures emit and report the trailing function span" {
    const a = std.testing.allocator;
    const valid = try parser_blocks.parse(valid_source, a);
    try std.testing.expectEqual(@as(usize, 0), valid.errors);
    try std.testing.expect(valid.at == null);
    try std.testing.expect(valid.canEmit());
    try std.testing.expect(valid.trailing_decl != null);
    const decl = valid.trailing_decl.?;
    try std.testing.expectEqualStrings("trailing", decl.name);
    try std.testing.expectEqual(following_decl_at + insertion_text.len, decl.start);
}
test "broken fixtures suppress emission but keep the trailing function span" {
    const a = std.testing.allocator;
    const broken = try parser_blocks.parse(broken_source, a);
    try std.testing.expectEqual(@as(usize, 1), broken.errors);
    try std.testing.expect(!broken.canEmit());
    try std.testing.expect(broken.trailing_decl != null);
    const decl = broken.trailing_decl.?;
    try std.testing.expectEqualStrings("trailing", decl.name);
    try std.testing.expectEqual(@as(usize, following_decl_at), decl.start);
}
test "lexer errors block emission" {
    const a = std.testing.allocator;
    const lexed = try parser_blocks.parse("\"unterminated", a);
    try std.testing.expect(lexed.errors >= 1);
    try std.testing.expect(!lexed.canEmit());
}
test "mismatched closing tags block emission" {
    const a = std.testing.allocator;
    const source = "component Rows()\n  <Row>\n  </Col>\nend\n\nfunction after() -> Number\n  1\nend\n";
    const parsed = try parser_blocks.parse(source, a);
    try std.testing.expect(parsed.errors >= 1);
    try std.testing.expect(!parsed.canEmit());
    try std.testing.expectEqualStrings("after", (parsed.trailing_decl orelse return error.MissingDecl).name);
}
test "nested self-closing tags consume their own closure" {
    const a = std.testing.allocator;
    const source = "component Rows()\n  <Row>\n    <Col><Cell /></Col>\n  </Row>\nend\n\nfunction after() -> Number\n  1\nend\n";
    const parsed = try parser_blocks.parse(source, a);
    try std.testing.expectEqual(@as(usize, 0), parsed.errors);
    try std.testing.expect(parsed.at == null);
    try std.testing.expect(parsed.canEmit());
    try std.testing.expectEqualStrings("after", (parsed.trailing_decl orelse return error.MissingDecl).name);
}
test "sixty-five nested levels report TooDeep" {
    const a = std.testing.allocator;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(a);
    try source.appendSlice(a, "component Rows()\n");
    for (0..65) |_| try source.appendSlice(a, "  <Col>\n");
    for (0..65) |_| try source.appendSlice(a, "  </Col>\n");
    try source.appendSlice(a, "end\n");
    try std.testing.expectError(error.TooDeep, parser_blocks.parse(source.items, a));
}

test "parseTree retains exact structural shape after D3 recovery" {
    var tree = try parser_blocks.parseTree(broken_source, std.testing.allocator);
    defer tree.deinit(std.testing.allocator);

    const nodes = tree.nodes.items;
    try std.testing.expectEqual(@as(usize, 7), nodes.len);
    const kinds = [_]parser_blocks.NodeKind{ .component, .tag, .loop, .match_block, .tag, .tag, .function };
    const parents = [_]?usize{ null, 0, 1, 2, 3, 3, null };
    for (nodes, kinds, parents) |node, kind, parent| {
        try std.testing.expectEqual(kind, node.kind);
        try std.testing.expectEqual(parent, node.parent);
    }
    try std.testing.expect(nodes[2].recovered);
    const intact = [_]usize{ 0, 1, 3, 4, 5, 6 };
    for (intact) |i| try std.testing.expect(!nodes[i].recovered);
    const name = nodes[6].name orelse return error.MissingDeclName;
    try std.testing.expectEqualStrings("trailing", name);
    try std.testing.expectEqual(following_decl_at, nodes[6].start);
    try std.testing.expect(tree.errors > 0);
}

test "parseTree mismatched tag has errors but no missing_end" {
    var tree = try parser_blocks.parseTree("<Col><Row /></Other>", std.testing.allocator);
    defer tree.deinit(std.testing.allocator);
    try std.testing.expect(tree.errors > 0);
    try std.testing.expectEqual(@as(?parser_blocks.MissingEnd, null), tree.missing_end);
    try std.testing.expectError(error.RecoveredSyntax, tree.requireClean());
}

test "parseTree lexical error has no missing_end" {
    var tree = try parser_blocks.parseTree("\"unterminated", std.testing.allocator);
    defer tree.deinit(std.testing.allocator);
    try std.testing.expect(tree.errors > 0);
    try std.testing.expectEqual(@as(?parser_blocks.MissingEnd, null), tree.missing_end);
    try std.testing.expectError(error.RecoveredSyntax, tree.requireClean());
}
