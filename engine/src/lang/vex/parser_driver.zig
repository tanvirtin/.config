const Parser = @import("parser.zig").Parser;
const evidence = @import("parser_evidence.zig");
const std = @import("std");
const diagnostic = @import("diagnostic.zig");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

fn recordPhase(trace: ?*evidence.Trace, phase: evidence.Phase, count: usize, diags: *const diagnostic.Bag, start: usize) void {
    const sink = trace orelse return;
    var errors: usize = 0;
    for (diags.items.items[start..]) |item| {
        if (item.severity == .err) errors += 1;
    }
    sink.record(phase, count, errors);
}

pub fn parseObserved(
    gpa: std.mem.Allocator,
    source: []const u8,
    diags: *diagnostic.Bag,
    trace: ?*evidence.Trace,
) !ast.ParsedAst {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();

    const lex_start = diags.items.items.len;
    const tokens = try lexer.Lexer.tokenize(source, arena.allocator(), gpa, diags);
    recordPhase(trace, .lex, tokens.len, diags, lex_start);
    const parse_start = diags.items.items.len;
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

    recordPhase(trace, .parse, program.decls.len, diags, parse_start);
    return .{
        .arena = arena,
        .program = program,
        .tokens = tokens,
    };
}
