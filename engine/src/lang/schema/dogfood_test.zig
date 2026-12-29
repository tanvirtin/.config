const std = @import("std");
const runtime = @import("foundation").runtime;
const yaml = @import("yaml");
const Engine = @import("engine.zig").Engine;
const validate_mod = @import("core.zig");

const schemas_dir = "src/lang/schema/schemas";
const recipes_dir = "../environment/recipes";

fn collectFiles(
    allocator: std.mem.Allocator,
    dir_path: []const u8,
    ext: []const u8,
) ![]const []const u8 {
    var dir = try std.Io.Dir.cwd().openDir(runtime.io(), dir_path, .{ .iterate = true });
    defer dir.close(runtime.io());

    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    errdefer {
        for (names.items) |n| allocator.free(n);
        names.deinit(allocator);
    }

    var it = dir.iterate();
    while (try it.next(runtime.io())) |entry| {
        if (entry.kind == .directory) continue;
        if (!std.mem.endsWith(u8, entry.name, ext)) continue;
        try names.append(allocator, try allocator.dupe(u8, entry.name));
    }

    const slice = try names.toOwnedSlice(allocator);
    std.sort.pdq([]const u8, slice, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    return slice;
}

fn validateOk(allocator: std.mem.Allocator, engine: *Engine, schema: []const u8, file: []const u8) !void {
    const diagnostics = try engine.validateFile(allocator, schemas_dir, schema, file);
    if (diagnostics.len > 0) {
        std.debug.print("file {s} failed schema {s}:\n", .{ file, schema });
        for (diagnostics) |d| {
            std.debug.print("  [{s}] {s} at byte {d}\n", .{ d.code, d.message, d.span.start });
        }
        return error.DataFailedSchemaValidation;
    }
}

test "every schema validates against the meta-schema" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var engine = try Engine.init(allocator);
    defer engine.deinit();

    const schemas = try collectFiles(allocator, schemas_dir, ".yaml");
    try std.testing.expect(schemas.len > 0);

    for (schemas) |name| {
        const path = try std.fs.path.join(allocator, &.{ schemas_dir, name });
        const content = try std.Io.Dir.cwd().readFileAlloc(runtime.io(), path, allocator, .limited(1024 * 1024));
        defer allocator.free(content);

        const diagnostics = try validate_mod.validate(
            allocator,
            &engine.meta_schema,
            (try yaml.parse(allocator, content)).value,
            null,
            &engine.sublangs,
            null,
        );
        if (diagnostics.len > 0) {
            std.debug.print("schema {s} failed meta-schema validation:\n", .{name});
            for (diagnostics) |d| {
                std.debug.print("  [{s}] {s} at byte {d}\n", .{ d.code, d.message, d.span.start });
            }
            return error.SchemaFailedMetaValidation;
        }
    }
}

test "shipped data files validate against their schemas" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var engine = try Engine.init(allocator);
    defer engine.deinit();

    const recipes = try collectFiles(allocator, recipes_dir, ".yml");
    try std.testing.expect(recipes.len > 0);
    for (recipes) |name| {
        const path = try std.fs.path.join(allocator, &.{ recipes_dir, name });
        try validateOk(allocator, &engine, "recipe.yaml", path);
    }

    try validateOk(allocator, &engine, "tinrc.yaml", "../tinrc.yml");
}

const scoped_ref_schema =
    \\type: object
    \\push_scope: component_id
    \\fields:
    \\  - name: jobs
    \\    type: sequence
    \\    required: true
    \\    items:
    \\      type: object
    \\      fields:
    \\        - name: id
    \\          type: string
    \\          required: true
    \\          decl_as: component_id
    \\        - name: needs
    \\          type: sequence
    \\          required: false
    \\          items:
    \\            type: string
    \\            ref_to:
    \\              path: "#/jobs/**/id"
    \\              kind: component_id
    \\        - name: steps
    \\          type: sequence
    \\          required: true
    \\          items:
    \\            type: object
    \\            fields:
    \\              - name: id
    \\                type: string
    \\                required: false
    \\                decl_as: step_id
    \\              - name: run
    \\                type: string
    \\                required: false
    \\              - name: if
    \\                contexts:
    \\                  steps:
    \\                    type: mapping
    \\                    keys: string
    \\                    values:
    \\                      type: object
    \\                      fields:
    \\                        - name: status
    \\                          type: string
    \\                          required: false
    \\                        - name: output
    \\                          type: string
    \\                          required: false
    \\                      additional: allow
    \\                  job:
    \\                    type: object
    \\                    fields:
    \\                      - name: status
    \\                        type: string
    \\                        required: false
    \\                    additional: allow
    \\                sublang:
    \\                  grammar: expression
    \\                required: false
    \\              - name: needs
    \\                type: string
    \\                required: false
    \\                ref_to:
    \\                  path: "#/jobs/**/steps/**/id"
    \\                  kind: step_id
    \\additional: allow
;

fn validateInline(
    allocator: std.mem.Allocator,
    engine: *Engine,
    schema_src: []const u8,
    doc_src: []const u8,
) ![]const @import("diagnostic.zig").Diagnostic {
    var schema_doc = try yaml.parse(allocator, schema_src);
    defer schema_doc.deinit();
    var resolver = try validate_mod.Resolver.build(allocator, &schema_doc);
    defer resolver.deinit();

    const schema = try engine.loadSchema(schema_src);
    var doc = try yaml.parse(allocator, doc_src);
    defer doc.deinit();

    return try validate_mod.validate(allocator, &schema, doc.value, &resolver, &engine.sublangs, null);
}

test "scoped references and expressions pass when valid and are rejected when broken" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var engine = try Engine.init(allocator);
    defer engine.deinit();

    const valid_doc =
        \\jobs:
        \\  - id: build
        \\    steps:
        \\      - id: checkout
        \\        run: git checkout
        \\      - needs: checkout
        \\        if: job.status == 'failed'
        \\        run: echo skip
        \\      - if: steps.checkout.status == 'success'
        \\        run: cargo build
        \\  - id: test
        \\    needs: [build]
        \\    steps:
        \\      - id: run_tests
        \\        run: cargo test
        \\      - needs: run_tests
        \\        run: cargo publish
    ;
    const ok_diags = try validateInline(allocator, &engine, scoped_ref_schema, valid_doc);
    try std.testing.expectEqual(@as(usize, 0), ok_diags.len);

    const broken_doc =
        \\jobs:
        \\  - id: build
        \\    steps:
        \\      - id: checkout
        \\        run: git checkout
        \\      - needs: missing_step
        \\        run: echo hi
        \\  - id: test
        \\    needs: [build, nowhere]
        \\    steps:
        \\      - if: job.nope != 'x'
        \\        run: echo
    ;
    const diagnostics = try validateInline(allocator, &engine, scoped_ref_schema, broken_doc);

    var saw_ref: bool = false;
    var saw_property: bool = false;
    for (diagnostics) |d| {
        if (std.mem.eql(u8, d.code, "undefined_reference")) saw_ref = true;
        if (std.mem.eql(u8, d.code, "undefined_property")) saw_property = true;
    }
    try std.testing.expect(saw_ref);
    try std.testing.expect(saw_property);
}
