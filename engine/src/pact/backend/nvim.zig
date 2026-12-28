const std = @import("std");
const ir = @import("../ir.zig");
const ast = @import("lua_ast.zig");

const pure_builtins = std.StaticStringMap(void).initComptime(.{
    .{ "contains", {} },
    .{ "len", {} },
    .{ "filter", {} },
    .{ "format", {} },
    .{ "min", {} },
    .{ "max", {} },
    .{ "floor", {} },
    .{ "ceil", {} },
    .{ "sqrt", {} },
    .{ "str", {} },
    .{ "join", {} },
    .{ "truncate", {} },
    .{ "slice", {} },
    .{ "repeat", {} },
    .{ "upper", {} },
    .{ "lower", {} },
});

const BuiltinDef = struct {
    name: []const u8,
    code: []const u8,
};

const builtin_defs = [_]BuiltinDef{
    .{
        .name = "contains",
        .code =
        \\  contains = function(h, n)
        \\    if type(h) ~= 'string' or type(n) ~= 'string' then return false end
        \\    return h:find(n, 1, true) ~= nil
        \\  end,
        ,
    },
    .{
        .name = "len",
        .code =
        \\  len = function(v)
        \\    if type(v) == 'string' or type(v) == 'table' then return #v end
        \\    return 0
        \\  end,
        ,
    },
    .{
        .name = "filter",
        .code =
        \\  filter = function(list, pred)
        \\    local out = {}
        \\    if type(list) ~= 'table' then return out end
        \\    for _, item in ipairs(list) do
        \\      if pred(item) then out[#out + 1] = item end
        \\    end
        \\    return out
        \\  end,
        ,
    },
    .{ .name = "format", .code = "  format = string.format," },
    .{ .name = "min", .code = "  min = math.min," },
    .{ .name = "max", .code = "  max = math.max," },
    .{ .name = "floor", .code = "  floor = math.floor," },
    .{ .name = "ceil", .code = "  ceil = math.ceil," },
    .{ .name = "sqrt", .code = "  sqrt = math.sqrt," },
    .{ .name = "str", .code = "  str = function(v) return v == nil and '' or tostring(v) end," },
    .{
        .name = "join",
        .code =
        \\  join = function(list, sep)
        \\    if type(list) ~= 'table' then return '' end
        \\    return table.concat(list, sep or '')
        \\  end,
        ,
    },
    .{
        .name = "truncate",
        .code =
        \\  truncate = function(s, max_len)
        \\    s = s == nil and '' or tostring(s)
        \\    if type(max_len) ~= 'number' or #s <= max_len then return s end
        \\    if max_len <= 1 then return '…' end
        \\    return s:sub(1, max_len - 1) .. '…'
        \\  end,
        ,
    },
    .{
        .name = "slice",
        .code =
        \\  slice = function(list, from, to)
        \\    local out = {}
        \\    if type(list) ~= 'table' then return out end
        \\    local stop = math.min(#list, to or #list)
        \\    for i = math.max(1, from or 1), stop do out[#out + 1] = list[i] end
        \\    return out
        \\  end,
        ,
    },
    .{ .name = "repeat", .code = "  ['repeat'] = function(s, n) return string.rep(tostring(s or ''), math.max(0, tonumber(n) or 0)) end," },
    .{ .name = "upper", .code = "  upper = function(s) return string.upper(tostring(s or '')) end," },
    .{ .name = "lower", .code = "  lower = function(s) return string.lower(tostring(s or '')) end," },
};

const InheritedStyle = struct {
    fill: ?ir.AttrValue = null,
    stroke: ?ir.AttrValue = null,
    stroke_width: ?ir.AttrValue = null,
    opacity: ?ir.AttrValue = null,
    font_weight: ?ir.AttrValue = null,
};

pub const BundleEntry = struct {
    name: []const u8,
    path: []const u8,
    module: ir.Module,
};

const max_use_depth: u8 = 8;

pub const NvimEmitter = struct {
    alloc: std.mem.Allocator,
    b: ast.Builder,
    module_defs: []const ir.DefEntry = &.{},
    imported_defs: []const ir.DefEntry = &.{},
    module_has_svg: bool = false,
    bundle_targets: ?*const std.StringHashMapUnmanaged([]const u8) = null,
    temp_counter: usize = 0,

    pub fn emitModule(alloc: std.mem.Allocator, writer: *std.Io.Writer, module: ir.Module) !void {
        const stmts = try buildModuleStmtsLeaky(alloc, module);
        var printer = ast.Printer.init(writer);
        try printer.printChunk(stmts);
    }

    pub fn emitBundle(alloc: std.mem.Allocator, writer: *std.Io.Writer, entries: []const BundleEntry) !void {
        const stmts = try buildBundleStmtsLeaky(alloc, entries);
        var printer = ast.Printer.init(writer);
        try printer.printChunk(stmts);
    }

    pub fn buildModuleStmtsLeaky(alloc: std.mem.Allocator, module: ir.Module) ![]const ast.Stmt {
        var emitter = NvimEmitter{
            .alloc = alloc,
            .b = ast.Builder.init(alloc),
            .module_defs = module.defs,
            .imported_defs = module.imported_defs,
            .module_has_svg = module.hasSvg(),
        };

        const body = try emitter.buildModuleBodyLeaky(module);

        var usage = ast.UsageSet{};
        try usage.collectStmts(alloc, body);

        var full: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        try emitter.buildPreamble(&full, &usage);
        try full.appendSlice(alloc, body);
        return full.items;
    }

    pub fn buildBundleStmtsLeaky(alloc: std.mem.Allocator, entries: []const BundleEntry) ![]const ast.Stmt {
        var bundle_targets: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (entries) |entry| {
            try bundle_targets.put(alloc, entry.name, entry.name);
            try bundle_targets.put(alloc, normalizeModuleKey(entry.name), entry.name);
            if (entry.path.len > 0) {
                try bundle_targets.put(alloc, entry.path, entry.name);
                try bundle_targets.put(alloc, normalizeModuleKey(entry.path), entry.name);
                const base = basenameWithoutPact(entry.path);
                if (!bundle_targets.contains(base)) {
                    try bundle_targets.put(alloc, base, entry.name);
                }
            }
        }

        const shared_b = ast.Builder.init(alloc);
        var bundle_body: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        var used_fn_names: std.StringHashMapUnmanaged(void) = .empty;

        for (entries, 0..) |entry, idx| {
            var emitter = NvimEmitter{
                .alloc = alloc,
                .b = shared_b,
                .module_defs = entry.module.defs,
                .imported_defs = entry.module.imported_defs,
                .module_has_svg = entry.module.hasSvg(),
                .bundle_targets = &bundle_targets,
            };

            const mod_body = try emitter.buildModuleBodyLeaky(entry.module);
            const fn_name = try makeModFnName(alloc, entry.name, idx, &used_fn_names);

            try bundle_body.append(alloc, .{
                .func_decl = .{
                    .is_local = true,
                    .target = fn_name,
                    .params = &.{},
                    .body = mod_body,
                },
            });
            try bundle_body.append(alloc, .{
                .assign = .{
                    .target = try shared_b.index(try shared_b.ident("_BUNDLE_FACTORIES"), try shared_b.str(entry.name)),
                    .value = try shared_b.ident(fn_name),
                },
            });
            try bundle_body.append(alloc, .blank_line);
        }

        try bundle_body.append(alloc, .{
            .local_decl = .{ .name = "_MODULES", .init = try shared_b.table(&.{}) },
        });
        for (entries) |entry| {
            try bundle_body.append(alloc, .{
                .assign = .{
                    .target = try shared_b.index(try shared_b.ident("_MODULES"), try shared_b.str(entry.name)),
                    .value = try shared_b.call(try shared_b.ident("_load_bundle"), &.{try shared_b.str(entry.name)}),
                },
            });
        }
        try bundle_body.append(alloc, .blank_line);
        try bundle_body.append(alloc, .{
            .return_stmt = try shared_b.dupeExprs(&.{try shared_b.table(&.{
                .{ .key = .{ .ident = "__bundle" }, .value = try shared_b.boolLit(true) },
                .{ .key = .{ .ident = "modules" }, .value = try shared_b.ident("_MODULES") },
            })}),
        });

        var usage = ast.UsageSet{};
        try usage.collectStmts(alloc, bundle_body.items);

        var shared_emitter = NvimEmitter{
            .alloc = alloc,
            .b = shared_b,
        };
        var full: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        try shared_emitter.buildPreamble(&full, &usage);
        try full.append(alloc, .{ .raw_block = helper_bundle_runtime });
        try full.append(alloc, .blank_line);
        try full.appendSlice(alloc, bundle_body.items);
        return full.items;
    }

    fn buildModuleBodyLeaky(self: *NvimEmitter, module: ir.Module) ![]const ast.Stmt {
        var body: std.ArrayListUnmanaged(ast.Stmt) = .empty;

        var emitted_import = false;
        for (module.imports, 0..) |imp, idx| {
            if (try self.buildImport(&body, imp, idx)) emitted_import = true;
        }
        if (emitted_import) try body.append(self.alloc, .blank_line);

        try self.buildManifest(&body, module);
        try body.append(self.alloc, .blank_line);

        for (module.components) |comp| {
            try self.buildComponent(&body, comp);
            try body.append(self.alloc, .blank_line);
        }

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "exported",
                .init = try self.b.table(&.{
                    .{ .key = .{ .ident = "__manifest" }, .value = try self.b.ident("MANIFEST") },
                    .{ .key = .{ .ident = "__direct" }, .value = try self.b.boolLit(true) },
                }),
            },
        });

        var has_explicit_export = false;
        for (module.components) |comp| {
            if (comp.exported or comp.is_view) has_explicit_export = true;
        }
        for (module.components) |comp| {
            if (!has_explicit_export or comp.exported or comp.is_view) {
                try body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("exported"), comp.name),
                        .value = try self.b.ident(comp.name),
                    },
                });
            }
        }
        try body.append(self.alloc, .{
            .return_stmt = try self.b.dupeExprs(&.{try self.b.ident("exported")}),
        });

        return body.items;
    }

    fn nextTemp(self: *NvimEmitter) usize {
        const id = self.temp_counter;
        self.temp_counter += 1;
        return id;
    }

    fn fmtName(self: *NvimEmitter, comptime fmt: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.alloc, fmt, args);
    }

    fn buildPreamble(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), usage: *const ast.UsageSet) !void {
        try out.append(self.alloc, .{ .raw_block = "-- luacheck: no unused args" });

        if (usage.hasAnyBuiltin()) {
            var buf = std.Io.Writer.Allocating.init(self.alloc);
            try buf.writer.writeAll("local _B = {\n");
            for (builtin_defs) |def| {
                if (usage.usesBuiltin(def.name)) {
                    try buf.writer.writeAll(def.code);
                    try buf.writer.writeByte('\n');
                }
            }
            try buf.writer.writeAll("}\n");
            try out.append(self.alloc, .{ .raw_block = buf.written() });
        }

        if (usage.usesIdent("_DEFAULT_THEME")) {
            try out.append(self.alloc, .{ .raw_block = helper_default_theme });
        }

        const need_virt_lines = usage.usesIdent("_render_virt_lines");
        if (usage.usesIdent("_ensure_hl") or need_virt_lines) {
            try out.append(self.alloc, .{ .raw_block = helper_ensure_hl });
        }

        const need_svg_rect = usage.usesIdent("_svg_rect");
        const need_svg_circle = usage.usesIdent("_svg_circle");
        const need_svg_line = usage.usesIdent("_svg_line");
        const need_svg_path = usage.usesIdent("_svg_path");
        const need_svg_clip = usage.usesIdent("_svg_clip_start") or usage.usesIdent("_svg_clip_end");
        const need_svg_core = usage.usesIdent("_svg_begin") or
            usage.usesIdent("_svg_end") or
            need_svg_rect or
            need_svg_circle or
            need_svg_line or
            need_svg_path or
            need_svg_clip;
        const need_svg_raster = usage.usesIdent("_rasterize_svg") or usage.usesIdent("_release_svg_tiles");

        const need_marks = usage.usesIdent("_clear_marks") or
            usage.usesIdent("_set_mark") or
            need_virt_lines or
            need_svg_raster;

        const need_box = usage.usesIdent("_open_box") or usage.usesIdent("_close_box");
        const need_append = usage.usesIdent("_append") or need_svg_core;
        const need_sanitize = need_append or usage.usesIdent("_sanitize");
        const need_ensure_line = need_append or need_box or need_svg_core or usage.usesIdent("_ensure_line");

        if (need_sanitize) {
            try out.append(self.alloc, .{ .raw_block = helper_sanitize });
        }
        if (need_box) {
            try out.append(self.alloc, .{ .raw_block = helper_display_width });
        }
        if (need_ensure_line) {
            try out.append(self.alloc, .{ .raw_block = helper_ensure_line });
        }
        if (need_append) {
            try out.append(self.alloc, .{ .raw_block = helper_append });
        }
        if (need_box) {
            try out.append(self.alloc, .{ .raw_block = helper_box });
        }
        if (need_marks) {
            try out.append(self.alloc, .{ .raw_block = helper_marks });
        }
        if (need_virt_lines) {
            try out.append(self.alloc, .{ .raw_block = helper_virt_lines });
        }
        if (need_svg_core) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_core });
        }
        if (need_svg_rect) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_rect });
        }
        if (need_svg_circle) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_circle });
        }
        if (need_svg_line) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_line });
        }
        if (need_svg_path) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_path });
        }
        if (need_svg_clip) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_clip });
        }
        if (need_svg_raster) {
            try out.append(self.alloc, .{ .raw_block = helper_svg_raster });
        }
        if (usage.usesIdent("_build_chunks")) {
            try out.append(self.alloc, .{ .raw_block = helper_build_chunks });
        }
        if (usage.usesIdent("_dispatch")) {
            try out.append(self.alloc, .{ .raw_block = helper_dispatch });
        }
        if (usage.usesIdent("_open_window") or usage.usesIdent("_build_win_cfg") or usage.usesIdent("_resolve_dim") or usage.usesIdent("_merge_win_spec")) {
            try out.append(self.alloc, .{ .raw_block = helper_window });
        }
        if (usage.usesIdent("_load_direct")) {
            try out.append(self.alloc, .{ .raw_block = helper_load_direct });
        }
        try out.append(self.alloc, .blank_line);
    }

    fn resolveBundleTarget(self: *const NvimEmitter, raw_path: []const u8) ?[]const u8 {
        const map = self.bundle_targets orelse return null;
        if (map.get(raw_path)) |target| return target;
        const normalized = normalizeModuleKey(raw_path);
        if (map.get(normalized)) |target| return target;
        const base = basenameWithoutPact(raw_path);
        return map.get(base);
    }

    fn buildImport(
        self: *NvimEmitter,
        out: *std.ArrayListUnmanaged(ast.Stmt),
        imp: ir.ImportDecl,
        index: usize,
    ) !bool {
        if (imp.component_names.len == 0) return false;
        const mod_name = try self.fmtName("mod_{d}", .{index});
        const loader_call = if (self.resolveBundleTarget(imp.path)) |bundle_name|
            try self.b.call(
                try self.b.ident("_load_bundle"),
                &.{try self.b.str(bundle_name)},
            )
        else
            try self.b.call(
                try self.b.ident("_load_direct"),
                &.{try self.b.str(imp.path)},
            );
        try out.append(self.alloc, .{
            .local_decl = .{
                .name = mod_name,
                .init = loader_call,
            },
        });
        for (imp.component_names) |name| {
            try out.append(self.alloc, .{
                .local_decl = .{
                    .name = name,
                    .init = try self.b.field(try self.b.ident(mod_name), name),
                },
            });
        }
        return true;
    }

    fn buildTypeSchema(self: *NvimEmitter, t: ir.TypeRef) std.mem.Allocator.Error!*const ast.Expr {
        return switch (t) {
            .id => self.b.table(&.{.{ .key = .{ .ident = "kind" }, .value = try self.b.str("id") }}),
            .text => self.b.table(&.{.{ .key = .{ .ident = "kind" }, .value = try self.b.str("text") }}),
            .number => self.b.table(&.{.{ .key = .{ .ident = "kind" }, .value = try self.b.str("number") }}),
            .bool => self.b.table(&.{.{ .key = .{ .ident = "kind" }, .value = try self.b.str("bool") }}),
            .any => self.b.table(&.{.{ .key = .{ .ident = "kind" }, .value = try self.b.str("any") }}),
            .model => |name| self.b.table(&.{
                .{ .key = .{ .ident = "kind" }, .value = try self.b.str("model") },
                .{ .key = .{ .ident = "name" }, .value = try self.b.str(name) },
            }),
            .port => |name| self.b.table(&.{
                .{ .key = .{ .ident = "kind" }, .value = try self.b.str("port") },
                .{ .key = .{ .ident = "name" }, .value = try self.b.str(name) },
            }),
            .list => |inner| self.b.table(&.{
                .{ .key = .{ .ident = "kind" }, .value = try self.b.str("list") },
                .{ .key = .{ .ident = "item" }, .value = try self.buildTypeSchema(inner.*) },
            }),
            .optional => |inner| self.b.table(&.{
                .{ .key = .{ .ident = "kind" }, .value = try self.b.str("optional") },
                .{ .key = .{ .ident = "inner" }, .value = try self.buildTypeSchema(inner.*) },
            }),
            .string_union => |values| blk: {
                var items: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (values) |val| {
                    try items.append(self.alloc, .{ .value = try self.b.str(val) });
                }
                break :blk self.b.table(&.{
                    .{ .key = .{ .ident = "kind" }, .value = try self.b.str("union") },
                    .{ .key = .{ .ident = "values" }, .value = try self.b.table(items.items) },
                });
            },
        };
    }

    fn buildManifest(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), module: ir.Module) !void {
        var model_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
        for (module.models) |m| {
            var field_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
            for (m.fields) |f| {
                try field_entries.append(self.alloc, .{
                    .key = .{ .expr = try self.b.str(f.name) },
                    .value = try self.buildTypeSchema(f.type_ref),
                });
            }
            try model_entries.append(self.alloc, .{
                .key = .{ .expr = try self.b.str(m.name) },
                .value = try self.b.table(field_entries.items),
            });
        }

        var port_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
        for (module.ports) |p| {
            var source_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
            for (p.sources) |src| {
                try source_entries.append(self.alloc, .{
                    .key = .{ .expr = try self.b.str(src.name) },
                    .value = try self.buildTypeSchema(src.type_ref),
                });
            }

            var intent_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
            for (p.intents) |intent| {
                var param_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (intent.params) |param| {
                    try param_entries.append(self.alloc, .{
                        .value = try self.b.table(&.{
                            .{ .key = .{ .ident = "name" }, .value = try self.b.str(param.name) },
                            .{ .key = .{ .ident = "type" }, .value = try self.buildTypeSchema(param.type_ref) },
                        }),
                    });
                }
                try intent_entries.append(self.alloc, .{
                    .key = .{ .expr = try self.b.str(intent.name) },
                    .value = try self.b.table(param_entries.items),
                });
            }

            try port_entries.append(self.alloc, .{
                .key = .{ .expr = try self.b.str(p.name) },
                .value = try self.b.table(&.{
                    .{ .key = .{ .ident = "sources" }, .value = try self.b.table(source_entries.items) },
                    .{ .key = .{ .ident = "intents" }, .value = try self.b.table(intent_entries.items) },
                }),
            });
        }

        var view_entries: std.ArrayListUnmanaged(ast.TableField) = .empty;
        for (module.components) |comp| {
            if (!comp.is_view) continue;
            var bindings: std.ArrayListUnmanaged(ast.TableField) = .empty;
            for (comp.params) |param| {
                if (!param.is_port) continue;
                try bindings.append(self.alloc, .{
                    .value = try self.b.table(&.{
                        .{ .key = .{ .ident = "param" }, .value = try self.b.str(param.name) },
                        .{ .key = .{ .ident = "port" }, .value = try self.b.str(param.type_ref.port) },
                    }),
                });
            }
            try view_entries.append(self.alloc, .{
                .key = .{ .expr = try self.b.str(comp.name) },
                .value = try self.b.table(&.{
                    .{ .key = .{ .ident = "ports" }, .value = try self.b.table(bindings.items) },
                }),
            });
        }

        try out.append(self.alloc, .{
            .local_decl = .{
                .name = "MANIFEST",
                .init = try self.b.table(&.{
                    .{ .key = .{ .ident = "models" }, .value = try self.b.table(model_entries.items) },
                    .{ .key = .{ .ident = "ports" }, .value = try self.b.table(port_entries.items) },
                    .{ .key = .{ .ident = "views" }, .value = try self.b.table(view_entries.items) },
                }),
            },
        });
    }

    fn buildComponent(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), comp: ir.Component) !void {
        var port_bindings: std.ArrayListUnmanaged(ast.TableField) = .empty;
        for (comp.params) |param| {
            if (!param.is_port) continue;
            try port_bindings.append(self.alloc, .{
                .value = try self.b.table(&.{
                    .{ .key = .{ .ident = "param" }, .value = try self.b.str(param.name) },
                    .{ .key = .{ .ident = "port" }, .value = try self.b.str(param.type_ref.port) },
                }),
            });
        }

        try out.append(self.alloc, .{
            .local_decl = .{
                .name = comp.name,
                .init = try self.b.table(&.{
                    .{ .key = .{ .ident = "name" }, .value = try self.b.str(comp.name) },
                    .{ .key = .{ .ident = "is_view" }, .value = try self.b.boolLit(comp.is_view) },
                    .{ .key = .{ .ident = "manifest" }, .value = try self.b.ident("MANIFEST") },
                    .{ .key = .{ .ident = "ports" }, .value = try self.b.table(port_bindings.items) },
                }),
            },
        });

        try self.buildEmitFn(out, comp);
        try self.buildProjectFn(out, comp);
        if (comp.is_view) {
            try self.buildMountFn(out, comp);
        }
    }

    fn buildEmitFn(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), comp: ir.Component) !void {
        var body: std.ArrayListUnmanaged(ast.Stmt) = .empty;

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "host",
                .init = try self.b.field(try self.b.ident("ctx"), "host"),
            },
        });

        if (comp.states.len > 0) {
            try body.append(self.alloc, .{
                .local_decl = .{
                    .name = "st",
                    .init = try self.b.index(
                        try self.b.field(try self.b.ident("ctx"), "states"),
                        try self.b.ident("key_path"),
                    ),
                },
            });
            var init_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
            try init_stmts.append(self.alloc, .{
                .assign = .{ .target = try self.b.ident("st"), .value = try self.b.table(&.{}) },
            });
            for (comp.states) |st| {
                try init_stmts.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("st"), st.name),
                        .value = try self.buildExpr(st.init),
                    },
                });
            }
            try init_stmts.append(self.alloc, .{
                .assign = .{
                    .target = try self.b.index(
                        try self.b.field(try self.b.ident("ctx"), "states"),
                        try self.b.ident("key_path"),
                    ),
                    .value = try self.b.ident("st"),
                },
            });
            try body.append(self.alloc, .{
                .if_stmt = .{
                    .cond = try self.b.unary(.not_op, try self.b.ident("st")),
                    .then_body = init_stmts.items,
                },
            });
        }

        if (comp.derives.len > 0) {
            try body.append(self.alloc, .{
                .local_decl = .{ .name = "dv", .init = try self.b.table(&.{}) },
            });
            for (comp.derives) |dv| {
                try body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("dv"), dv.name),
                        .value = try self.buildExpr(dv.value),
                    },
                });
            }
        }

        for (comp.body) |node| {
            try self.buildNode(&body, node, .{}, comp.defs);
        }

        try out.append(self.alloc, .{
            .func_decl = .{
                .target = try self.fmtName("{s}._emit", .{comp.name}),
                .params = try self.b.dupeParams(&.{ "ctx", "props", "key_path" }),
                .body = body.items,
            },
        });
    }

    fn buildProjectFn(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), comp: ir.Component) !void {
        var body: std.ArrayListUnmanaged(ast.Stmt) = .empty;

        try body.append(self.alloc, .{
            .assign = .{
                .target = try self.b.ident("opts"),
                .value = try self.b.binary(.or_op, try self.b.ident("opts"), try self.b.table(&.{})),
            },
        });

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "host",
                .init = try self.b.table(&.{
                    .{
                        .key = .{ .ident = "theme" },
                        .value = try self.b.binary(
                            .or_op,
                            try self.b.binary(
                                .and_op,
                                try self.b.field(try self.b.ident("opts"), "host"),
                                try self.b.field(try self.b.field(try self.b.ident("opts"), "host"), "theme"),
                            ),
                            try self.b.ident("_DEFAULT_THEME"),
                        ),
                    },
                    .{
                        .key = .{ .ident = "capability" },
                        .value = try self.b.binary(
                            .or_op,
                            try self.b.binary(
                                .and_op,
                                try self.b.field(try self.b.ident("opts"), "host"),
                                try self.b.field(try self.b.field(try self.b.ident("opts"), "host"), "capability"),
                            ),
                            try self.b.table(&.{
                                .{
                                    .key = .{ .ident = "pixels" },
                                    .value = try self.b.binary(
                                        .eq,
                                        try self.b.field(try self.b.ident("opts"), "pixels"),
                                        try self.b.boolLit(true),
                                    ),
                                },
                            }),
                        ),
                    },
                    .{
                        .key = .{ .ident = "dispatch" },
                        .value = try self.b.binary(
                            .and_op,
                            try self.b.field(try self.b.ident("opts"), "host"),
                            try self.b.field(try self.b.field(try self.b.ident("opts"), "host"), "dispatch"),
                        ),
                    },
                }),
            },
        });

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "ctx",
                .init = try self.b.table(&.{
                    .{ .key = .{ .ident = "lines" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "highlights" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "hits" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "surfaces" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "frames" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "indent" }, .value = try self.b.num("0") },
                    .{ .key = .{ .ident = "inline_row" }, .value = try self.b.nil() },
                    .{ .key = .{ .ident = "current_key" }, .value = try self.b.nil() },
                    .{ .key = .{ .ident = "window" }, .value = try self.b.nil() },
                    .{ .key = .{ .ident = "keymaps" }, .value = try self.b.table(&.{}) },
                    .{ .key = .{ .ident = "buffer_mode" }, .value = try self.b.str("generated") },
                    .{ .key = .{ .ident = "buffer_key" }, .value = try self.b.str(comp.name) },
                    .{ .key = .{ .ident = "buffer_filetype" }, .value = try self.b.nil() },
                    .{
                        .key = .{ .ident = "width" },
                        .value = try self.b.binary(.or_op, try self.b.field(try self.b.ident("opts"), "width"), try self.b.num("80")),
                    },
                    .{
                        .key = .{ .ident = "pixels" },
                        .value = try self.b.binary(
                            .or_op,
                            try self.b.binary(.eq, try self.b.field(try self.b.ident("opts"), "pixels"), try self.b.boolLit(true)),
                            try self.b.binary(
                                .and_op,
                                try self.b.binary(.neq, try self.b.field(try self.b.ident("host"), "capability"), try self.b.nil()),
                                try self.b.binary(
                                    .eq,
                                    try self.b.field(try self.b.field(try self.b.ident("host"), "capability"), "pixels"),
                                    try self.b.boolLit(true),
                                ),
                            ),
                        ),
                    },
                    .{ .key = .{ .ident = "host" }, .value = try self.b.ident("host") },
                    .{
                        .key = .{ .ident = "states" },
                        .value = try self.b.binary(.or_op, try self.b.field(try self.b.ident("opts"), "states"), try self.b.table(&.{})),
                    },
                    .{ .key = .{ .ident = "on_change" }, .value = try self.b.field(try self.b.ident("opts"), "on_change") },
                }),
            },
        });

        try body.append(self.alloc, .{
            .expr_call = try self.b.call(
                try self.b.field(try self.b.ident(comp.name), "_emit"),
                &.{
                    try self.b.ident("ctx"),
                    try self.b.binary(.or_op, try self.b.ident("props"), try self.b.table(&.{})),
                    try self.b.str("root"),
                },
            ),
        });

        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .eq,
                    try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")),
                    try self.b.num("0"),
                ),
                .then_body = try self.b.dupeStmts(&.{.{
                    .assign = .{
                        .target = try self.b.index(try self.b.field(try self.b.ident("ctx"), "lines"), try self.b.num("1")),
                        .value = try self.b.str(""),
                    },
                }}),
            },
        });

        try body.append(self.alloc, .{
            .local_decl = .{ .name = "extmarks", .init = try self.b.table(&.{}) },
        });
        try body.append(self.alloc, .{
            .for_ipairs = .{
                .index = "_",
                .value = "h",
                .iterable = try self.b.field(try self.b.ident("ctx"), "highlights"),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .local_decl = .{
                            .name = "grp",
                            .init = try self.b.call(
                                try self.b.ident("_ensure_hl"),
                                &.{
                                    try self.b.field(try self.b.ident("h"), "fill"),
                                    try self.b.field(try self.b.ident("h"), "bold"),
                                },
                            ),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.ident("grp"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.index(
                                        try self.b.ident("extmarks"),
                                        try self.b.binary(.add, try self.b.unary(.len, try self.b.ident("extmarks")), try self.b.num("1")),
                                    ),
                                    .value = try self.b.table(&.{
                                        .{ .key = .{ .ident = "hl" }, .value = try self.b.ident("grp") },
                                        .{ .key = .{ .ident = "row" }, .value = try self.b.field(try self.b.ident("h"), "row") },
                                        .{
                                            .key = .{ .ident = "col_range" },
                                            .value = try self.b.table(&.{
                                                .{ .key = .{ .ident = "from" }, .value = try self.b.field(try self.b.ident("h"), "col_start") },
                                                .{ .key = .{ .ident = "to" }, .value = try self.b.field(try self.b.ident("h"), "col_end") },
                                            }),
                                        },
                                    }),
                                },
                            }}),
                        },
                    },
                }),
            },
        });

        const dispatch_fn = try self.b.funcExpr(
            &.{ "event_name", "row", "payload" },
            &.{.{
                .return_stmt = try self.b.dupeExprs(&.{try self.b.call(
                    try self.b.ident("_dispatch"),
                    &.{
                        try self.b.field(try self.b.ident("ctx"), "hits"),
                        try self.b.ident("event_name"),
                        try self.b.ident("row"),
                        try self.b.ident("payload"),
                    },
                )}),
            }},
        );

        try body.append(self.alloc, .{
            .return_stmt = try self.b.dupeExprs(&.{try self.b.table(&.{
                .{ .key = .{ .ident = "lines" }, .value = try self.b.field(try self.b.ident("ctx"), "lines") },
                .{ .key = .{ .ident = "highlights" }, .value = try self.b.field(try self.b.ident("ctx"), "highlights") },
                .{ .key = .{ .ident = "extmarks" }, .value = try self.b.ident("extmarks") },
                .{
                    .key = .{ .ident = "chunks" },
                    .value = try self.b.call(
                        try self.b.ident("_build_chunks"),
                        &.{
                            try self.b.field(try self.b.ident("ctx"), "lines"),
                            try self.b.field(try self.b.ident("ctx"), "highlights"),
                        },
                    ),
                },
                .{ .key = .{ .ident = "hits" }, .value = try self.b.field(try self.b.ident("ctx"), "hits") },
                .{ .key = .{ .ident = "surfaces" }, .value = try self.b.field(try self.b.ident("ctx"), "surfaces") },
                .{ .key = .{ .ident = "window" }, .value = try self.b.field(try self.b.ident("ctx"), "window") },
                .{ .key = .{ .ident = "keymaps" }, .value = try self.b.field(try self.b.ident("ctx"), "keymaps") },
                .{ .key = .{ .ident = "buffer_mode" }, .value = try self.b.field(try self.b.ident("ctx"), "buffer_mode") },
                .{ .key = .{ .ident = "buffer_key" }, .value = try self.b.field(try self.b.ident("ctx"), "buffer_key") },
                .{ .key = .{ .ident = "buffer_filetype" }, .value = try self.b.field(try self.b.ident("ctx"), "buffer_filetype") },
                .{ .key = .{ .ident = "dispatch" }, .value = dispatch_fn },
            })}),
        });

        try out.append(self.alloc, .{
            .func_decl = .{
                .target = try self.fmtName("{s}.project", .{comp.name}),
                .params = try self.b.dupeParams(&.{ "props", "opts" }),
                .body = body.items,
            },
        });
    }

    fn buildMountFn(self: *NvimEmitter, out: *std.ArrayListUnmanaged(ast.Stmt), comp: ir.Component) !void {
        var has_ports = false;
        for (comp.params) |param| {
            if (param.is_port) has_ports = true;
        }

        const vim_api = try self.b.field(try self.b.ident("vim"), "api");
        const vim_bo = try self.b.field(try self.b.ident("vim"), "bo");

        var body: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        try body.append(self.alloc, .{
            .assign = .{
                .target = try self.b.ident("opts"),
                .value = try self.b.binary(.or_op, try self.b.ident("opts"), try self.b.table(&.{})),
            },
        });
        try body.append(self.alloc, .{ .local_decl = .{ .name = "states", .init = try self.b.table(&.{}) } });
        try body.append(self.alloc, .{ .local_decl = .{ .name = "props", .init = try self.b.table(&.{}) } });
        try body.append(self.alloc, .{
            .for_pairs = .{
                .key = "k",
                .value = "v",
                .iterable = try self.b.binary(.or_op, try self.b.field(try self.b.ident("opts"), "props"), try self.b.table(&.{})),
                .body = try self.b.dupeStmts(&.{.{
                    .assign = .{
                        .target = try self.b.index(try self.b.ident("props"), try self.b.ident("k")),
                        .value = try self.b.ident("v"),
                    },
                }}),
            },
        });
        try body.append(self.alloc, .{ .local_decl = .{ .name = "resolved_ports", .init = try self.b.table(&.{}) } });
        try body.append(self.alloc, .{ .local_decl = .{ .name = "unsubs", .init = try self.b.table(&.{}) } });

        if (has_ports) {
            try body.append(self.alloc, .{
                .local_decl = .{
                    .name = "port_mod",
                    .init = try self.b.call(try self.b.ident("require"), &.{try self.b.str("ui.pact.port")}),
                },
            });
            try body.append(self.alloc, .{
                .for_ipairs = .{
                    .index = "_",
                    .value = "binding",
                    .iterable = try self.b.field(try self.b.ident(comp.name), "ports"),
                    .body = try self.b.dupeStmts(&.{
                        .{
                            .raw_block = "      local ch, err = port_mod.resolve(binding, MANIFEST, opts)\n      if not ch then error(err or ('missing port ' .. binding.port), 0) end",
                        },
                        .{
                            .assign = .{
                                .target = try self.b.index(try self.b.ident("resolved_ports"), try self.b.field(try self.b.ident("binding"), "param")),
                                .value = try self.b.ident("ch"),
                            },
                        },
                        .{
                            .assign = .{
                                .target = try self.b.index(try self.b.ident("props"), try self.b.field(try self.b.ident("binding"), "param")),
                                .value = try self.b.ident("ch"),
                            },
                        },
                    }),
                },
            });
        }

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "buf",
                .init = try self.b.binary(
                    .or_op,
                    try self.b.field(try self.b.ident("opts"), "bufnr"),
                    try self.b.call(
                        try self.b.field(vim_api, "nvim_create_buf"),
                        &.{ try self.b.boolLit(false), try self.b.boolLit(true) },
                    ),
                ),
            },
        });
        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "owns_buf",
                .init = try self.b.binary(.eq, try self.b.field(try self.b.ident("opts"), "bufnr"), try self.b.nil()),
            },
        });

        const buf_opt = try self.b.index(vim_bo, try self.b.ident("buf"));
        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.ident("owns_buf"),
                .then_body = try self.b.dupeStmts(&.{
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "buftype"), .value = try self.b.str("nofile") } },
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "bufhidden"), .value = try self.b.str("wipe") } },
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "swapfile"), .value = try self.b.boolLit(false) } },
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "buflisted"), .value = try self.b.boolLit(false) } },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.field(try self.b.ident("opts"), "filetype"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.field(buf_opt, "filetype"),
                                    .value = try self.b.field(try self.b.ident("opts"), "filetype"),
                                },
                            }}),
                        },
                    },
                }),
            },
        });

        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "ns",
                .init = try self.b.call(
                    try self.b.field(vim_api, "nvim_create_namespace"),
                    &.{try self.b.str(try self.fmtName("pact.direct.{s}", .{comp.name}))},
                ),
            },
        });
        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "ov_ns",
                .init = try self.b.call(
                    try self.b.field(vim_api, "nvim_create_namespace"),
                    &.{try self.b.str(try self.fmtName("pact.direct.{s}.overlay", .{comp.name}))},
                ),
            },
        });
        var handle_fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
        try handle_fields.appendSlice(self.alloc, &.{
            .{ .key = .{ .ident = "bufnr" }, .value = try self.b.ident("buf") },
            .{ .key = .{ .ident = "win" }, .value = try self.b.field(try self.b.ident("opts"), "win") },
            .{ .key = .{ .ident = "namespace" }, .value = try self.b.ident("ns") },
            .{ .key = .{ .ident = "overlay_namespace" }, .value = try self.b.ident("ov_ns") },
            .{ .key = .{ .ident = "ports" }, .value = try self.b.ident("resolved_ports") },
            .{ .key = .{ .ident = "unmounted" }, .value = try self.b.boolLit(false) },
            .{ .key = .{ .ident = "plan" }, .value = try self.b.nil() },
            .{ .key = .{ .ident = "keymaps" }, .value = try self.b.table(&.{}) },
            .{ .key = .{ .ident = "mark_ids" }, .value = try self.b.table(&.{}) },
            .{ .key = .{ .ident = "ov_mark_ids" }, .value = try self.b.table(&.{}) },
        });
        if (self.module_has_svg) {
            try handle_fields.appendSlice(self.alloc, &.{
                .{ .key = .{ .ident = "bitmaps" }, .value = try self.b.table(&.{}) },
                .{ .key = .{ .ident = "tiles" }, .value = try self.b.table(&.{}) },
            });
        }
        try body.append(self.alloc, .{
            .local_decl = .{
                .name = "handle",
                .init = try self.b.table(handle_fields.items),
            },
        });

        var render_body: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        try render_body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .or_op,
                    try self.b.field(try self.b.ident("handle"), "unmounted"),
                    try self.b.unary(.not_op, try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")})),
                ),
                .then_body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.boolLit(false)}),
                }}),
            },
        });
        try render_body.append(self.alloc, .{
            .local_decl = .{
                .name = "plan",
                .init = try self.b.call(
                    try self.b.field(try self.b.ident(comp.name), "project"),
                    &.{
                        try self.b.ident("props"),
                        try self.b.table(&.{
                            .{ .key = .{ .ident = "width" }, .value = try self.b.field(try self.b.ident("opts"), "width") },
                            .{ .key = .{ .ident = "pixels" }, .value = try self.b.field(try self.b.ident("opts"), "pixels") },
                            .{ .key = .{ .ident = "host" }, .value = try self.b.field(try self.b.ident("opts"), "host") },
                            .{ .key = .{ .ident = "states" }, .value = try self.b.ident("states") },
                            .{ .key = .{ .ident = "on_change" }, .value = try self.b.ident("render") },
                        }),
                    },
                ),
            },
        });
        try render_body.append(self.alloc, .{
            .assign = .{
                .target = try self.b.field(try self.b.ident("handle"), "plan"),
                .value = try self.b.ident("plan"),
            },
        });
        try render_body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(.neq, try self.b.field(try self.b.ident("plan"), "buffer_mode"), try self.b.str("attached")),
                .then_body = try self.b.dupeStmts(&.{
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "modifiable"), .value = try self.b.boolLit(true) } },
                    .{
                        .expr_call = try self.b.call(
                            try self.b.field(vim_api, "nvim_buf_set_lines"),
                            &.{
                                try self.b.ident("buf"),
                                try self.b.num("0"),
                                try self.b.num("-1"),
                                try self.b.boolLit(false),
                                try self.b.field(try self.b.ident("plan"), "lines"),
                            },
                        ),
                    },
                    .{ .assign = .{ .target = try self.b.field(buf_opt, "modifiable"), .value = try self.b.boolLit(false) } },
                }),
            },
        });
        try render_body.append(self.alloc, .{
            .expr_call = try self.b.call(
                try self.b.ident("_clear_marks"),
                &.{
                    try self.b.ident("buf"),
                    try self.b.ident("ns"),
                    try self.b.field(try self.b.ident("handle"), "mark_ids"),
                },
            ),
        });
        const use_virt_lines_cond = try self.b.binary(
            .and_op,
            try self.b.binary(.eq, try self.b.field(try self.b.ident("plan"), "buffer_mode"), try self.b.str("attached")),
            try self.b.binary(
                .or_op,
                try self.b.field(try self.b.ident("opts"), "virt_lines"),
                try self.b.binary(.neq, try self.b.field(try self.b.ident("opts"), "anchor_row"), try self.b.nil()),
            ),
        );
        const hl_loop_stmt = ast.Stmt{
            .for_ipairs = .{
                .index = "_",
                .value = "h",
                .iterable = try self.b.field(try self.b.ident("plan"), "highlights"),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .local_decl = .{
                            .name = "grp",
                            .init = try self.b.call(
                                try self.b.ident("_ensure_hl"),
                                &.{
                                    try self.b.field(try self.b.ident("h"), "fill"),
                                    try self.b.field(try self.b.ident("h"), "bold"),
                                },
                            ),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.ident("grp"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .expr_call = try self.b.call(
                                    try self.b.ident("_set_mark"),
                                    &.{
                                        try self.b.ident("buf"),
                                        try self.b.ident("ns"),
                                        try self.b.field(try self.b.ident("handle"), "mark_ids"),
                                        try self.b.field(try self.b.ident("h"), "row"),
                                        try self.b.field(try self.b.ident("h"), "col_start"),
                                        try self.b.table(&.{
                                            .{ .key = .{ .ident = "end_col" }, .value = try self.b.field(try self.b.ident("h"), "col_end") },
                                            .{ .key = .{ .ident = "hl_group" }, .value = try self.b.ident("grp") },
                                        }),
                                    },
                                ),
                            }}),
                        },
                    },
                }),
            },
        };
        try render_body.append(self.alloc, .{
            .if_stmt = .{
                .cond = use_virt_lines_cond,
                .then_body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.call(
                        try self.b.ident("_render_virt_lines"),
                        &.{
                            try self.b.ident("buf"),
                            try self.b.ident("ns"),
                            try self.b.field(try self.b.ident("handle"), "mark_ids"),
                            try self.b.field(try self.b.ident("plan"), "chunks"),
                            try self.b.binary(.or_op, try self.b.field(try self.b.ident("opts"), "anchor_row"), try self.b.num("0")),
                            try self.b.binary(.eq, try self.b.field(try self.b.ident("opts"), "virt_lines_above"), try self.b.boolLit(true)),
                        },
                    ),
                }}),
                .else_body = try self.b.dupeStmts(&.{hl_loop_stmt}),
            },
        });
        if (self.module_has_svg) {
            const pixels_on = try self.b.binary(
                .or_op,
                try self.b.binary(.eq, try self.b.field(try self.b.ident("opts"), "pixels"), try self.b.boolLit(true)),
                try self.b.binary(
                    .and_op,
                    try self.b.field(try self.b.ident("opts"), "host"),
                    try self.b.binary(
                        .and_op,
                        try self.b.field(try self.b.field(try self.b.ident("opts"), "host"), "capability"),
                        try self.b.binary(
                            .eq,
                            try self.b.field(try self.b.field(try self.b.field(try self.b.ident("opts"), "host"), "capability"), "pixels"),
                            try self.b.boolLit(true),
                        ),
                    ),
                ),
            );
            try render_body.append(self.alloc, .{
                .if_stmt = .{
                    .cond = try self.b.binary(
                        .and_op,
                        try self.b.binary(.gt, try self.b.unary(.len, try self.b.field(try self.b.ident("plan"), "surfaces")), try self.b.num("0")),
                        pixels_on,
                    ),
                    .then_body = try self.b.dupeStmts(&.{.{
                        .expr_call = try self.b.call(
                            try self.b.ident("_rasterize_svg"),
                            &.{
                                try self.b.ident("buf"),
                                try self.b.ident("ov_ns"),
                                try self.b.ident("handle"),
                                try self.b.field(try self.b.ident("plan"), "surfaces"),
                                try self.b.boolLit(true),
                            },
                        ),
                    }}),
                    .else_body = try self.b.dupeStmts(&.{.{
                        .if_stmt = .{
                            .cond = try self.b.binary(
                                .or_op,
                                try self.b.binary(.gt, try self.b.unary(.len, try self.b.field(try self.b.ident("handle"), "tiles")), try self.b.num("0")),
                                try self.b.binary(.gt, try self.b.unary(.len, try self.b.field(try self.b.ident("handle"), "bitmaps")), try self.b.num("0")),
                            ),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .expr_call = try self.b.call(
                                    try self.b.ident("_release_svg_tiles"),
                                    &.{
                                        try self.b.ident("buf"),
                                        try self.b.ident("ov_ns"),
                                        try self.b.ident("handle"),
                                    },
                                ),
                            }}),
                        },
                    }}),
                },
            });
        }
        try render_body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .and_op,
                    try self.b.ident("owns_buf"),
                    try self.b.binary(
                        .and_op,
                        try self.b.unary(.not_op, try self.b.field(try self.b.ident("opts"), "filetype")),
                        try self.b.field(try self.b.ident("plan"), "buffer_filetype"),
                    ),
                ),
                .then_body = try self.b.dupeStmts(&.{.{
                    .assign = .{
                        .target = try self.b.field(buf_opt, "filetype"),
                        .value = try self.b.field(try self.b.ident("plan"), "buffer_filetype"),
                    },
                }}),
            },
        });
        try render_body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .and_op,
                    try self.b.unary(.not_op, try self.b.field(try self.b.ident("handle"), "win")),
                    try self.b.binary(
                        .or_op,
                        try self.b.field(try self.b.ident("plan"), "window"),
                        try self.b.field(try self.b.ident("opts"), "window"),
                    ),
                ),
                .then_body = try self.b.dupeStmts(&.{
                    .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("handle"), "win"),
                            .value = try self.b.call(
                                try self.b.ident("_open_window"),
                                &.{
                                    try self.b.ident("buf"),
                                    try self.b.call(
                                        try self.b.ident("_merge_win_spec"),
                                        &.{
                                            try self.b.field(try self.b.ident("plan"), "window"),
                                            try self.b.field(try self.b.ident("opts"), "window"),
                                        },
                                    ),
                                    try self.b.unary(.len, try self.b.field(try self.b.ident("plan"), "lines")),
                                },
                            ),
                        },
                    },
                    .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("handle"), "_owns_win"),
                            .value = try self.b.boolLit(true),
                        },
                    },
                }),
            },
        });
        try render_body.append(self.alloc, .{
            .return_stmt = try self.b.dupeExprs(&.{try self.b.boolLit(true)}),
        });

        try body.append(self.alloc, .{
            .func_decl = .{
                .is_local = true,
                .target = "render",
                .params = &.{},
                .body = render_body.items,
            },
        });

        if (has_ports) {
            try body.append(self.alloc, .{
                .for_pairs = .{
                    .key = "_",
                    .value = "ch",
                    .iterable = try self.b.ident("resolved_ports"),
                    .body = try self.b.dupeStmts(&.{.{
                        .assign = .{
                            .target = try self.b.index(
                                try self.b.ident("unsubs"),
                                try self.b.binary(.add, try self.b.unary(.len, try self.b.ident("unsubs")), try self.b.num("1")),
                            ),
                            .value = try self.b.methodCall(
                                try self.b.ident("ch"),
                                "subscribe",
                                &.{try self.b.funcExpr(&.{}, &.{.{ .expr_call = try self.b.call(try self.b.ident("render"), &.{}) }})},
                            ),
                        },
                    }}),
                },
            });
        }

        try self.appendHandleMethods(&body);

        try body.append(self.alloc, .{ .expr_call = try self.b.call(try self.b.ident("render"), &.{}) });
        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .and_op,
                    try self.b.field(try self.b.ident("handle"), "plan"),
                    try self.b.field(try self.b.field(try self.b.ident("handle"), "plan"), "keymaps"),
                ),
                .then_body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.methodCall(
                        try self.b.ident("handle"),
                        "bind_plan_keys",
                        &.{try self.b.field(try self.b.field(try self.b.ident("handle"), "plan"), "keymaps")},
                    ),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.field(try self.b.ident("opts"), "keys"),
                .then_body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.methodCall(
                        try self.b.ident("handle"),
                        "bind_keys",
                        &.{try self.b.field(try self.b.ident("opts"), "keys")},
                    ),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.binary(
                    .and_op,
                    try self.b.field(try self.b.ident("handle"), "win"),
                    try self.b.call(
                        try self.b.field(vim_api, "nvim_win_is_valid"),
                        &.{try self.b.field(try self.b.ident("handle"), "win")},
                    ),
                ),
                .then_body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.call(
                        try self.b.field(vim_api, "nvim_create_autocmd"),
                        &.{
                            try self.b.str("WinClosed"),
                            try self.b.table(&.{
                                .{
                                    .key = .{ .ident = "pattern" },
                                    .value = try self.b.call(try self.b.ident("tostring"), &.{try self.b.field(try self.b.ident("handle"), "win")}),
                                },
                                .{ .key = .{ .ident = "once" }, .value = try self.b.boolLit(true) },
                                .{
                                    .key = .{ .ident = "callback" },
                                    .value = try self.b.funcExpr(&.{}, &.{.{
                                        .expr_call = try self.b.methodCall(try self.b.ident("handle"), "unmount", &.{}),
                                    }}),
                                },
                            }),
                        },
                    ),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .if_stmt = .{
                .cond = try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")}),
                .then_body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.call(
                        try self.b.field(vim_api, "nvim_create_autocmd"),
                        &.{
                            try self.b.str("BufWipeout"),
                            try self.b.table(&.{
                                .{ .key = .{ .ident = "buffer" }, .value = try self.b.ident("buf") },
                                .{ .key = .{ .ident = "once" }, .value = try self.b.boolLit(true) },
                                .{
                                    .key = .{ .ident = "callback" },
                                    .value = try self.b.funcExpr(&.{}, &.{.{
                                        .expr_call = try self.b.methodCall(try self.b.ident("handle"), "unmount", &.{}),
                                    }}),
                                },
                            }),
                        },
                    ),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .return_stmt = try self.b.dupeExprs(&.{try self.b.ident("handle")}),
        });

        try out.append(self.alloc, .{
            .func_decl = .{
                .target = try self.fmtName("{s}.mount", .{comp.name}),
                .params = try self.b.dupeParams(&.{"opts"}),
                .body = body.items,
            },
        });
    }

    fn appendHandleMethods(self: *NvimEmitter, body: *std.ArrayListUnmanaged(ast.Stmt)) !void {
        const vim_api = try self.b.field(try self.b.ident("vim"), "api");
        const vim_keymap = try self.b.field(try self.b.ident("vim"), "keymap");
        const self_id = try self.b.ident("self");
        const self_win = try self.b.field(self_id, "win");
        const win_valid = try self.b.binary(
            .and_op,
            self_win,
            try self.b.call(try self.b.field(vim_api, "nvim_win_is_valid"), &.{self_win}),
        );

        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:render",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.call(try self.b.ident("render"), &.{})}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:is_valid",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.binary(
                        .and_op,
                        try self.b.binary(
                            .and_op,
                            try self.b.unary(.not_op, try self.b.field(self_id, "unmounted")),
                            try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")}),
                        ),
                        try self.b.binary(
                            .or_op,
                            try self.b.unary(.not_op, self_win),
                            try self.b.call(try self.b.field(vim_api, "nvim_win_is_valid"), &.{self_win}),
                        ),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:is_destroyed",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.binary(
                        .or_op,
                        try self.b.field(self_id, "unmounted"),
                        try self.b.unary(.not_op, try self.b.methodCall(self_id, "is_valid", &.{})),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:get_bufnr",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.ident("buf")}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:get_lines",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.binary(
                        .or_op,
                        try self.b.binary(
                            .and_op,
                            try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")}),
                            try self.b.call(
                                try self.b.field(vim_api, "nvim_buf_get_lines"),
                                &.{ try self.b.ident("buf"), try self.b.num("0"), try self.b.num("-1"), try self.b.boolLit(false) },
                            ),
                        ),
                        try self.b.table(&.{}),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:get_cursor",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.binary(
                        .or_op,
                        try self.b.binary(
                            .and_op,
                            win_valid,
                            try self.b.call(try self.b.field(vim_api, "nvim_win_get_cursor"), &.{self_win}),
                        ),
                        try self.b.table(&.{
                            .{ .value = try self.b.num("1") },
                            .{ .value = try self.b.num("0") },
                        }),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:get_lnum",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.index(
                        try self.b.methodCall(self_id, "get_cursor", &.{}),
                        try self.b.num("1"),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:set_lnum",
                .params = try self.b.dupeParams(&.{"lnum"}),
                .body = try self.b.dupeStmts(&.{.{
                    .if_stmt = .{
                        .cond = win_valid,
                        .then_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(
                                try self.b.field(vim_api, "nvim_win_set_cursor"),
                                &.{
                                    self_win,
                                    try self.b.table(&.{
                                        .{ .value = try self.b.ident("lnum") },
                                        .{ .value = try self.b.num("0") },
                                    }),
                                },
                            ),
                        }}),
                    },
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:focus",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .if_stmt = .{
                        .cond = win_valid,
                        .then_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(try self.b.field(vim_api, "nvim_set_current_win"), &.{self_win}),
                        }}),
                    },
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:is_focused",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.binary(
                        .and_op,
                        try self.b.binary(.neq, self_win, try self.b.nil()),
                        try self.b.binary(
                            .eq,
                            try self.b.call(try self.b.field(vim_api, "nvim_get_current_win"), &.{}),
                            self_win,
                        ),
                    )}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:get_window",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .return_stmt = try self.b.dupeExprs(&.{try self.b.table(&.{
                        .{ .key = .{ .ident = "win_id" }, .value = self_win },
                        .{
                            .key = .{ .ident = "set_config" },
                            .value = try self.b.funcExpr(
                                &.{ "_", "cfg" },
                                &.{.{
                                    .expr_call = try self.b.methodCall(self_id, "set_config", &.{try self.b.ident("cfg")}),
                                }},
                            ),
                        },
                    })}),
                }}),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:set_config",
                .params = try self.b.dupeParams(&.{"cfg"}),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .if_stmt = .{
                            .cond = try self.b.unary(.not_op, win_valid),
                            .then_body = try self.b.dupeStmts(&.{.{ .return_stmt = &.{} }}),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "cur",
                            .init = try self.b.call(try self.b.field(vim_api, "nvim_win_get_config"), &.{self_win}),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "merged_cfg",
                            .init = try self.b.call(
                                try self.b.ident("_merge_win_spec"),
                                &.{
                                    try self.b.binary(
                                        .and_op,
                                        try self.b.field(self_id, "plan"),
                                        try self.b.field(try self.b.field(self_id, "plan"), "window"),
                                    ),
                                    try self.b.ident("cfg"),
                                },
                            ),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "next_cfg",
                            .init = try self.b.call(
                                try self.b.ident("_build_win_cfg"),
                                &.{
                                    try self.b.ident("merged_cfg"),
                                    try self.b.unary(
                                        .len,
                                        try self.b.binary(
                                            .or_op,
                                            try self.b.binary(
                                                .and_op,
                                                try self.b.field(self_id, "plan"),
                                                try self.b.field(try self.b.field(self_id, "plan"), "lines"),
                                            ),
                                            try self.b.table(&.{}),
                                        ),
                                    ),
                                },
                            ),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.binary(
                                .and_op,
                                try self.b.binary(.eq, try self.b.field(try self.b.ident("cfg"), "height"), try self.b.nil()),
                                try self.b.field(try self.b.ident("cur"), "height"),
                            ),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.field(try self.b.ident("next_cfg"), "height"),
                                    .value = try self.b.field(try self.b.ident("cur"), "height"),
                                },
                            }}),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.binary(
                                .and_op,
                                try self.b.binary(.eq, try self.b.field(try self.b.ident("cfg"), "border"), try self.b.nil()),
                                try self.b.field(try self.b.ident("cur"), "border"),
                            ),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.field(try self.b.ident("next_cfg"), "border"),
                                    .value = try self.b.field(try self.b.ident("cur"), "border"),
                                },
                            }}),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.binary(
                                .and_op,
                                try self.b.binary(.eq, try self.b.field(try self.b.ident("cfg"), "title"), try self.b.nil()),
                                try self.b.field(try self.b.ident("cur"), "title"),
                            ),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.field(try self.b.ident("next_cfg"), "title"),
                                    .value = try self.b.field(try self.b.ident("cur"), "title"),
                                },
                            }}),
                        },
                    },
                    .{
                        .expr_call = try self.b.call(
                            try self.b.field(vim_api, "nvim_win_set_config"),
                            &.{ self_win, try self.b.ident("next_cfg") },
                        ),
                    },
                }),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:set_size",
                .params = try self.b.dupeParams(&.{ "width", "height" }),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .if_stmt = .{
                            .cond = try self.b.unary(.not_op, win_valid),
                            .then_body = try self.b.dupeStmts(&.{.{ .return_stmt = &.{} }}),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "cur",
                            .init = try self.b.call(try self.b.field(vim_api, "nvim_win_get_config"), &.{self_win}),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "cols",
                            .init = try self.b.field(try self.b.field(try self.b.ident("vim"), "o"), "columns"),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "rows",
                            .init = try self.b.field(try self.b.field(try self.b.ident("vim"), "o"), "lines"),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "w",
                            .init = try self.b.call(
                                try self.b.field(try self.b.ident("math"), "max"),
                                &.{
                                    try self.b.num("1"),
                                    try self.b.binary(
                                        .or_op,
                                        try self.b.call(try self.b.ident("_resolve_dim"), &.{ try self.b.ident("width"), try self.b.ident("cols") }),
                                        try self.b.field(try self.b.ident("cur"), "width"),
                                    ),
                                },
                            ),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "h",
                            .init = try self.b.call(
                                try self.b.field(try self.b.ident("math"), "max"),
                                &.{
                                    try self.b.num("1"),
                                    try self.b.binary(
                                        .or_op,
                                        try self.b.call(try self.b.ident("_resolve_dim"), &.{ try self.b.ident("height"), try self.b.ident("rows") }),
                                        try self.b.field(try self.b.ident("cur"), "height"),
                                    ),
                                },
                            ),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "next_cfg",
                            .init = try self.b.table(&.{
                                .{ .key = .{ .ident = "width" }, .value = try self.b.ident("w") },
                                .{ .key = .{ .ident = "height" }, .value = try self.b.ident("h") },
                            }),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.binary(.eq, try self.b.field(try self.b.ident("cur"), "relative"), try self.b.str("editor")),
                            .then_body = try self.b.dupeStmts(&.{
                                .{ .assign = .{ .target = try self.b.field(try self.b.ident("next_cfg"), "relative"), .value = try self.b.str("editor") } },
                                .{
                                    .assign = .{
                                        .target = try self.b.field(try self.b.ident("next_cfg"), "row"),
                                        .value = try self.b.call(
                                            try self.b.field(try self.b.ident("math"), "floor"),
                                            &.{try self.b.binary(.div, try self.b.binary(.sub, try self.b.ident("rows"), try self.b.ident("h")), try self.b.num("2"))},
                                        ),
                                    },
                                },
                                .{
                                    .assign = .{
                                        .target = try self.b.field(try self.b.ident("next_cfg"), "col"),
                                        .value = try self.b.call(
                                            try self.b.field(try self.b.ident("math"), "floor"),
                                            &.{try self.b.binary(.div, try self.b.binary(.sub, try self.b.ident("cols"), try self.b.ident("w")), try self.b.num("2"))},
                                        ),
                                    },
                                },
                            }),
                        },
                    },
                    .{
                        .expr_call = try self.b.call(
                            try self.b.field(vim_api, "nvim_win_set_config"),
                            &.{ self_win, try self.b.ident("next_cfg") },
                        ),
                    },
                }),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:set_overlay",
                .params = try self.b.dupeParams(&.{ "row", "col", "texts" }),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .if_stmt = .{
                            .cond = try self.b.unary(.not_op, try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")})),
                            .then_body = try self.b.dupeStmts(&.{.{ .return_stmt = &.{} }}),
                        },
                    },
                    .{
                        .expr_call = try self.b.call(
                            try self.b.ident("_clear_marks"),
                            &.{ try self.b.ident("buf"), try self.b.ident("ov_ns"), try self.b.field(self_id, "ov_mark_ids") },
                        ),
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.ident("texts"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .expr_call = try self.b.call(
                                    try self.b.ident("_set_mark"),
                                    &.{
                                        try self.b.ident("buf"),
                                        try self.b.ident("ov_ns"),
                                        try self.b.field(self_id, "ov_mark_ids"),
                                        try self.b.ident("row"),
                                        try self.b.ident("col"),
                                        try self.b.table(&.{
                                            .{ .key = .{ .ident = "virt_text" }, .value = try self.b.ident("texts") },
                                            .{ .key = .{ .ident = "virt_text_pos" }, .value = try self.b.str("overlay") },
                                        }),
                                    },
                                ),
                            }}),
                        },
                    },
                }),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:dispatch",
                .params = try self.b.dupeParams(&.{ "event_name", "row", "payload" }),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .if_stmt = .{
                            .cond = try self.b.unary(.not_op, try self.b.field(self_id, "plan")),
                            .then_body = try self.b.dupeStmts(&.{.{ .return_stmt = try self.b.dupeExprs(&.{try self.b.boolLit(false)}) }}),
                        },
                    },
                    .{
                        .local_decl = .{
                            .name = "r",
                            .init = try self.b.ident("row"),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.binary(.eq, try self.b.ident("r"), try self.b.nil()),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.ident("r"),
                                    .value = try self.b.binary(.sub, try self.b.methodCall(self_id, "get_lnum", &.{}), try self.b.num("1")),
                                },
                            }}),
                        },
                    },
                    .{
                        .return_stmt = try self.b.dupeExprs(&.{try self.b.call(
                            try self.b.field(try self.b.field(self_id, "plan"), "dispatch"),
                            &.{ try self.b.ident("event_name"), try self.b.ident("r"), try self.b.ident("payload") },
                        )}),
                    },
                }),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:bind_plan_keys",
                .params = try self.b.dupeParams(&.{"entries"}),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .for_ipairs = .{
                            .index = "_",
                            .value = "entry",
                            .iterable = try self.b.binary(.or_op, try self.b.ident("entries"), try self.b.table(&.{})),
                            .body = try self.b.dupeStmts(&.{
                                .{
                                    .if_stmt = .{
                                        .cond = try self.b.binary(
                                            .and_op,
                                            try self.b.field(try self.b.ident("entry"), "lhs"),
                                            try self.b.binary(.neq, try self.b.field(try self.b.ident("entry"), "lhs"), try self.b.str("")),
                                        ),
                                        .then_body = try self.b.dupeStmts(&.{
                                            .{
                                                .local_decl = .{
                                                    .name = "mode",
                                                    .init = try self.b.binary(.or_op, try self.b.field(try self.b.ident("entry"), "mode"), try self.b.str("n")),
                                                },
                                            },
                                            .{
                                                .local_decl = .{
                                                    .name = "lhs",
                                                    .init = try self.b.field(try self.b.ident("entry"), "lhs"),
                                                },
                                            },
                                            .{
                                                .assign = .{
                                                    .target = try self.b.index(
                                                        try self.b.field(self_id, "keymaps"),
                                                        try self.b.binary(.concat, try self.b.ident("mode"), try self.b.binary(.concat, try self.b.str(":"), try self.b.ident("lhs"))),
                                                    ),
                                                    .value = try self.b.table(&.{
                                                        .{ .key = .{ .ident = "mode" }, .value = try self.b.ident("mode") },
                                                        .{ .key = .{ .ident = "lhs" }, .value = try self.b.ident("lhs") },
                                                    }),
                                                },
                                            },
                                            .{
                                                .expr_call = try self.b.call(
                                                    try self.b.field(vim_keymap, "set"),
                                                    &.{
                                                        try self.b.ident("mode"),
                                                        try self.b.ident("lhs"),
                                                        try self.b.funcExpr(&.{}, &.{.{
                                                            .if_stmt = .{
                                                                .cond = try self.b.field(try self.b.ident("entry"), "handler"),
                                                                .then_body = try self.b.dupeStmts(&.{.{
                                                                    .expr_call = try self.b.call(try self.b.field(try self.b.ident("entry"), "handler"), &.{self_id}),
                                                                }}),
                                                                .else_body = try self.b.dupeStmts(&.{.{
                                                                    .if_stmt = .{
                                                                        .cond = try self.b.field(try self.b.ident("entry"), "event"),
                                                                        .then_body = try self.b.dupeStmts(&.{.{
                                                                            .expr_call = try self.b.methodCall(
                                                                                self_id,
                                                                                "dispatch",
                                                                                &.{try self.b.field(try self.b.ident("entry"), "event")},
                                                                            ),
                                                                        }}),
                                                                    },
                                                                }}),
                                                            },
                                                        }}),
                                                        try self.b.table(&.{
                                                            .{ .key = .{ .ident = "buffer" }, .value = try self.b.ident("buf") },
                                                            .{ .key = .{ .ident = "silent" }, .value = try self.b.boolLit(true) },
                                                            .{ .key = .{ .ident = "nowait" }, .value = try self.b.boolLit(true) },
                                                            .{ .key = .{ .ident = "desc" }, .value = try self.b.field(try self.b.ident("entry"), "desc") },
                                                        }),
                                                    },
                                                ),
                                            },
                                        }),
                                    },
                                },
                            }),
                        },
                    },
                    .{ .return_stmt = try self.b.dupeExprs(&.{self_id}) },
                }),
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:bind_keys",
                .params = try self.b.dupeParams(&.{"map"}),
                .body = try self.b.dupeStmts(&.{
                    .{
                        .for_pairs = .{
                            .key = "lhs",
                            .value = "ev",
                            .iterable = try self.b.binary(.or_op, try self.b.ident("map"), try self.b.table(&.{})),
                            .body = try self.b.dupeStmts(&.{
                                .{
                                    .assign = .{
                                        .target = try self.b.index(
                                            try self.b.field(self_id, "keymaps"),
                                            try self.b.binary(.concat, try self.b.str("n:"), try self.b.ident("lhs")),
                                        ),
                                        .value = try self.b.table(&.{
                                            .{ .key = .{ .ident = "mode" }, .value = try self.b.str("n") },
                                            .{ .key = .{ .ident = "lhs" }, .value = try self.b.ident("lhs") },
                                        }),
                                    },
                                },
                                .{ .local_decl = .{ .name = "target", .init = try self.b.ident("ev") } },
                                .{ .local_decl = .{ .name = "desc", .init = try self.b.nil() } },
                                .{
                                    .if_stmt = .{
                                        .cond = try self.b.binary(
                                            .eq,
                                            try self.b.call(try self.b.ident("type"), &.{try self.b.ident("ev")}),
                                            try self.b.str("table"),
                                        ),
                                        .then_body = try self.b.dupeStmts(&.{
                                            .{ .assign = .{ .target = try self.b.ident("target"), .value = try self.b.index(try self.b.ident("ev"), try self.b.num("1")) } },
                                            .{ .assign = .{ .target = try self.b.ident("desc"), .value = try self.b.field(try self.b.ident("ev"), "desc") } },
                                        }),
                                    },
                                },
                                .{
                                    .expr_call = try self.b.call(
                                        try self.b.field(vim_keymap, "set"),
                                        &.{
                                            try self.b.str("n"),
                                            try self.b.ident("lhs"),
                                            try self.b.funcExpr(&.{}, &.{.{
                                                .if_stmt = .{
                                                    .cond = try self.b.binary(
                                                        .eq,
                                                        try self.b.call(try self.b.ident("type"), &.{try self.b.ident("target")}),
                                                        try self.b.str("function"),
                                                    ),
                                                    .then_body = try self.b.dupeStmts(&.{.{
                                                        .expr_call = try self.b.call(try self.b.ident("target"), &.{self_id}),
                                                    }}),
                                                    .else_body = try self.b.dupeStmts(&.{.{
                                                        .expr_call = try self.b.methodCall(self_id, "dispatch", &.{try self.b.ident("target")}),
                                                    }}),
                                                },
                                            }}),
                                            try self.b.table(&.{
                                                .{ .key = .{ .ident = "buffer" }, .value = try self.b.ident("buf") },
                                                .{ .key = .{ .ident = "silent" }, .value = try self.b.boolLit(true) },
                                                .{ .key = .{ .ident = "nowait" }, .value = try self.b.boolLit(true) },
                                                .{ .key = .{ .ident = "desc" }, .value = try self.b.ident("desc") },
                                            }),
                                        },
                                    ),
                                },
                            }),
                        },
                    },
                    .{ .return_stmt = try self.b.dupeExprs(&.{self_id}) },
                }),
            },
        });
        var unmount_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        try unmount_stmts.appendSlice(self.alloc, &.{
            .{
                .if_stmt = .{
                    .cond = try self.b.field(self_id, "unmounted"),
                    .then_body = try self.b.dupeStmts(&.{.{ .return_stmt = &.{} }}),
                },
            },
            .{ .assign = .{ .target = try self.b.field(self_id, "unmounted"), .value = try self.b.boolLit(true) } },
            .{
                .for_ipairs = .{
                    .index = "_",
                    .value = "unsub",
                    .iterable = try self.b.ident("unsubs"),
                    .body = try self.b.dupeStmts(&.{.{ .expr_call = try self.b.call(try self.b.ident("unsub"), &.{}) }}),
                },
            },
        });
        if (self.module_has_svg) {
            try unmount_stmts.append(self.alloc, .{
                .expr_call = try self.b.call(
                    try self.b.ident("_release_svg_tiles"),
                    &.{ try self.b.ident("buf"), try self.b.ident("ov_ns"), self_id },
                ),
            });
        }
        try unmount_stmts.appendSlice(self.alloc, &.{
            .{
                .if_stmt = .{
                    .cond = try self.b.call(try self.b.field(vim_api, "nvim_buf_is_valid"), &.{try self.b.ident("buf")}),
                    .then_body = try self.b.dupeStmts(&.{
                        .{
                            .expr_call = try self.b.call(
                                try self.b.ident("_clear_marks"),
                                &.{ try self.b.ident("buf"), try self.b.ident("ns"), try self.b.field(self_id, "mark_ids") },
                            ),
                        },
                        .{
                            .expr_call = try self.b.call(
                                try self.b.ident("_clear_marks"),
                                &.{ try self.b.ident("buf"), try self.b.ident("ov_ns"), try self.b.field(self_id, "ov_mark_ids") },
                            ),
                        },
                        .{
                            .for_pairs = .{
                                .key = "_",
                                .value = "km",
                                .iterable = try self.b.field(self_id, "keymaps"),
                                .body = try self.b.dupeStmts(&.{.{
                                    .expr_call = try self.b.call(
                                        try self.b.ident("pcall"),
                                        &.{
                                            try self.b.field(vim_keymap, "del"),
                                            try self.b.field(try self.b.ident("km"), "mode"),
                                            try self.b.field(try self.b.ident("km"), "lhs"),
                                            try self.b.table(&.{.{ .key = .{ .ident = "buffer" }, .value = try self.b.ident("buf") }}),
                                        },
                                    ),
                                }}),
                            },
                        },
                    }),
                },
            },
            .{
                .if_stmt = .{
                    .cond = try self.b.binary(.and_op, try self.b.field(self_id, "_owns_win"), win_valid),
                    .then_body = try self.b.dupeStmts(&.{.{
                        .expr_call = try self.b.call(
                            try self.b.ident("pcall"),
                            &.{ try self.b.field(vim_api, "nvim_win_close"), self_win, try self.b.boolLit(true) },
                        ),
                    }}),
                },
            },
            .{
                .if_stmt = .{
                    .cond = try self.b.binary(
                        .eq,
                        try self.b.call(try self.b.ident("type"), &.{try self.b.field(try self.b.ident("opts"), "on_close")}),
                        try self.b.str("function"),
                    ),
                    .then_body = try self.b.dupeStmts(&.{.{
                        .expr_call = try self.b.call(try self.b.field(try self.b.ident("opts"), "on_close"), &.{self_id}),
                    }}),
                },
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:unmount",
                .params = &.{},
                .body = unmount_stmts.items,
            },
        });
        try body.append(self.alloc, .{
            .func_decl = .{
                .target = "handle:destroy",
                .params = &.{},
                .body = try self.b.dupeStmts(&.{.{
                    .expr_call = try self.b.methodCall(self_id, "unmount", &.{}),
                }}),
            },
        });
    }

    fn findDef(self: *const NvimEmitter, id: []const u8, local_defs: []const ir.DefEntry) ?ir.ElementNode {
        for (local_defs) |def| {
            if (std.mem.eql(u8, def.id, id)) return def.element;
        }
        for (self.module_defs) |def| {
            if (std.mem.eql(u8, def.id, id)) return def.element;
        }
        for (self.imported_defs) |def| {
            if (std.mem.eql(u8, def.id, id)) return def.element;
        }
        return null;
    }

    fn findAttr(attrs: []const ir.Attribute, name: []const u8) ?ir.AttrValue {
        for (attrs) |a| {
            if (std.mem.eql(u8, a.name, name)) return a.value;
        }
        return null;
    }

    fn resolveAttr(
        self: *const NvimEmitter,
        elem: ir.ElementNode,
        name: []const u8,
        local_defs: []const ir.DefEntry,
    ) ?ir.AttrValue {
        if (findAttr(elem.attrs, name)) |v| return v;
        if (findAttr(elem.attrs, "style")) |style_val| {
            if (style_val == .string and style_val.string.len > 1 and style_val.string[0] == '#') {
                if (self.findDef(style_val.string[1..], local_defs)) |def_elem| {
                    if (findAttr(def_elem.attrs, name)) |dv| return dv;
                }
            }
        }
        return null;
    }

    fn resolveStyle(
        self: *const NvimEmitter,
        elem: ir.ElementNode,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
    ) InheritedStyle {
        return .{
            .fill = self.resolveAttr(elem, "fill", local_defs) orelse inherited.fill,
            .stroke = self.resolveAttr(elem, "stroke", local_defs) orelse inherited.stroke,
            .stroke_width = self.resolveAttr(elem, "stroke-width", local_defs) orelse inherited.stroke_width,
            .opacity = self.resolveAttr(elem, "opacity", local_defs) orelse inherited.opacity,
            .font_weight = self.resolveAttr(elem, "font-weight", local_defs) orelse inherited.font_weight,
        };
    }

    fn expandUse(
        self: *const NvimEmitter,
        elem: ir.ElementNode,
        local_defs: []const ir.DefEntry,
    ) std.mem.Allocator.Error!?ir.ElementNode {
        const href_val = findAttr(elem.attrs, "href") orelse return null;
        if (href_val != .string or href_val.string.len <= 1 or href_val.string[0] != '#') return null;
        const target = self.findDef(href_val.string[1..], local_defs) orelse return null;

        var merged_attrs: std.ArrayListUnmanaged(ir.Attribute) = .empty;
        for (target.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, "id")) continue;
            if (findAttr(elem.attrs, attr.name) != null) continue;
            try merged_attrs.append(self.alloc, attr);
        }
        for (elem.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, "href")) continue;
            try merged_attrs.append(self.alloc, attr);
        }

        var merged_events: std.ArrayListUnmanaged(ir.EventHandler) = .empty;
        for (target.events) |ev| {
            var overridden = false;
            for (elem.events) |override| {
                if (std.mem.eql(u8, override.event, ev.event)) {
                    overridden = true;
                    break;
                }
            }
            if (!overridden) try merged_events.append(self.alloc, ev);
        }
        for (elem.events) |ev| {
            try merged_events.append(self.alloc, ev);
        }

        return .{
            .kind = target.kind,
            .tag = target.tag,
            .attrs = try merged_attrs.toOwnedSlice(self.alloc),
            .events = try merged_events.toOwnedSlice(self.alloc),
            .children = target.children,
            .span = elem.span,
        };
    }

    fn resolveClipRect(
        self: *const NvimEmitter,
        elem: ir.ElementNode,
        local_defs: []const ir.DefEntry,
    ) ?ir.ElementNode {
        const clip_val = self.resolveAttr(elem, "clip-path", local_defs) orelse return null;
        if (clip_val != .string) return null;
        const raw = clip_val.string;
        if (!std.mem.startsWith(u8, raw, "url(#") or !std.mem.endsWith(u8, raw, ")") or raw.len <= 6) return null;
        const ref_id = raw[5 .. raw.len - 1];
        const clip_node = self.findDef(ref_id, local_defs) orelse return null;
        if (clip_node.kind != .clip_path) return null;
        for (clip_node.children) |child| {
            if (child == .element and child.element.kind == .rect) return child.element;
        }
        return null;
    }

    fn buildNode(
        self: *NvimEmitter,
        out: *std.ArrayListUnmanaged(ast.Stmt),
        node: ir.Node,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
    ) std.mem.Allocator.Error!void {
        switch (node) {
            .element => |elem| try self.buildElement(out, elem, inherited, local_defs),
            .text_literal => |lit| {
                if (lit.value.len > 0) {
                    try out.append(self.alloc, .{
                        .expr_call = try self.b.call(
                            try self.b.ident("_append"),
                            &.{
                                try self.b.ident("ctx"),
                                try self.b.str(lit.value),
                                try self.buildOptAttrValue(inherited.fill),
                                try self.buildBoldCheck(inherited.font_weight),
                            },
                        ),
                    });
                }
            },
            .text_expr => |texpr| {
                try out.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_append"),
                        &.{
                            try self.b.ident("ctx"),
                            try self.buildExpr(texpr.expr),
                            try self.buildOptAttrValue(inherited.fill),
                            try self.buildBoldCheck(inherited.font_weight),
                        },
                    ),
                });
            },
            .repeat => |rep| {
                const loop_var = try self.fmtName("loop_{d}", .{rep.depth});
                const key_var = try self.fmtName("key_{d}", .{rep.depth});
                var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                try block.append(self.alloc, .{
                    .local_decl = .{ .name = "_seen", .init = try self.b.table(&.{}) },
                });

                var loop_body: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                try loop_body.append(self.alloc, .{
                    .local_decl = .{
                        .name = key_var,
                        .init = try self.b.call(
                            try self.b.ident("tostring"),
                            &.{try self.b.binary(.or_op, try self.buildExpr(rep.key), try self.b.str(""))},
                        ),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .if_stmt = .{
                        .cond = try self.b.binary(
                            .or_op,
                            try self.b.binary(.eq, try self.b.ident(key_var), try self.b.str("")),
                            try self.b.index(try self.b.ident("_seen"), try self.b.ident(key_var)),
                        ),
                        .then_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(
                                try self.b.ident("error"),
                                &.{
                                    try self.b.binary(.concat, try self.b.str("invalid or duplicate key: "), try self.b.ident(key_var)),
                                    try self.b.num("0"),
                                },
                            ),
                        }}),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.index(try self.b.ident("_seen"), try self.b.ident(key_var)),
                        .value = try self.b.boolLit(true),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .local_decl = .{
                        .name = "_pk",
                        .init = try self.b.field(try self.b.ident("ctx"), "current_key"),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("ctx"), "current_key"),
                        .value = try self.b.binary(
                            .or_op,
                            try self.b.binary(
                                .and_op,
                                try self.b.ident("_pk"),
                                try self.b.binary(
                                    .concat,
                                    try self.b.ident("_pk"),
                                    try self.b.binary(.concat, try self.b.str("/"), try self.b.ident(key_var)),
                                ),
                            ),
                            try self.b.ident(key_var),
                        ),
                    },
                });
                for (rep.body) |child| {
                    try self.buildNode(&loop_body, child, inherited, local_defs);
                }
                try loop_body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("ctx"), "current_key"),
                        .value = try self.b.ident("_pk"),
                    },
                });

                try block.append(self.alloc, .{
                    .for_ipairs = .{
                        .index = "_",
                        .value = loop_var,
                        .iterable = try self.b.binary(.or_op, try self.buildExpr(rep.iterable), try self.b.table(&.{})),
                        .body = loop_body.items,
                    },
                });
                try out.append(self.alloc, .{ .do_block = block.items });
            },
            .conditional => |cond| {
                var then_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                for (cond.then_body) |child| {
                    try self.buildNode(&then_stmts, child, inherited, local_defs);
                }
                var else_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                for (cond.else_body) |child| {
                    try self.buildNode(&else_stmts, child, inherited, local_defs);
                }
                try out.append(self.alloc, .{
                    .if_stmt = .{
                        .cond = try self.buildExpr(cond.condition),
                        .then_body = then_stmts.items,
                        .else_body = else_stmts.items,
                    },
                });
            },
        }
    }

    fn buildElement(
        self: *NvimEmitter,
        out: *std.ArrayListUnmanaged(ast.Stmt),
        elem: ir.ElementNode,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
    ) std.mem.Allocator.Error!void {
        if (elem.kind == .defs) return;

        const style = self.resolveStyle(elem, inherited, local_defs);
        const has_events = elem.events.len > 0 and elem.kind != .key;
        var scoped: std.ArrayListUnmanaged(ast.Stmt) = .empty;
        const target = if (has_events) &scoped else out;

        if (has_events) {
            const ctx_inline = try self.b.field(try self.b.ident("ctx"), "inline_row");
            try target.append(self.alloc, .{
                .local_decl = .{
                    .name = "_hs",
                    .init = try self.b.binary(
                        .or_op,
                        try self.b.binary(.and_op, ctx_inline, try self.b.binary(.sub, ctx_inline, try self.b.num("1"))),
                        try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")),
                    ),
                },
            });
        }

        switch (elem.kind) {
            .window => {
                var fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (elem.attrs) |attr| {
                    try fields.append(self.alloc, .{
                        .key = .{ .expr = try self.b.str(attr.name) },
                        .value = try self.buildAttrValue(attr.value),
                    });
                }
                try target.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.field(try self.b.ident("ctx"), "window"),
                        .value = try self.b.table(fields.items),
                    },
                });
                for (elem.children) |child| {
                    try self.buildNode(target, child, style, local_defs);
                }
            },
            .buffer => {
                if (findAttr(elem.attrs, "mode")) |m| {
                    try target.append(self.alloc, .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("ctx"), "buffer_mode"),
                            .value = try self.buildAttrValue(m),
                        },
                    });
                }
                if (findAttr(elem.attrs, "key")) |k| {
                    try target.append(self.alloc, .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("ctx"), "buffer_key"),
                            .value = try self.buildAttrValue(k),
                        },
                    });
                }
                if (findAttr(elem.attrs, "filetype")) |ft| {
                    try target.append(self.alloc, .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("ctx"), "buffer_filetype"),
                            .value = try self.buildAttrValue(ft),
                        },
                    });
                }
                for (elem.children) |child| {
                    try self.buildNode(target, child, style, local_defs);
                }
            },
            .key => {
                var km_fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                if (findAttr(elem.attrs, "lhs")) |lhs| {
                    try km_fields.append(self.alloc, .{ .key = .{ .ident = "lhs" }, .value = try self.buildAttrValue(lhs) });
                }
                if (findAttr(elem.attrs, "mode")) |mode_attr| {
                    try km_fields.append(self.alloc, .{ .key = .{ .ident = "mode" }, .value = try self.buildAttrValue(mode_attr) });
                }
                if (findAttr(elem.attrs, "desc")) |desc_attr| {
                    try km_fields.append(self.alloc, .{ .key = .{ .ident = "desc" }, .value = try self.buildAttrValue(desc_attr) });
                }
                if (findAttr(elem.attrs, "event")) |ev_attr| {
                    try km_fields.append(self.alloc, .{ .key = .{ .ident = "event" }, .value = try self.buildAttrValue(ev_attr) });
                }
                for (elem.events) |ev| {
                    if (std.mem.eql(u8, ev.event, "press")) {
                        const press_fn = try self.b.funcExpr(
                            &.{ "event", "value" },
                            &.{
                                .{ .local_decl = .{ .name = "_res", .init = try self.buildExpr(ev.body) } },
                                .{ .return_stmt = try self.b.dupeExprs(&.{try self.b.ident("_res")}) },
                            },
                        );
                        try km_fields.append(self.alloc, .{ .key = .{ .ident = "handler" }, .value = press_fn });
                        break;
                    }
                }
                const ctx_km = try self.b.field(try self.b.ident("ctx"), "keymaps");
                try target.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.index(ctx_km, try self.b.binary(.add, try self.b.unary(.len, ctx_km), try self.b.num("1"))),
                        .value = try self.b.table(km_fields.items),
                    },
                });
            },
            .component => {
                const tid = self.nextTemp();
                var fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (elem.attrs) |attr| {
                    try fields.append(self.alloc, .{
                        .key = .{ .expr = try self.b.str(attr.name) },
                        .value = try self.buildAttrValue(attr.value),
                    });
                }
                const key_suffix = try self.fmtName("/{s}:", .{elem.tag});
                const key_expr = try self.b.binary(
                    .concat,
                    try self.b.ident("key_path"),
                    try self.b.binary(
                        .concat,
                        try self.b.str(key_suffix),
                        try self.b.call(
                            try self.b.ident("tostring"),
                            &.{try self.b.binary(.or_op, try self.b.field(try self.b.ident("ctx"), "current_key"), try self.b.intLit(tid))},
                        ),
                    ),
                );
                try target.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.field(try self.b.ident(elem.tag), "_emit"),
                        &.{ try self.b.ident("ctx"), try self.b.table(fields.items), key_expr },
                    ),
                });
            },
            .text, .tspan => {
                if (elem.children.len == 0) {
                    try target.append(self.alloc, .{
                        .expr_call = try self.b.call(
                            try self.b.ident("_append"),
                            &.{ try self.b.ident("ctx"), try self.b.str(""), try self.b.nil(), try self.b.boolLit(false) },
                        ),
                    });
                } else {
                    var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                    try block.append(self.alloc, .{
                        .local_decl = .{
                            .name = "_tr",
                            .init = try self.b.binary(
                                .or_op,
                                try self.b.field(try self.b.ident("ctx"), "inline_row"),
                                try self.b.binary(.add, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")), try self.b.num("1")),
                            ),
                        },
                    });
                    try block.append(self.alloc, .{
                        .local_decl = .{ .name = "_pi", .init = try self.b.field(try self.b.ident("ctx"), "inline_row") },
                    });
                    try block.append(self.alloc, .{
                        .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_tr") },
                    });
                    try block.append(self.alloc, .{
                        .expr_call = try self.b.call(try self.b.ident("_ensure_line"), &.{ try self.b.ident("ctx"), try self.b.ident("_tr") }),
                    });
                    for (elem.children) |child| {
                        try self.buildNode(&block, child, style, local_defs);
                    }
                    try block.append(self.alloc, .{
                        .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_pi") },
                    });
                    if (findAttr(elem.attrs, "stroke")) |stroke_val| {
                        const ctx_hl = try self.b.field(try self.b.ident("ctx"), "highlights");
                        const line_expr = try self.b.binary(
                            .or_op,
                            try self.b.index(try self.b.field(try self.b.ident("ctx"), "lines"), try self.b.ident("_tr")),
                            try self.b.str(""),
                        );
                        try block.append(self.alloc, .{
                            .if_stmt = .{
                                .cond = try self.b.unary(.not_op, try self.b.ident("_pi")),
                                .then_body = try self.b.dupeStmts(&.{.{
                                    .assign = .{
                                        .target = try self.b.index(ctx_hl, try self.b.binary(.add, try self.b.unary(.len, ctx_hl), try self.b.num("1"))),
                                        .value = try self.b.table(&.{
                                            .{ .key = .{ .ident = "row" }, .value = try self.b.binary(.sub, try self.b.ident("_tr"), try self.b.num("1")) },
                                            .{ .key = .{ .ident = "col_start" }, .value = try self.b.num("0") },
                                            .{ .key = .{ .ident = "col_end" }, .value = try self.b.unary(.len, line_expr) },
                                            .{ .key = .{ .ident = "fill" }, .value = try self.buildAttrValue(stroke_val) },
                                            .{ .key = .{ .ident = "bold" }, .value = try self.b.boolLit(false) },
                                        }),
                                    },
                                }}),
                            },
                        });
                    }
                    try target.append(self.alloc, .{ .do_block = block.items });
                }
            },
            .input => {
                var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                const val_expr = if (findAttr(elem.attrs, "value")) |v| try self.buildAttrValue(v) else try self.b.str("");
                const ph_expr = if (findAttr(elem.attrs, "placeholder")) |p| try self.buildAttrValue(p) else try self.b.str("");
                try block.append(self.alloc, .{ .local_decl = .{ .name = "_iv", .init = val_expr } });
                try block.append(self.alloc, .{ .local_decl = .{ .name = "_ip", .init = ph_expr } });
                try block.append(self.alloc, .{
                    .local_decl = .{
                        .name = "_ir",
                        .init = try self.b.binary(
                            .or_op,
                            try self.b.field(try self.b.ident("ctx"), "inline_row"),
                            try self.b.binary(.add, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")), try self.b.num("1")),
                        ),
                    },
                });
                try block.append(self.alloc, .{
                    .local_decl = .{ .name = "_pi", .init = try self.b.field(try self.b.ident("ctx"), "inline_row") },
                });
                try block.append(self.alloc, .{
                    .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_ir") },
                });
                try block.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_append"),
                        &.{ try self.b.ident("ctx"), try self.b.str("[ "), try self.b.str("#3b4261"), try self.b.boolLit(false) },
                    ),
                });
                try block.append(self.alloc, .{
                    .local_decl = .{
                        .name = "_is",
                        .init = try self.b.call(try self.b.ident("_sanitize"), &.{try self.b.ident("_iv")}),
                    },
                });
                try block.append(self.alloc, .{
                    .if_stmt = .{
                        .cond = try self.b.binary(.neq, try self.b.ident("_is"), try self.b.str("")),
                        .then_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(
                                try self.b.ident("_append"),
                                &.{ try self.b.ident("ctx"), try self.b.ident("_is"), try self.buildOptAttrValue(style.fill), try self.b.boolLit(false) },
                            ),
                        }}),
                        .else_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(
                                try self.b.ident("_append"),
                                &.{
                                    try self.b.ident("ctx"),
                                    try self.b.call(try self.b.ident("_sanitize"), &.{try self.b.ident("_ip")}),
                                    try self.b.str("#565f89"),
                                    try self.b.boolLit(false),
                                },
                            ),
                        }}),
                    },
                });
                try block.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_append"),
                        &.{ try self.b.ident("ctx"), try self.b.str(" ]"), try self.b.str("#3b4261"), try self.b.boolLit(false) },
                    ),
                });
                try block.append(self.alloc, .{
                    .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_pi") },
                });
                try target.append(self.alloc, .{ .do_block = block.items });
            },
            .use_ref => {
                if (try self.expandUse(elem, local_defs)) |expanded| {
                    try self.buildElement(target, expanded, inherited, local_defs);
                }
            },
            .svg => {
                var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                const w_expr = try self.buildOptAttrValue(self.resolveAttr(elem, "width", local_defs));
                const h_expr = try self.buildOptAttrValue(self.resolveAttr(elem, "height", local_defs));
                const vb_expr = try self.buildOptAttrValue(self.resolveAttr(elem, "viewBox", local_defs));
                const fb_expr = try self.buildOptAttrValue(self.resolveAttr(elem, "fallback", local_defs));
                try block.append(self.alloc, .{
                    .local_decl = .{
                        .name = "_svg",
                        .init = try self.b.call(
                            try self.b.ident("_svg_begin"),
                            &.{ try self.b.ident("ctx"), w_expr, h_expr, vb_expr, fb_expr },
                        ),
                    },
                });
                for (elem.children) |child| {
                    try self.buildSvgNode(&block, child, style, local_defs, 0);
                }
                try block.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_svg_end"),
                        &.{
                            try self.b.ident("ctx"),
                            try self.b.ident("_svg"),
                            try self.buildOptAttrValue(style.fill),
                            try self.buildBoldCheck(style.font_weight),
                        },
                    ),
                });
                try target.append(self.alloc, .{ .do_block = block.items });
            },
            .group, .rect => {
                const is_row = if (self.resolveAttr(elem, "direction", local_defs)) |d|
                    d == .string and std.mem.eql(u8, d.string, "row")
                else
                    false;
                const stroke_attr = if (elem.kind == .rect) self.resolveAttr(elem, "stroke", local_defs) else null;
                const rx_attr = self.resolveAttr(elem, "rx", local_defs);
                const pad_attr = self.resolveAttr(elem, "padding", local_defs);
                const gap_attr = self.resolveAttr(elem, "gap", local_defs);

                const needs_scope = stroke_attr != null or pad_attr != null or is_row;
                var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                const inner = if (needs_scope) &block else target;

                if (stroke_attr) |sa| {
                    try inner.append(self.alloc, .{
                        .local_decl = .{ .name = "_bx", .init = try self.b.unary(.not_op, try self.b.field(try self.b.ident("ctx"), "inline_row")) },
                    });
                    try inner.append(self.alloc, .{
                        .local_decl = .{ .name = "_bi", .init = try self.b.field(try self.b.ident("ctx"), "indent") },
                    });
                    try inner.append(self.alloc, .{
                        .if_stmt = .{
                            .cond = try self.b.ident("_bx"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.ident("_bi"),
                                    .value = try self.b.call(
                                        try self.b.ident("_open_box"),
                                        &.{
                                            try self.b.ident("ctx"),
                                            try self.buildAttrValue(sa),
                                            try self.buildOptAttrValue(rx_attr),
                                            try self.buildOptAttrValue(pad_attr),
                                        },
                                    ),
                                },
                            }}),
                        },
                    });
                } else if (pad_attr) |pa| {
                    try inner.append(self.alloc, .{
                        .local_decl = .{ .name = "_bi", .init = try self.b.field(try self.b.ident("ctx"), "indent") },
                    });
                    try inner.append(self.alloc, .{
                        .if_stmt = .{
                            .cond = try self.b.unary(.not_op, try self.b.field(try self.b.ident("ctx"), "inline_row")),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .assign = .{
                                    .target = try self.b.field(try self.b.ident("ctx"), "indent"),
                                    .value = try self.b.binary(
                                        .add,
                                        try self.b.field(try self.b.ident("ctx"), "indent"),
                                        try self.b.binary(.or_op, try self.b.call(try self.b.ident("tonumber"), &.{try self.buildAttrValue(pa)}), try self.b.num("0")),
                                    ),
                                },
                            }}),
                        },
                    });
                }

                if (is_row) {
                    try inner.append(self.alloc, .{
                        .local_decl = .{
                            .name = "_ri",
                            .init = try self.b.binary(
                                .or_op,
                                try self.b.field(try self.b.ident("ctx"), "inline_row"),
                                try self.b.binary(.add, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")), try self.b.num("1")),
                            ),
                        },
                    });
                    try inner.append(self.alloc, .{
                        .local_decl = .{ .name = "_pi", .init = try self.b.field(try self.b.ident("ctx"), "inline_row") },
                    });
                    try inner.append(self.alloc, .{
                        .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_ri") },
                    });

                    const static_zero_gap = isZeroGapAttr(gap_attr);
                    if (gap_attr != null and !static_zero_gap) {
                        try inner.append(self.alloc, .{
                            .local_decl = .{
                                .name = "_gn",
                                .init = try self.b.binary(.or_op, try self.b.call(try self.b.ident("tonumber"), &.{try self.buildAttrValue(gap_attr.?)}), try self.b.num("0")),
                            },
                        });
                        try inner.append(self.alloc, .{
                            .local_decl = .{
                                .name = "_gs",
                                .init = try self.b.binary(
                                    .or_op,
                                    try self.b.binary(
                                        .and_op,
                                        try self.b.binary(.gt, try self.b.ident("_gn"), try self.b.num("0")),
                                        try self.b.call(try self.b.field(try self.b.ident("string"), "rep"), &.{ try self.b.str(" "), try self.b.ident("_gn") }),
                                    ),
                                    try self.b.str(""),
                                ),
                            },
                        });
                    }
                    for (elem.children, 0..) |child, idx| {
                        if (gap_attr != null and !static_zero_gap and idx > 0) {
                            const row_ref = try self.b.index(try self.b.field(try self.b.ident("ctx"), "lines"), try self.b.ident("_ri"));
                            try inner.append(self.alloc, .{
                                .if_stmt = .{
                                    .cond = try self.b.binary(
                                        .and_op,
                                        try self.b.binary(.neq, try self.b.ident("_gs"), try self.b.str("")),
                                        try self.b.binary(.and_op, row_ref, try self.b.binary(.gt, try self.b.unary(.len, row_ref), try self.b.num("0"))),
                                    ),
                                    .then_body = try self.b.dupeStmts(&.{.{
                                        .assign = .{
                                            .target = row_ref,
                                            .value = try self.b.binary(.concat, row_ref, try self.b.ident("_gs")),
                                        },
                                    }}),
                                },
                            });
                        }
                        try self.buildNode(inner, child, style, local_defs);
                    }
                    try inner.append(self.alloc, .{
                        .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "inline_row"), .value = try self.b.ident("_pi") },
                    });
                } else {
                    const static_zero_gap = isZeroGapAttr(gap_attr);
                    for (elem.children, 0..) |child, idx| {
                        if (gap_attr != null and !static_zero_gap and idx > 0) {
                            const blank_body = try self.b.dupeStmts(&.{
                                .{
                                    .local_decl = .{
                                        .name = "_b",
                                        .init = try self.b.binary(.add, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")), try self.b.num("1")),
                                    },
                                },
                                .{
                                    .if_stmt = .{
                                        .cond = try self.b.binary(.gt, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "frames")), try self.b.num("0")),
                                        .then_body = try self.b.dupeStmts(&.{.{
                                            .expr_call = try self.b.call(try self.b.ident("_ensure_line"), &.{ try self.b.ident("ctx"), try self.b.ident("_b") }),
                                        }}),
                                        .else_body = try self.b.dupeStmts(&.{.{
                                            .assign = .{
                                                .target = try self.b.index(try self.b.field(try self.b.ident("ctx"), "lines"), try self.b.ident("_b")),
                                                .value = try self.b.str(""),
                                            },
                                        }}),
                                    },
                                },
                            });
                            try inner.append(self.alloc, .{
                                .if_stmt = .{
                                    .cond = try self.b.unary(.not_op, try self.b.field(try self.b.ident("ctx"), "inline_row")),
                                    .then_body = try self.b.dupeStmts(&.{.{
                                        .for_num = .{
                                            .var_name = "_",
                                            .start = try self.b.num("1"),
                                            .stop = try self.b.binary(.or_op, try self.b.call(try self.b.ident("tonumber"), &.{try self.buildAttrValue(gap_attr.?)}), try self.b.num("0")),
                                            .body = blank_body,
                                        },
                                    }}),
                                },
                            });
                        }
                        try self.buildNode(inner, child, style, local_defs);
                    }
                }

                if (stroke_attr != null) {
                    try inner.append(self.alloc, .{
                        .if_stmt = .{
                            .cond = try self.b.ident("_bx"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .expr_call = try self.b.call(try self.b.ident("_close_box"), &.{ try self.b.ident("ctx"), try self.b.ident("_bi") }),
                            }}),
                        },
                    });
                } else if (pad_attr != null) {
                    try inner.append(self.alloc, .{
                        .assign = .{ .target = try self.b.field(try self.b.ident("ctx"), "indent"), .value = try self.b.ident("_bi") },
                    });
                }

                if (needs_scope) {
                    try target.append(self.alloc, .{ .do_block = block.items });
                }
            },
            else => {
                for (elem.children) |child| {
                    try self.buildNode(target, child, style, local_defs);
                }
            },
        }

        if (has_events) {
            var ev_fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
            for (elem.events) |ev| {
                const ev_fn = try self.b.funcExpr(
                    &.{ "event", "value" },
                    &.{
                        .{ .local_decl = .{ .name = "_res", .init = try self.buildExpr(ev.body) } },
                        .{ .return_stmt = try self.b.dupeExprs(&.{try self.b.ident("_res")}) },
                    },
                );
                try ev_fields.append(self.alloc, .{
                    .key = .{ .expr = try self.b.str(ev.event) },
                    .value = ev_fn,
                });
            }

            const ctx_hits = try self.b.field(try self.b.ident("ctx"), "hits");
            try target.append(self.alloc, .{
                .assign = .{
                    .target = try self.b.index(ctx_hits, try self.b.binary(.add, try self.b.unary(.len, ctx_hits), try self.b.num("1"))),
                    .value = try self.b.table(&.{
                        .{ .key = .{ .ident = "row_start" }, .value = try self.b.ident("_hs") },
                        .{
                            .key = .{ .ident = "row_end" },
                            .value = try self.b.call(
                                try self.b.field(try self.b.ident("math"), "max"),
                                &.{
                                    try self.b.ident("_hs"),
                                    try self.b.binary(.sub, try self.b.unary(.len, try self.b.field(try self.b.ident("ctx"), "lines")), try self.b.num("1")),
                                },
                            ),
                        },
                        .{ .key = .{ .ident = "key" }, .value = try self.b.field(try self.b.ident("ctx"), "current_key") },
                        .{ .key = .{ .ident = "events" }, .value = try self.b.table(ev_fields.items) },
                    }),
                },
            });
            try out.append(self.alloc, .{ .do_block = scoped.items });
        }
    }

    fn buildSvgNode(
        self: *NvimEmitter,
        out: *std.ArrayListUnmanaged(ast.Stmt),
        node: ir.Node,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
        use_depth: u8,
    ) std.mem.Allocator.Error!void {
        switch (node) {
            .element => |elem| try self.buildSvgElement(out, elem, inherited, local_defs, use_depth),
            .repeat => |rep| {
                const loop_var = try self.fmtName("loop_{d}", .{rep.depth});
                const key_var = try self.fmtName("key_{d}", .{rep.depth});
                var block: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                try block.append(self.alloc, .{
                    .local_decl = .{ .name = "_seen", .init = try self.b.table(&.{}) },
                });

                var loop_body: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                try loop_body.append(self.alloc, .{
                    .local_decl = .{
                        .name = key_var,
                        .init = try self.b.call(
                            try self.b.ident("tostring"),
                            &.{try self.b.binary(.or_op, try self.buildExpr(rep.key), try self.b.str(""))},
                        ),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .if_stmt = .{
                        .cond = try self.b.binary(
                            .or_op,
                            try self.b.binary(.eq, try self.b.ident(key_var), try self.b.str("")),
                            try self.b.index(try self.b.ident("_seen"), try self.b.ident(key_var)),
                        ),
                        .then_body = try self.b.dupeStmts(&.{.{
                            .expr_call = try self.b.call(
                                try self.b.ident("error"),
                                &.{
                                    try self.b.binary(.concat, try self.b.str("invalid or duplicate key: "), try self.b.ident(key_var)),
                                    try self.b.num("0"),
                                },
                            ),
                        }}),
                    },
                });
                try loop_body.append(self.alloc, .{
                    .assign = .{
                        .target = try self.b.index(try self.b.ident("_seen"), try self.b.ident(key_var)),
                        .value = try self.b.boolLit(true),
                    },
                });
                for (rep.body) |child| {
                    try self.buildSvgNode(&loop_body, child, inherited, local_defs, use_depth);
                }

                try block.append(self.alloc, .{
                    .for_ipairs = .{
                        .index = "_",
                        .value = loop_var,
                        .iterable = try self.b.binary(.or_op, try self.buildExpr(rep.iterable), try self.b.table(&.{})),
                        .body = loop_body.items,
                    },
                });
                try out.append(self.alloc, .{ .do_block = block.items });
            },
            .conditional => |cond| {
                var then_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                for (cond.then_body) |child| {
                    try self.buildSvgNode(&then_stmts, child, inherited, local_defs, use_depth);
                }
                var else_stmts: std.ArrayListUnmanaged(ast.Stmt) = .empty;
                for (cond.else_body) |child| {
                    try self.buildSvgNode(&else_stmts, child, inherited, local_defs, use_depth);
                }
                try out.append(self.alloc, .{
                    .if_stmt = .{
                        .cond = try self.buildExpr(cond.condition),
                        .then_body = then_stmts.items,
                        .else_body = else_stmts.items,
                    },
                });
            },
            .text_literal, .text_expr => {},
        }
    }

    fn buildSvgElement(
        self: *NvimEmitter,
        out: *std.ArrayListUnmanaged(ast.Stmt),
        elem: ir.ElementNode,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
        use_depth: u8,
    ) std.mem.Allocator.Error!void {
        if (elem.kind == .defs or elem.kind == .clip_path) return;
        if (elem.kind == .use_ref) {
            if (use_depth >= max_use_depth) return;
            if (try self.expandUse(elem, local_defs)) |expanded| {
                try self.buildSvgElement(out, expanded, inherited, local_defs, use_depth + 1);
            }
            return;
        }

        const style = self.resolveStyle(elem, inherited, local_defs);
        const clip_rect = self.resolveClipRect(elem, local_defs);
        if (clip_rect) |clip| {
            try out.append(self.alloc, .{
                .expr_call = try self.b.call(
                    try self.b.ident("_svg_clip_start"),
                    &.{
                        try self.b.ident("_svg"),
                        try self.buildOptAttrValue(findAttr(clip.attrs, "x")),
                        try self.buildOptAttrValue(findAttr(clip.attrs, "y")),
                        try self.buildOptAttrValue(findAttr(clip.attrs, "width")),
                        try self.buildOptAttrValue(findAttr(clip.attrs, "height")),
                    },
                ),
            });
        }

        switch (elem.kind) {
            .rect => {
                try out.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_svg_rect"),
                        &.{
                            try self.b.ident("_svg"),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "x", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "y", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "width", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "height", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "rx", local_defs)),
                            try self.buildOptAttrValue(style.fill),
                            try self.buildOptAttrValue(style.stroke),
                            try self.buildOptAttrValue(style.stroke_width),
                            try self.buildOptAttrValue(style.opacity),
                        },
                    ),
                });
            },
            .circle => {
                try out.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_svg_circle"),
                        &.{
                            try self.b.ident("_svg"),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "cx", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "cy", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "r", local_defs)),
                            try self.buildOptAttrValue(style.fill),
                            try self.buildOptAttrValue(style.opacity),
                        },
                    ),
                });
            },
            .line => {
                try out.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_svg_line"),
                        &.{
                            try self.b.ident("_svg"),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "x1", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "y1", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "x2", local_defs)),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "y2", local_defs)),
                            try self.buildOptAttrValue(style.stroke),
                            try self.buildOptAttrValue(style.fill),
                            try self.buildOptAttrValue(style.stroke_width),
                            try self.buildOptAttrValue(style.opacity),
                        },
                    ),
                });
            },
            .path => {
                try out.append(self.alloc, .{
                    .expr_call = try self.b.call(
                        try self.b.ident("_svg_path"),
                        &.{
                            try self.b.ident("_svg"),
                            try self.buildOptAttrValue(self.resolveAttr(elem, "d", local_defs)),
                            try self.buildOptAttrValue(style.stroke),
                            try self.buildOptAttrValue(style.fill),
                            try self.buildOptAttrValue(style.stroke_width),
                            try self.buildOptAttrValue(style.opacity),
                        },
                    ),
                });
            },
            else => {},
        }

        for (elem.children) |child| {
            try self.buildSvgNode(out, child, style, local_defs, use_depth);
        }

        if (clip_rect != null) {
            try out.append(self.alloc, .{
                .expr_call = try self.b.call(
                    try self.b.ident("_svg_clip_end"),
                    &.{try self.b.ident("_svg")},
                ),
            });
        }
    }

    fn isZeroGapAttr(opt: ?ir.AttrValue) bool {
        const val = opt orelse return false;
        return switch (val) {
            .string => |s| std.mem.eql(u8, s, "0"),
            .expr => |ex| ex.kind == .number and std.mem.eql(u8, ex.kind.number, "0"),
            .bare_true => false,
        };
    }

    fn buildOptAttrValue(self: *NvimEmitter, opt: ?ir.AttrValue) !*const ast.Expr {
        if (opt) |v| return self.buildAttrValue(v);
        return self.b.nil();
    }

    fn buildBoldCheck(self: *NvimEmitter, opt: ?ir.AttrValue) !*const ast.Expr {
        if (opt) |v| {
            if (v == .string) return self.b.boolLit(std.mem.eql(u8, v.string, "bold"));
            return self.b.binary(.eq, try self.buildAttrValue(v), try self.b.str("bold"));
        }
        return self.b.boolLit(false);
    }

    fn buildAttrValue(self: *NvimEmitter, value: ir.AttrValue) !*const ast.Expr {
        return switch (value) {
            .string => |s| self.b.str(s),
            .expr => |ex| self.buildExpr(ex),
            .bare_true => self.b.boolLit(true),
        };
    }

    fn buildExpr(self: *NvimEmitter, expr_node: *const ir.Expr) std.mem.Allocator.Error!*const ast.Expr {
        return switch (expr_node.kind) {
            .string => |s| self.b.str(s),
            .number => |n| self.b.num(n),
            .boolean => |bv| self.b.boolLit(bv),
            .none => self.b.nil(),
            .param_ref => |p| self.b.field(try self.b.ident("props"), p.name),
            .state_ref => |s| self.b.field(try self.b.ident("st"), s.name),
            .derive_ref => |d| self.b.field(try self.b.ident("dv"), d.name),
            .loop_ref => |l| self.b.ident(try self.fmtName("loop_{d}", .{l.depth})),
            .host_ref => |name| {
                if (std.mem.eql(u8, name, "value") or std.mem.eql(u8, name, "event")) {
                    return self.b.ident(name);
                }
                if (std.mem.eql(u8, name, "theme") or std.mem.eql(u8, name, "capability")) {
                    return self.b.field(try self.b.ident("host"), name);
                }
                if (pure_builtins.has(name)) {
                    if (std.mem.eql(u8, name, "repeat")) {
                        return self.b.index(try self.b.ident("_B"), try self.b.str("repeat"));
                    }
                    return self.b.field(try self.b.ident("_B"), name);
                }
                return self.b.call(try self.b.field(try self.b.ident("host"), "dispatch"), &.{try self.b.ident(name)});
            },
            .port_source => |ps| self.b.methodCall(
                try self.b.field(try self.b.ident("props"), ps.param),
                "read",
                &.{try self.b.str(ps.source)},
            ),
            .port_intent_call => |pi| blk: {
                var arg_fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (pi.args) |arg| {
                    try arg_fields.append(self.alloc, .{ .value = try self.buildExpr(arg) });
                }
                break :blk self.b.methodCall(
                    try self.b.field(try self.b.ident("props"), pi.param),
                    "emit",
                    &.{ try self.b.str(pi.intent), try self.b.table(arg_fields.items) },
                );
            },
            .member => |m| self.b.field(try self.buildExpr(m.object), m.field),
            .index => |ix| self.b.index(try self.buildExpr(ix.object), try self.buildExpr(ix.key)),
            .unary => |u| self.b.unary(
                switch (u.op) {
                    .not => .not_op,
                    .negate => .negate,
                },
                try self.buildExpr(u.operand),
            ),
            .binary => |b| self.b.binary(
                switch (b.op) {
                    .add => .add,
                    .sub => .sub,
                    .mul => .mul,
                    .div => .div,
                    .eq => .eq,
                    .neq => .neq,
                    .lt => .lt,
                    .lte => .lte,
                    .gt => .gt,
                    .gte => .gte,
                    .@"and" => .and_op,
                    .@"or" => .or_op,
                },
                try self.buildExpr(b.left),
                try self.buildExpr(b.right),
            ),
            .conditional => |c| self.b.call(
                try self.b.funcExpr(&.{}, &.{.{
                    .if_stmt = .{
                        .cond = try self.buildExpr(c.condition),
                        .then_body = try self.b.dupeStmts(&.{.{
                            .return_stmt = try self.b.dupeExprs(&.{try self.buildExpr(c.then_expr)}),
                        }}),
                        .else_body = try self.b.dupeStmts(&.{.{
                            .return_stmt = try self.b.dupeExprs(&.{try self.buildExpr(c.else_expr)}),
                        }}),
                    },
                }}),
                &.{},
            ),
            .call => |c| blk: {
                var args: std.ArrayListUnmanaged(*const ast.Expr) = .empty;
                for (c.args) |arg| {
                    try args.append(self.alloc, try self.buildExpr(arg));
                }
                const callee = if (c.callee.kind == .host_ref and pure_builtins.has(c.callee.kind.host_ref))
                    if (std.mem.eql(u8, c.callee.kind.host_ref, "repeat"))
                        try self.b.index(try self.b.ident("_B"), try self.b.str("repeat"))
                    else
                        try self.b.field(try self.b.ident("_B"), c.callee.kind.host_ref)
                else
                    try self.buildExpr(c.callee);
                break :blk self.b.call(callee, args.items);
            },
            .assign_state => |a| self.b.call(
                try self.b.funcExpr(&.{}, &.{
                    .{
                        .assign = .{
                            .target = try self.b.field(try self.b.ident("st"), a.name),
                            .value = try self.buildExpr(a.value),
                        },
                    },
                    .{
                        .if_stmt = .{
                            .cond = try self.b.field(try self.b.ident("ctx"), "on_change"),
                            .then_body = try self.b.dupeStmts(&.{.{
                                .expr_call = try self.b.call(try self.b.field(try self.b.ident("ctx"), "on_change"), &.{}),
                            }}),
                        },
                    },
                }),
                &.{},
            ),
            .array => |items| blk: {
                var fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (items) |item| {
                    try fields.append(self.alloc, .{ .value = try self.buildExpr(item) });
                }
                break :blk self.b.table(fields.items);
            },
            .record => |fields_in| blk: {
                var fields: std.ArrayListUnmanaged(ast.TableField) = .empty;
                for (fields_in) |f| {
                    try fields.append(self.alloc, .{
                        .key = .{ .ident = f.name },
                        .value = try self.buildExpr(f.value),
                    });
                }
                break :blk self.b.table(fields.items);
            },
        };
    }
};

const helper_default_theme =
    \\local _DEFAULT_THEME = {
    \\  accent = '#7aa2f7',
    \\  error = '#f7768e',
    \\  success = '#9ece6a',
    \\  warn = '#e0af68',
    \\  muted = '#565f89',
    \\  border = '#3b4261',
    \\  added = '#9ece6a',
    \\  normal = '#c0caf5',
    \\}
;

const helper_ensure_hl =
    \\local _HL_CACHE = {}
    \\local function _ensure_hl(fill, bold)
    \\  if type(fill) ~= 'string' or fill == '' then return nil end
    \\  if fill:sub(1, 1) ~= '#' then return fill end
    \\  local key = fill .. (bold and '_b' or '')
    \\  local group = _HL_CACHE[key]
    \\  if group then return group end
    \\  group = 'PactDirect_' .. fill:gsub('[^%w]', '') .. (bold and '_B' or '')
    \\  vim.api.nvim_set_hl(0, group, { fg = fill, bold = bold == true })
    \\  _HL_CACHE[key] = group
    \\  return group
    \\end
;

const helper_sanitize =
    \\local function _sanitize(raw)
    \\  if raw == nil then return '' end
    \\  return (tostring(raw):gsub('[\r\n]+', ' '))
    \\end
;

const helper_display_width =
    \\local function _display_width(s)
    \\  if vim and vim.fn and vim.fn.strdisplaywidth then return vim.fn.strdisplaywidth(s) end
    \\  return #s
    \\end
;

const helper_ensure_line =
    \\local function _ensure_line(ctx, row)
    \\  if ctx.lines[row] ~= nil then return end
    \\  local prefix = ''
    \\  for _, f in ipairs(ctx.frames) do
    \\    local p = string.rep(' ', f.outer_indent)
    \\    local v = '│'
    \\    local c0 = #prefix + #p
    \\    prefix = prefix .. p .. v .. string.rep(' ', f.inner_pad)
    \\    if f.stroke then
    \\      ctx.highlights[#ctx.highlights + 1] = { row = row - 1, col_start = c0, col_end = c0 + #v, fill = f.stroke, bold = false }
    \\    end
    \\  end
    \\  if ctx.indent > 0 then prefix = prefix .. string.rep(' ', ctx.indent) end
    \\  ctx.lines[row] = prefix
    \\end
;

const helper_append =
    \\local function _append(ctx, text, fill, bold)
    \\  local clean = _sanitize(text)
    \\  local row = ctx.inline_row or (#ctx.lines + 1)
    \\  _ensure_line(ctx, row)
    \\  if clean == '' then return row end
    \\  local line = ctx.lines[row]
    \\  local c0 = #line
    \\  line = line .. clean
    \\  ctx.lines[row] = line
    \\  if fill or bold then
    \\    ctx.highlights[#ctx.highlights + 1] = {
    \\      row = row - 1,
    \\      col_start = c0,
    \\      col_end = #line,
    \\      fill = fill,
    \\      bold = bold == true,
    \\    }
    \\  end
    \\  return row
    \\end
;

const helper_box =
    \\local function _open_box(ctx, stroke, rx, padding)
    \\  local top = #ctx.lines + 1
    \\  ctx.lines[top] = ''
    \\  local prev_indent = ctx.indent
    \\  ctx.frames[#ctx.frames + 1] = {
    \\    outer_indent = prev_indent,
    \\    inner_pad = math.max(1, tonumber(padding) or 0),
    \\    stroke = stroke,
    \\    rounded = (tonumber(rx) or 0) > 0,
    \\    top_row = top,
    \\  }
    \\  ctx.indent = 0
    \\  return prev_indent
    \\end
    \\
    \\local function _close_box(ctx, prev_indent)
    \\  ctx.indent = prev_indent
    \\  local frame = table.remove(ctx.frames)
    \\  local inner_end = #ctx.lines
    \\  local outer_prefix = ''
    \\  for _, outer in ipairs(ctx.frames) do
    \\    outer_prefix = outer_prefix .. string.rep(' ', outer.outer_indent) .. '│' .. string.rep(' ', outer.inner_pad)
    \\  end
    \\  outer_prefix = outer_prefix .. string.rep(' ', frame.outer_indent)
    \\  local prefix_cells = _display_width(outer_prefix)
    \\  local max_cells = math.max(24, (ctx.width or 48) - prefix_cells - 2)
    \\  local widest = 0
    \\  for r = frame.top_row + 1, inner_end do
    \\    local cells = _display_width(ctx.lines[r]) - prefix_cells
    \\    if cells > widest then widest = cells end
    \\  end
    \\  local box_cells = math.max(widest + frame.inner_pad + 1, math.min(max_cells, math.max(widest + 2, 32)))
    \\  local inner_cells = math.max(4, box_cells - 2)
    \\  local bar = string.rep('─', inner_cells)
    \\  local top_border = outer_prefix .. (frame.rounded and '╭' or '┌') .. bar .. (frame.rounded and '╮' or '┐')
    \\  ctx.lines[frame.top_row] = top_border
    \\  ctx.highlights[#ctx.highlights + 1] = { row = frame.top_row - 1, col_start = #outer_prefix, col_end = #top_border, fill = frame.stroke, bold = false }
    \\  for r = frame.top_row + 1, inner_end do
    \\    local line = ctx.lines[r]
    \\    local used = _display_width(line) - prefix_cells
    \\    local padded = line .. string.rep(' ', math.max(1, box_cells - 1 - used))
    \\    local c0 = #padded
    \\    padded = padded .. '│'
    \\    ctx.lines[r] = padded
    \\    ctx.highlights[#ctx.highlights + 1] = { row = r - 1, col_start = c0, col_end = #padded, fill = frame.stroke, bold = false }
    \\  end
    \\  local bot = #ctx.lines + 1
    \\  local bot_border = outer_prefix .. (frame.rounded and '╰' or '└') .. bar .. (frame.rounded and '╯' or '┘')
    \\  ctx.lines[bot] = bot_border
    \\  ctx.highlights[#ctx.highlights + 1] = { row = bot - 1, col_start = #outer_prefix, col_end = #bot_border, fill = frame.stroke, bold = false }
    \\end
;

const helper_build_chunks =
    \\local function _build_chunks(lines, highlights)
    \\  local by_row = {}
    \\  for _, h in ipairs(highlights) do
    \\    local k = h.row + 1
    \\    by_row[k] = by_row[k] or {}
    \\    by_row[k][#by_row[k] + 1] = h
    \\  end
    \\  local rows = {}
    \\  for r, line in ipairs(lines) do
    \\    local spans = by_row[r] or {}
    \\    table.sort(spans, function(a, b)
    \\      if a.col_start ~= b.col_start then return a.col_start < b.col_start end
    \\      return a.col_end < b.col_end
    \\    end)
    \\    local chunks, cursor = {}, 0
    \\    for _, sp in ipairs(spans) do
    \\      if sp.col_start > cursor then chunks[#chunks + 1] = { line:sub(cursor + 1, sp.col_start) } end
    \\      if sp.col_end > sp.col_start and sp.col_start >= cursor then
    \\        chunks[#chunks + 1] = { line:sub(sp.col_start + 1, sp.col_end), sp.fill }
    \\        cursor = sp.col_end
    \\      end
    \\    end
    \\    if cursor < #line then chunks[#chunks + 1] = { line:sub(cursor + 1) } end
    \\    if #chunks == 0 then chunks[1] = { '' } end
    \\    rows[r] = chunks
    \\  end
    \\  return rows
    \\end
;

const helper_dispatch =
    \\local function _dispatch(hits, event_name, row, payload)
    \\  for i = #hits, 1, -1 do
    \\    local hit = hits[i]
    \\    if row >= hit.row_start and row <= hit.row_end and hit.events[event_name] then
    \\      hit.events[event_name](event_name, payload)
    \\      return true
    \\    end
    \\  end
    \\  return false
    \\end
;

const helper_window =
    \\local _WIN_OPT_KEYS = {
    \\  wrap = true,
    \\  cursorline = true,
    \\  linebreak = true,
    \\  conceallevel = true,
    \\  concealcursor = true,
    \\  winhl = true,
    \\  number = true,
    \\  relativenumber = true,
    \\  signcolumn = true,
    \\}
    \\
    \\local function _merge_win_spec(base, override)
    \\  if not base and not override then return nil end
    \\  local out = {}
    \\  if base then
    \\    for k, v in pairs(base) do out[k] = v end
    \\  end
    \\  if override then
    \\    for k, v in pairs(override) do
    \\      if k == 'win_options' and type(out.win_options) == 'table' and type(v) == 'table' then
    \\        local merged = {}
    \\        for ok, ov in pairs(out.win_options) do merged[ok] = ov end
    \\        for ok, ov in pairs(v) do merged[ok] = ov end
    \\        out.win_options = merged
    \\      else
    \\        out[k] = v
    \\      end
    \\    end
    \\  end
    \\  return out
    \\end
    \\
    \\local function _resolve_dim(v, total)
    \\  if type(v) == 'number' then return v end
    \\  if type(v) == 'string' then
    \\    local pct = v:match('^(%d+)vw$') or v:match('^(%d+)vh$')
    \\    if pct then return math.floor(total * tonumber(pct) / 100) end
    \\    return tonumber(v)
    \\  end
    \\  return nil
    \\end
    \\
    \\local function _build_win_cfg(spec, line_count)
    \\  local cols = vim.o.columns
    \\  local rows = vim.o.lines
    \\  local width = _resolve_dim(spec.width, cols) or math.floor(cols * 0.7)
    \\  local height = _resolve_dim(spec.height, rows) or math.min(math.max(line_count, 1), math.floor(rows * 0.7))
    \\  if spec.max_height then height = math.min(height, spec.max_height) end
    \\  local cfg = {
    \\    relative = spec.relative or (spec.win and 'win' or 'editor'),
    \\    width = math.max(10, width),
    \\    height = math.max(1, height),
    \\    style = spec.style or 'minimal',
    \\    border = spec.border or 'rounded',
    \\    focusable = spec.focusable ~= false,
    \\  }
    \\  if spec.title then cfg.title = spec.title end
    \\  if spec.win then cfg.win = spec.win end
    \\  if spec.bufpos then cfg.bufpos = spec.bufpos end
    \\  if spec.anchor then cfg.anchor = spec.anchor end
    \\  if spec.zindex then cfg.zindex = spec.zindex end
    \\  if spec.row ~= nil then
    \\    cfg.row = spec.row
    \\  elseif not spec.bufpos then
    \\    cfg.row = math.floor((rows - cfg.height) / 2)
    \\  end
    \\  if spec.col ~= nil then
    \\    cfg.col = spec.col
    \\  elseif not spec.bufpos then
    \\    cfg.col = math.floor((cols - cfg.width) / 2)
    \\  end
    \\  return cfg
    \\end
    \\
    \\local function _apply_win_opts(win, spec)
    \\  if not (win and vim.api.nvim_win_is_valid(win) and spec) then return end
    \\  for k in pairs(_WIN_OPT_KEYS) do
    \\    if spec[k] ~= nil then pcall(vim.api.nvim_set_option_value, k, spec[k], { win = win }) end
    \\  end
    \\  if spec.win_options then
    \\    for k, v in pairs(spec.win_options) do
    \\      pcall(vim.api.nvim_set_option_value, k, v, { win = win })
    \\    end
    \\  end
    \\end
    \\
    \\local function _open_window(buf, spec, line_count)
    \\  if not spec then return nil end
    \\  local mode = spec.mode or 'popup'
    \\  if mode == 'split' then
    \\    local height = _resolve_dim(spec.height, vim.o.lines) or math.min(math.max(line_count, 1), spec.max_height or 15)
    \\    vim.cmd('botright ' .. tostring(math.max(1, height)) .. 'split')
    \\    local win = vim.api.nvim_get_current_win()
    \\    vim.api.nvim_win_set_buf(win, buf)
    \\    _apply_win_opts(win, spec)
    \\    return win
    \\  end
    \\  local cfg = _build_win_cfg(spec, line_count)
    \\  local enter = spec.enter ~= false and spec.focus ~= false and cfg.focusable
    \\  local win = vim.api.nvim_open_win(buf, enter, cfg)
    \\  _apply_win_opts(win, spec)
    \\  return win
    \\end
;

const helper_load_direct =
    \\local function _load_direct(path)
    \\  local loader = require('ui.pact.loader')
    \\  local mod, err = loader.load(path, { target = 'nvim' })
    \\  if not mod then error(err or ('failed to load pact module ' .. tostring(path)), 0) end
    \\  return mod
    \\end
;

const helper_bundle_runtime =
    \\local _BUNDLE_FACTORIES = {}
    \\local _BUNDLE_CACHE = {}
    \\local function _load_bundle(name)
    \\  local cached = _BUNDLE_CACHE[name]
    \\  if cached then return cached end
    \\  local factory = _BUNDLE_FACTORIES[name]
    \\  if not factory then error('pact bundle missing module: ' .. tostring(name), 0) end
    \\  local mod = factory()
    \\  _BUNDLE_CACHE[name] = mod
    \\  return mod
    \\end
;

const helper_marks =
    \\local function _clear_marks(buf, ns, ids)
    \\  if vim.api.nvim_buf_is_valid(buf) then
    \\    for _, id in ipairs(ids) do
    \\      pcall(vim.api.nvim_buf_del_extmark, buf, ns, id)
    \\    end
    \\  end
    \\  for i = #ids, 1, -1 do ids[i] = nil end
    \\end
    \\
    \\local function _set_mark(buf, ns, ids, row, col, spec)
    \\  local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, spec)
    \\  if ok and id then ids[#ids + 1] = id end
    \\end
;

const helper_virt_lines =
    \\local function _render_virt_lines(buf, ns, ids, chunks, anchor_row, above)
    \\  local vlines = {}
    \\  for _, row_chunks in ipairs(chunks or {}) do
    \\    local row_out = {}
    \\    for _, chunk in ipairs(row_chunks) do
    \\      local grp = _ensure_hl(chunk[2], false)
    \\      if grp then
    \\        row_out[#row_out + 1] = { chunk[1], grp }
    \\      else
    \\        row_out[#row_out + 1] = { chunk[1] }
    \\      end
    \\    end
    \\    vlines[#vlines + 1] = row_out
    \\  end
    \\  _set_mark(buf, ns, ids, anchor_row, 0, {
    \\    virt_lines = vlines,
    \\    virt_lines_above = above == true,
    \\  })
    \\end
;

const helper_svg_core =
    \\local function _svg_parse_color(value)
    \\  if type(value) == 'table' and #value == 3 then return value end
    \\  if type(value) == 'number' then
    \\    return {
    \\      math.floor(value / 65536) % 256,
    \\      math.floor(value / 256) % 256,
    \\      value % 256,
    \\    }
    \\  end
    \\  if type(value) ~= 'string' then return nil end
    \\  local r, g, b = value:match('^#(%x%x)(%x%x)(%x%x)$')
    \\  if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end
    \\  local sr, sg, sb = value:match('^#(%x)(%x)(%x)$')
    \\  if sr then return { tonumber(sr .. sr, 16), tonumber(sg .. sg, 16), tonumber(sb .. sb, 16) } end
    \\  return nil
    \\end
    \\
    \\local function _svg_parse_view_box(raw, width_px, height_px)
    \\  if type(raw) == 'string' then
    \\    local x, y, w, h = raw:match('^%s*([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s*$')
    \\    if x and y and w and h then
    \\      local nw, nh = tonumber(w), tonumber(h)
    \\      if nw and nh and nw > 0 and nh > 0 then return { x = tonumber(x), y = tonumber(y), w = nw, h = nh } end
    \\    end
    \\  end
    \\  return { x = 0, y = 0, w = math.max(1, width_px), h = math.max(1, height_px) }
    \\end
    \\
    \\local function _svg_begin(ctx, width, height, view_box, fallback)
    \\  local width_cells = math.max(1, tonumber(width) or 2)
    \\  local height_cells = math.max(1, tonumber(height) or 1)
    \\  local width_px = width_cells * 16
    \\  local height_px = height_cells * 32
    \\  local vb = _svg_parse_view_box(view_box, width_px, height_px)
    \\  local tr = { ox = vb.x, oy = vb.y, sx = width_px / vb.w, sy = height_px / vb.h }
    \\  local row = ctx.inline_row or (#ctx.lines + 1)
    \\  _ensure_line(ctx, row)
    \\  local col = #(ctx.lines[row] or '')
    \\  local fb = fallback ~= nil and tostring(fallback) or string.rep(' ', width_cells)
    \\  local cmds = {}
    \\  ctx.surfaces[#ctx.surfaces + 1] = {
    \\    row = row - 1,
    \\    col = col,
    \\    width_cells = width_cells,
    \\    height_cells = height_cells,
    \\    width_px = width_px,
    \\    height_px = height_px,
    \\    view_box = vb,
    \\    commands = cmds,
    \\    fallback = fb,
    \\  }
    \\  return { cmds = cmds, tr = tr, row = row, width_cells = width_cells, fallback = fb }
    \\end
    \\
    \\local function _svg_end(ctx, svg, fill, bold)
    \\  local prev_inline = ctx.inline_row
    \\  ctx.inline_row = svg.row
    \\  if ctx.pixels then
    \\    _append(ctx, string.rep(' ', svg.width_cells), nil, false)
    \\  else
    \\    _append(ctx, svg.fallback, fill, bold)
    \\  end
    \\  ctx.inline_row = prev_inline
    \\end
;

const helper_svg_rect =
    \\local function _svg_rect(svg, x, y, w, h, rx, fill, stroke, stroke_width, opacity)
    \\  local fill_rgb = _svg_parse_color(fill)
    \\  local stroke_rgb = _svg_parse_color(stroke)
    \\  if not fill_rgb and not stroke_rgb then return end
    \\  local tr = svg.tr
    \\  local smin = math.min(tr.sx, tr.sy)
    \\  local px = ((tonumber(x) or 0) - tr.ox) * tr.sx
    \\  local py = ((tonumber(y) or 0) - tr.oy) * tr.sy
    \\  local pw = (tonumber(w) or 0) * tr.sx
    \\  local ph = (tonumber(h) or 0) * tr.sy
    \\  local rad = (tonumber(rx) or 0) * smin
    \\  local op = tonumber(opacity) or 1
    \\  local cmds = svg.cmds
    \\  if fill_rgb then
    \\    cmds[#cmds + 1] = { kind = 'rectangle', x = px, y = py, w = pw, h = ph, color = fill_rgb, opacity = op, radius = rad }
    \\  end
    \\  if stroke_rgb then
    \\    cmds[#cmds + 1] = {
    \\      kind = 'border',
    \\      x = px,
    \\      y = py,
    \\      w = pw,
    \\      h = ph,
    \\      width = math.max(1, (tonumber(stroke_width) or 1) * smin),
    \\      color = stroke_rgb,
    \\      opacity = op,
    \\      radius = rad,
    \\    }
    \\  end
    \\end
;

const helper_svg_circle =
    \\local function _svg_circle(svg, cx, cy, r, fill, opacity)
    \\  local fill_rgb = _svg_parse_color(fill)
    \\  if not fill_rgb then return end
    \\  local tr = svg.tr
    \\  local smin = math.min(tr.sx, tr.sy)
    \\  svg.cmds[#svg.cmds + 1] = {
    \\    kind = 'custom',
    \\    shape = 'circle',
    \\    cx = ((tonumber(cx) or 0) - tr.ox) * tr.sx,
    \\    cy = ((tonumber(cy) or 0) - tr.oy) * tr.sy,
    \\    r = (tonumber(r) or 1) * smin,
    \\    color = fill_rgb,
    \\    opacity = tonumber(opacity) or 1,
    \\    draw = function(bitmap, cmd) bitmap:disc(cmd.cx, cmd.cy, cmd.r, cmd.color, cmd.opacity) end,
    \\  }
    \\end
;

const helper_svg_line =
    \\local function _svg_line(svg, x1, y1, x2, y2, stroke, fill, stroke_width, opacity)
    \\  local color = _svg_parse_color(stroke) or _svg_parse_color(fill)
    \\  if not color then return end
    \\  local tr = svg.tr
    \\  local smin = math.min(tr.sx, tr.sy)
    \\  svg.cmds[#svg.cmds + 1] = {
    \\    kind = 'custom',
    \\    shape = 'line',
    \\    x1 = ((tonumber(x1) or 0) - tr.ox) * tr.sx,
    \\    y1 = ((tonumber(y1) or 0) - tr.oy) * tr.sy,
    \\    x2 = ((tonumber(x2) or 0) - tr.ox) * tr.sx,
    \\    y2 = ((tonumber(y2) or 0) - tr.oy) * tr.sy,
    \\    width = math.max(1, (tonumber(stroke_width) or 1) * smin),
    \\    color = color,
    \\    opacity = tonumber(opacity) or 1,
    \\    draw = function(bitmap, cmd) bitmap:line(cmd.x1, cmd.y1, cmd.x2, cmd.y2, cmd.width, cmd.color, cmd.opacity) end,
    \\  }
    \\end
;

const helper_svg_path =
    \\local function _svg_parse_path(d, tr)
    \\  local segments = {}
    \\  if type(d) ~= 'string' or d == '' then return segments end
    \\  local tokens = {}
    \\  local pos = 1
    \\  local total = #d
    \\  while pos <= total do
    \\    local _, ws_end = d:find('^[%s,]+', pos)
    \\    if ws_end then
    \\      pos = ws_end + 1
    \\    else
    \\      local s, e, cmd_tok = d:find('^([MmLlHhVvQqZz])', pos)
    \\      if s then
    \\        tokens[#tokens + 1] = cmd_tok
    \\        pos = e + 1
    \\      else
    \\        local ns, ne, num_tok = d:find('^([%-+]?%d+%.?%d*)', pos)
    \\        if ns then
    \\          tokens[#tokens + 1] = num_tok
    \\          pos = ne + 1
    \\        else
    \\          pos = pos + 1
    \\        end
    \\      end
    \\    end
    \\  end
    \\  local sx, sy, ox, oy = tr.sx, tr.sy, tr.ox, tr.oy
    \\  local cx, cy, start_x, start_y = 0, 0, 0, 0
    \\  local cmd = nil
    \\  local i = 1
    \\  while i <= #tokens do
    \\    local tok = tokens[i]
    \\    if tok:match('^[A-Za-z]$') then
    \\      cmd = tok
    \\      i = i + 1
    \\      if cmd == 'Z' or cmd == 'z' then
    \\        segments[#segments + 1] = { x1 = (cx - ox) * sx, y1 = (cy - oy) * sy, x2 = (start_x - ox) * sx, y2 = (start_y - oy) * sy }
    \\        cx, cy = start_x, start_y
    \\      end
    \\    elseif cmd == 'M' or cmd == 'm' then
    \\      local nx, ny = tonumber(tokens[i]), tonumber(tokens[i + 1])
    \\      if not nx or not ny then break end
    \\      if cmd == 'm' then cx, cy = cx + nx, cy + ny else cx, cy = nx, ny end
    \\      start_x, start_y = cx, cy
    \\      cmd = cmd == 'm' and 'l' or 'L'
    \\      i = i + 2
    \\    elseif cmd == 'L' or cmd == 'l' then
    \\      local nx, ny = tonumber(tokens[i]), tonumber(tokens[i + 1])
    \\      if not nx or not ny then break end
    \\      local tx = cmd == 'l' and (cx + nx) or nx
    \\      local ty = cmd == 'l' and (cy + ny) or ny
    \\      segments[#segments + 1] = { x1 = (cx - ox) * sx, y1 = (cy - oy) * sy, x2 = (tx - ox) * sx, y2 = (ty - oy) * sy }
    \\      cx, cy = tx, ty
    \\      i = i + 2
    \\    elseif cmd == 'H' or cmd == 'h' then
    \\      local nx = tonumber(tokens[i])
    \\      if not nx then break end
    \\      local tx = cmd == 'h' and (cx + nx) or nx
    \\      segments[#segments + 1] = { x1 = (cx - ox) * sx, y1 = (cy - oy) * sy, x2 = (tx - ox) * sx, y2 = (cy - oy) * sy }
    \\      cx = tx
    \\      i = i + 1
    \\    elseif cmd == 'V' or cmd == 'v' then
    \\      local ny = tonumber(tokens[i])
    \\      if not ny then break end
    \\      local ty = cmd == 'v' and (cy + ny) or ny
    \\      segments[#segments + 1] = { x1 = (cx - ox) * sx, y1 = (cy - oy) * sy, x2 = (cx - ox) * sx, y2 = (ty - oy) * sy }
    \\      cy = ty
    \\      i = i + 1
    \\    elseif cmd == 'Q' or cmd == 'q' then
    \\      local qx, qy = tonumber(tokens[i]), tonumber(tokens[i + 1])
    \\      local ex, ey = tonumber(tokens[i + 2]), tonumber(tokens[i + 3])
    \\      if not qx or not qy or not ex or not ey then break end
    \\      if cmd == 'q' then qx, qy, ex, ey = cx + qx, cy + qy, cx + ex, cy + ey end
    \\      local px, py = cx, cy
    \\      for step = 1, 8 do
    \\        local t = step / 8
    \\        local mt = 1 - t
    \\        local nx = mt * mt * cx + 2 * mt * t * qx + t * t * ex
    \\        local ny = mt * mt * cy + 2 * mt * t * qy + t * t * ey
    \\        segments[#segments + 1] = { x1 = (px - ox) * sx, y1 = (py - oy) * sy, x2 = (nx - ox) * sx, y2 = (ny - oy) * sy }
    \\        px, py = nx, ny
    \\      end
    \\      cx, cy = ex, ey
    \\      i = i + 4
    \\    else
    \\      i = i + 1
    \\    end
    \\  end
    \\  return segments
    \\end
    \\
    \\local function _svg_path(svg, d, stroke, fill, stroke_width, opacity)
    \\  local color = _svg_parse_color(stroke) or _svg_parse_color(fill)
    \\  if not color then return end
    \\  local segments = _svg_parse_path(d, svg.tr)
    \\  if #segments == 0 then return end
    \\  local smin = math.min(svg.tr.sx, svg.tr.sy)
    \\  svg.cmds[#svg.cmds + 1] = {
    \\    kind = 'custom',
    \\    shape = 'path',
    \\    segments = segments,
    \\    width = math.max(1, (tonumber(stroke_width) or 1) * smin),
    \\    color = color,
    \\    opacity = tonumber(opacity) or 1,
    \\    draw = function(bitmap, cmd)
    \\      for _, seg in ipairs(cmd.segments) do
    \\        bitmap:line(seg.x1, seg.y1, seg.x2, seg.y2, cmd.width, cmd.color, cmd.opacity)
    \\      end
    \\    end,
    \\  }
    \\end
;

const helper_svg_clip =
    \\local function _svg_clip_start(svg, x, y, w, h)
    \\  local tr = svg.tr
    \\  svg.cmds[#svg.cmds + 1] = {
    \\    kind = 'scissor_start',
    \\    x = ((tonumber(x) or 0) - tr.ox) * tr.sx,
    \\    y = ((tonumber(y) or 0) - tr.oy) * tr.sy,
    \\    w = (tonumber(w) or 0) * tr.sx,
    \\    h = (tonumber(h) or 0) * tr.sy,
    \\  }
    \\end
    \\
    \\local function _svg_clip_end(svg)
    \\  svg.cmds[#svg.cmds + 1] = { kind = 'scissor_end' }
    \\end
;

const helper_svg_raster =
    \\local function _release_svg_tiles(buf, ov_ns, handle)
    \\  for _, entry in ipairs(handle.tiles or {}) do
    \\    entry.tile:release()
    \\  end
    \\  handle.tiles = {}
    \\  handle.bitmaps = {}
    \\  if buf and ov_ns and handle.ov_mark_ids then
    \\    _clear_marks(buf, ov_ns, handle.ov_mark_ids)
    \\  end
    \\end
    \\
    \\local function _rasterize_svg(buf, ov_ns, handle, surfaces, use_tiles)
    \\  _release_svg_tiles(buf, ov_ns, handle)
    \\  if not surfaces or #surfaces == 0 then return end
    \\  local Bitmap = require('ui.pixel.Bitmap')
    \\  local Tile = require('ui.pixel.Tile')
    \\  local paint = require('ui.pixel.paint')
    \\  local bitmaps = {}
    \\  local tiles = {}
    \\  local can_tile = use_tiles and Tile.available()
    \\  for idx, surface in ipairs(surfaces) do
    \\    if surface.commands and #surface.commands > 0 then
    \\      if can_tile then
    \\        local tile = Tile.acquire(surface.width_cells, surface.height_cells)
    \\        local ok, err = pcall(function()
    \\          tile:paint(function(bitmap) paint.run(bitmap, surface.commands, 0, 0) end)
    \\        end)
    \\        if not ok then
    \\          tile:release()
    \\          for _, entry in ipairs(tiles) do entry.tile:release() end
    \\          error(tostring(err), 0)
    \\        end
    \\        tiles[#tiles + 1] = { surface = surface, tile = tile }
    \\        bitmaps[idx] = { surface = surface, bitmap = tile.bitmap }
    \\      else
    \\        local bitmap = Bitmap.new(surface.width_px, surface.height_px)
    \\        local ok, err = pcall(paint.run, bitmap, surface.commands, 0, 0)
    \\        if not ok then error(tostring(err), 0) end
    \\        bitmaps[idx] = { surface = surface, bitmap = bitmap }
    \\      end
    \\    end
    \\  end
    \\  if #tiles > 0 and vim.api.nvim_buf_is_valid(buf) then
    \\    for _, entry in ipairs(tiles) do
    \\      local s = entry.surface
    \\      for row_offset = 1, s.height_cells do
    \\        local target_row = s.row + row_offset - 1
    \\        _set_mark(buf, ov_ns, handle.ov_mark_ids, target_row, s.col, {
    \\          virt_text = entry.tile:chunks(row_offset, s.width_cells),
    \\          virt_text_pos = 'overlay',
    \\        })
    \\      end
    \\    end
    \\  end
    \\  handle.bitmaps = bitmaps
    \\  handle.tiles = tiles
    \\end
;

fn normalizeModuleKey(raw: []const u8) []const u8 {
    var s = raw;
    if (std.mem.startsWith(u8, s, "./")) s = s[2..];
    if (std.mem.endsWith(u8, s, ".pact")) s = s[0 .. s.len - ".pact".len];
    return s;
}

fn basenameWithoutPact(raw: []const u8) []const u8 {
    var base = std.fs.path.basename(raw);
    if (std.mem.endsWith(u8, base, ".pact")) base = base[0 .. base.len - ".pact".len];
    return base;
}

fn makeModFnName(
    alloc: std.mem.Allocator,
    name: []const u8,
    index: usize,
    used: *std.StringHashMapUnmanaged(void),
) ![]const u8 {
    var buf = std.Io.Writer.Allocating.init(alloc);
    try buf.writer.writeAll("_mod_");
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
        try buf.writer.writeByte(if (ok) c else '_');
    }
    const base = buf.written();
    if (!used.contains(base)) {
        try used.put(alloc, base, {});
        return base;
    }
    const dedup = try std.fmt.allocPrint(alloc, "{s}_{d}", .{ base, index });
    try used.put(alloc, dedup, {});
    return dedup;
}
