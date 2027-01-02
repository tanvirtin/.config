const std = @import("std");
const vex = @import("vex");

const Bag = vex.DiagnosticBag;
const io = std.testing.io;

const ProtoSummary = struct {
    numparams: u8,
    framesize: u8,
    sizeuv: u8,
    upvalues: []const u16,
    ops: []const u8,
};

fn readUleb(bytes: []const u8, pos: *usize) !usize {
    var v: usize = 0;
    var shift: u6 = 0;
    while (pos.* < bytes.len) {
        const b = bytes[pos.*];
        pos.* += 1;
        v |= @as(usize, b & 0x7f) << shift;
        if ((b & 0x80) == 0) return v;
        shift += 7;
    }
    return error.TruncatedDump;
}

fn parseLjbcProtos(a: std.mem.Allocator, bytes: []const u8) ![]const ProtoSummary {
    if (!std.mem.startsWith(u8, bytes, "\x1bLJ\x02")) return error.BadHeader;
    var pos: usize = 4;
    const flags = try readUleb(bytes, &pos);
    if ((flags & 2) == 0) {
        const clen = try readUleb(bytes, &pos);
        pos += clen;
    }
    var out: std.ArrayListUnmanaged(ProtoSummary) = .empty;
    while (pos < bytes.len) {
        const plen = try readUleb(bytes, &pos);
        if (plen == 0) break;
        const end = pos + plen;
        _ = bytes[pos];
        pos += 1;
        const numparams = bytes[pos];
        pos += 1;
        const framesize = bytes[pos];
        pos += 1;
        const sizeuv = bytes[pos];
        pos += 1;
        _ = try readUleb(bytes, &pos); // sizekgc
        _ = try readUleb(bytes, &pos); // sizekn
        const sizebc = try readUleb(bytes, &pos);
        const sizedbg = if ((flags & 2) == 0) try readUleb(bytes, &pos) else 0;
        if (sizedbg > 0) {
            _ = try readUleb(bytes, &pos); // firstline
            _ = try readUleb(bytes, &pos); // numline
        }
        var ops = try a.alloc(u8, sizebc);
        for (0..sizebc) |i| {
            ops[i] = bytes[pos + i * 4];
        }
        pos += sizebc * 4;
        var uvs = try a.alloc(u16, sizeuv);
        for (0..sizeuv) |i| {
            uvs[i] = std.mem.readInt(u16, bytes[pos + i * 2 ..][0..2], .little);
        }
        try out.append(a, .{
            .numparams = numparams,
            .framesize = framesize,
            .sizeuv = sizeuv,
            .upvalues = uvs,
            .ops = ops,
        });
        pos = end;
    }
    return out.toOwnedSlice(a);
}

test "layer 3: revision sequence valid -> broken -> repaired with zero leaks" {
    const a = std.testing.allocator;
    const v1 =
        \\export function add(x: Number, y: Number) -> Number
        \\  return x + y
        \\end
    ;
    const v2 =
        \\export function add(x: Number, y: Number) -> Number
        \\  const bad =
        \\  return x + "wrong"
        \\end
    ;
    const v3 =
        \\export function add(x: Number, y: Number) -> Number
        \\  const sum = x + y
        \\  return sum
        \\end
    ;

    // v1: valid
    {
        var diags = Bag{};
        defer diags.deinit(a);
        var res = try vex.compileSource(a, "rev.vex", v1, .ljbc, &diags);
        defer res.deinit();
        var lua_res = try vex.compileSource(a, "rev.vex", v1, .nvim, &diags);
        defer lua_res.deinit();
        const formatted = try vex.formatter.format(a, v1, &diags);
        defer a.free(formatted);
        try std.testing.expect(!diags.hasErrors());
    }

    // v2: broken (syntax + type error), recovery still analyzes surviving symbols, 0 leaks
    {
        var diags = Bag{};
        defer diags.deinit(a);
        try std.testing.expectError(error.SyntaxError, vex.compileSource(a, "rev.vex", v2, .ljbc, &diags));
        try std.testing.expect(diags.hasErrors());

        var rdiags = Bag{};
        defer rdiags.deinit(a);
        var parsed = try vex.parser.parseRecovering(a, v2, &rdiags);
        defer parsed.deinit();
        var sem = try vex.checker.analyze(a, &.{.{
            .path = "rev.vex",
            .source = v2,
            .program = parsed.program,
            .is_entry = true,
        }});
        defer sem.deinit();
        const x_off: u32 = @intCast(std.mem.indexOf(u8, v2, "return x").? + 7);
        const hit = sem.hitAt(x_off) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings("x: Number", hit.label);
    }

    // v3: repaired
    {
        var diags = Bag{};
        defer diags.deinit(a);
        var res = try vex.compileSource(a, "rev.vex", v3, .ljbc, &diags);
        defer res.deinit();
        try std.testing.expect(!diags.hasErrors());
    }
}

test "layer 4: structural ljbc invariants (pure protos, UV_IMMUTABLE, hoisted loop actions, dead UCLO)" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const aa = arena.allocator();

    // 1. Pure module emits 0 runtime prototypes (only `add` + module root)
    {
        const pure_src =
            \\export function add(x: Number, y: Number) -> Number
            \\  let sum = 0
            \\  for i in 0..10 do
            \\    sum += i
            \\  end
            \\  return sum + x + y
            \\end
        ;
        var diags = Bag{};
        defer diags.deinit(a);
        var compiled = try vex.compileSource(a, "pure.vex", pure_src, .ljbc, &diags);
        defer compiled.deinit();
        const protos = try parseLjbcProtos(aa, compiled.output);
        try std.testing.expectEqual(@as(usize, 2), protos.len);
        const uclo_op: u8 = @backingInt(vex.ljbc_format.Op.uclo);
        for (protos[0].ops) |op| {
            try std.testing.expect(op != uclo_op);
        }
    }

    // 2. `const` capture sets UV_IMMUTABLE (0x4000); `let` capture does not
    {
        const uv_src =
            \\export function make() -> Number
            \\  const fixed = 10
            \\  let mutable = 20
            \\  const f = function() -> Number
            \\    return fixed + mutable
            \\  end
            \\  mutable += 1
            \\  return f()
            \\end
        ;
        var diags = Bag{};
        defer diags.deinit(a);
        var compiled = try vex.compileSource(a, "uv.vex", uv_src, .ljbc, &diags);
        defer compiled.deinit();
        const protos = try parseLjbcProtos(aa, compiled.output);
        var found_const_imm = false;
        var found_let_mut = false;
        for (protos) |p| {
            if (p.sizeuv >= 2) {
                for (p.upvalues) |uv| {
                    if ((uv & 0x8000) != 0) {
                        if ((uv & 0x4000) != 0) found_const_imm = true else found_let_mut = true;
                    }
                }
            }
        }
        try std.testing.expect(found_const_imm);
        try std.testing.expect(found_let_mut);
    }

    // 3. Hoisted loop row action emits 0 FNEW inside FORL in direct projection
    {
        const popup_src =
            \\export store Picks
            \\  state selected: Number = 0
            \\  function choose(id: Number)
            \\    selected = id
            \\  end
            \\end
            \\export popup ListPopup()
            \\  const ids: List<Number> = [1, 2, 3]
            \\  <svg>
            \\    for id in ids do
            \\      <text on:activate={Picks.choose(id)}>{format("%d", id)}</text>
            \\    end
            \\  </svg>
            \\end
        ;
        var diags = Bag{};
        defer diags.deinit(a);
        var compiled = try vex.compileSource(a, "popup.vex", popup_src, .ljbc, &diags);
        defer compiled.deinit();
        const protos = try parseLjbcProtos(aa, compiled.output);
        const fori_op: u8 = @backingInt(vex.ljbc_format.Op.fori);
        const forl_op: u8 = @backingInt(vex.ljbc_format.Op.forl);
        const fnew_op: u8 = @backingInt(vex.ljbc_format.Op.fnew);
        var checked_loop = false;
        var found_clean_loop = false;
        for (protos) |p| {
            var in_loop = false;
            var has_fnew = false;
            for (p.ops) |op| {
                if (op == fori_op) {
                    in_loop = true;
                    has_fnew = false;
                }
                if (in_loop and op == fnew_op) has_fnew = true;
                if (op == forl_op and in_loop) {
                    in_loop = false;
                    checked_loop = true;
                    if (!has_fnew) found_clean_loop = true;
                }
            }
        }
        try std.testing.expect(checked_loop);
        try std.testing.expect(found_clean_loop);
    }
}

test "layer 5: formatter idempotence across editor/ and behavior fixtures" {
    const a = std.testing.allocator;
    const roots = [_][]const u8{ "../editor", "tests/lang/vex/fixtures/behavior" };
    var checked_files: usize = 0;

    for (roots) |root_path| {
        var dir = try std.Io.Dir.cwd().openDir(io, root_path, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(a);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".vex")) continue;
            const full_path = try std.fs.path.join(a, &.{ root_path, entry.path });
            defer a.free(full_path);
            const src = try std.Io.Dir.cwd().readFileAlloc(io, full_path, a, .limited(2 * 1024 * 1024));
            defer a.free(src);

            var d1 = Bag{};
            defer d1.deinit(a);
            const once = try vex.formatter.format(a, src, &d1);
            defer a.free(once);
            try std.testing.expect(!d1.hasErrors());

            var d2 = Bag{};
            defer d2.deinit(a);
            const twice = try vex.formatter.format(a, once, &d2);
            defer a.free(twice);
            try std.testing.expect(!d2.hasErrors());
            try std.testing.expectEqualStrings(once, twice);

            if (std.mem.eql(u8, root_path, "tests/lang/vex/fixtures/behavior")) {
                var dc1 = Bag{};
                defer dc1.deinit(a);
                var bc1 = try vex.compileSource(a, full_path, once, .ljbc, &dc1);
                defer bc1.deinit();
                var dc2 = Bag{};
                defer dc2.deinit(a);
                var bc2 = try vex.compileSource(a, full_path, twice, .ljbc, &dc2);
                defer bc2.deinit();
                try std.testing.expectEqualSlices(u8, bc1.output, bc2.output);
            }
            checked_files += 1;
        }
    }
    try std.testing.expect(checked_files >= 45);
}

fn exerciseMalformed(a: std.mem.Allocator, src: []const u8) !void {
    var d1 = Bag{};
    defer d1.deinit(a);
    var parsed = try vex.parser.parseRecovering(a, src, &d1);
    defer parsed.deinit();
    var sem = try vex.checker.analyze(a, &.{.{
        .path = "fuzz.vex",
        .source = src,
        .program = parsed.program,
        .is_entry = true,
    }});
    defer sem.deinit();

    var d2 = Bag{};
    defer d2.deinit(a);
    if (vex.formatter.format(a, src, &d2)) |formatted| {
        a.free(formatted);
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    }

    var d3 = Bag{};
    defer d3.deinit(a);
    if (vex.compileSource(a, "fuzz.vex", src, .ljbc, &d3)) |res_val| {
        var res = res_val;
        defer res.deinit();
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    }
}

test "layer 6: seeded malformed-input fuzzing has zero panics, hangs, or leaks" {
    const a = std.testing.allocator;

    // 1. Every prefix truncation of a representative multi-construct Vex file
    const sample =
        \\struct Item
        \\  title: Text = "x"
        \\  extra: Text? = none
        \\end
        \\enum State
        \\  idle
        \\  active(n: Number)
        \\end
        \\export store App
        \\  state items: List<Item> = []
        \\  function add(t: Text)
        \\    items.push(Item { title: t })
        \\  end
        \\end
        \\export popup Panel()
        \\  <svg>
        \\    for it in App.items do
        \\      <text>{it.title}</text>
        \\    end
        \\  </svg>
        \\end
    ;
    for (0..sample.len + 1) |cut| {
        try exerciseMalformed(a, sample[0..cut]);
    }

    // 2. Invalid UTF-8 & pathological edge cases
    const edge_cases = [_][]const u8{
        "",
        "\xff\xfe\x80\xc0\xaf",
        "const x = \"\xff\xfe\"",
        "export function (",
        "struct S { a: ",
        "match x { .a( => ",
        "((((((((((((((((((((",
        "{{{{{{{{{{{{{{{{{{{{",
        "[[[[[[[[[[[[[[[[[[[[",
        "<svg><g><text>{",
        "use ./a { ",
        "extern \"vim.api\" { function ",
        "store S { state x: = }",
    };
    for (edge_cases) |bad| {
        try exerciseMalformed(a, bad);
    }

    // 3. Deterministic seeded random token soup (256 cases)
    const vocab = [_][]const u8{
        "export", "function", "const", "let",    "struct", "enum",
        "store",  "view",     "popup", "if",     "else",   "for",
        "in",     "while",    "match", "return", "defer",  "try",
        "use",    "extern",   "none",  "true",   "false",  "state",
        "derive", "Map",      "List",  "Number", "Text",   "x",
        "y",      "(",        ")",     "{",      "}",      "[",
        "]",      "<",        ">",     "/>",     "=",      ":",
        ",",      ".",        "->",    "=>",     "??",     "+",
        "-",      "/",        "\"",    "\n",     ";",      "123",
        "\"hi\"",
    };
    var prng = std.Random.DefaultPrng.init(0x5645_5846_555a_5a31);
    const rand = prng.random();
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(a);
    for (0..256) |_| {
        buf.clearRetainingCapacity();
        const count = rand.intRangeAtMost(usize, 1, 28);
        for (0..count) |i| {
            if (i > 0) try buf.append(a, ' ');
            const tok = vocab[rand.uintLessThan(usize, vocab.len)];
            try buf.appendSlice(a, tok);
        }
        try exerciseMalformed(a, buf.items);
    }
}

fn extractMarker(a: std.mem.Allocator, raw: []const u8) !struct { src: []u8, offset: u32 } {
    const pos = std.mem.indexOfScalar(u8, raw, '|') orelse return error.MissingMarker;
    var out = try a.alloc(u8, raw.len - 1);
    @memcpy(out[0..pos], raw[0..pos]);
    @memcpy(out[pos..], raw[pos + 1 ..]);
    return .{ .src = out, .offset = @intCast(pos) };
}

test "layer 7: in-process cursor-marker LSP hover, definition, and broken-buffer recovery" {
    const a = std.testing.allocator;
    const Case = struct {
        raw: []const u8,
        expect_hover: []const u8,
        expect_def_substr: ?[]const u8 = null,
    };
    const cases = [_]Case{
        .{
            .raw =
            \\struct Leaf
            \\  label: Text
            \\end
            \\struct Branch
            \\  leaf: Leaf
            \\end
            \\export function f(b: Branch) -> Text
            \\  return b.leaf.la|bel
            \\end
            ,
            .expect_hover = "label: Text",
            .expect_def_substr = "label",
        },
        .{
            .raw =
            \\struct Row
            \\  title: Text
            \\end
            \\export function f(rows: List<Row>) -> Text
            \\  for item in rows do
            \\    const t = item.ti|tle
            \\    return t
            \\  end
            \\  return ""
            \\end
            ,
            .expect_hover = "title: Text",
            .expect_def_substr = "title",
        },
        .{
            .raw =
            \\enum Event
            \\  clicked(code: Number)
            \\  closed
            \\end
            \\export function f(ev: Event) -> Number
            \\  return match ev
            \\    case .clicked(c) => |c
            \\    case .closed => 0
            \\  end
            \\end
            ,
            .expect_hover = "c: Number",
            .expect_def_substr = "c",
        },
        .{
            .raw =
            \\store Counter
            \\  state total: Number = 0
            \\  function inc(n: Number)
            \\    total += n
            \\  end
            \\end
            \\export function f()
            \\  Counter.i|nc(Counter.total)
            \\end
            ,
            .expect_hover = "function inc(n: Number)",
            .expect_def_substr = "inc",
        },
        .{
            .raw =
            \\struct User
            \\  name: Text
            \\end
            \\export function broken_mid_edit(u: User?) -> Text
            \\  const unfinished = +
            \\  if let ok = u then
            \\    return ok.na|me
            \\  end
            \\  return ""
            \\end
            ,
            .expect_hover = "name: Text",
            .expect_def_substr = "name",
        },
    };

    for (cases) |tc| {
        const m = try extractMarker(a, tc.raw);
        defer a.free(m.src);
        var diags = Bag{};
        defer diags.deinit(a);
        var parsed = try vex.parser.parseRecovering(a, m.src, &diags);
        defer parsed.deinit();
        var sem = try vex.checker.analyze(a, &.{.{
            .path = "cursor.vex",
            .source = m.src,
            .program = parsed.program,
            .is_entry = true,
        }});
        defer sem.deinit();
        const hit = sem.hitAt(m.offset) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(tc.expect_hover, hit.label);
        if (tc.expect_def_substr) |expected_def| {
            try std.testing.expectEqualStrings(expected_def, hit.def_span.slice(m.src));
        }
    }
}
