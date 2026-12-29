const std = @import("std");
const ir = @import("../ir.zig");
const types_mod = @import("../types.zig");

pub fn needsRuntime(mod: *const ir.Module) bool {
    if (mod.externs.len > 0 or mod.stores.len > 0 or mod.views.len > 0) return true;
    for (mod.functions) |*f| {
        if (stmtsUseEditor(f.body)) return true;
    }
    return false;
}

pub fn needsHost(mod: *const ir.Module) bool {
    for (mod.externs) |ext| {
        if (std.mem.eql(u8, ext.target, "vex_host")) return true;
    }
    return false;
}

fn stmtsUseEditor(stmts: []const ir.Stmt) bool {
    for (stmts) |s| {
        switch (s.kind) {
            .let_local => |ll| if (exprUsesEditor(ll.value)) return true,
            .let_pair => |lp| if (exprUsesEditor(lp.call)) return true,
            .set_local => |sl| if (exprUsesEditor(sl.value)) return true,
            .set_upval => |su| if (exprUsesEditor(su.value)) return true,
            .set_field => |sf| if (exprUsesEditor(sf.object) or exprUsesEditor(sf.value)) return true,
            .set_list_idx => |sli| if (exprUsesEditor(sli.list) or exprUsesEditor(sli.index) or exprUsesEditor(sli.value)) return true,
            .set_map_idx => |smi| if (exprUsesEditor(smi.map) or exprUsesEditor(smi.key) or exprUsesEditor(smi.value)) return true,
            .list_push => |lp| if (exprUsesEditor(lp.list) or exprUsesEditor(lp.value)) return true,
            .store_set => |ss| if (exprUsesEditor(ss.value)) return true,
            .view_state_set => |vs| if (exprUsesEditor(vs.state_obj) or exprUsesEditor(vs.value)) return true,
            .expr_stmt => |e| if (exprUsesEditor(e)) return true,
            .return_one => |e| if (exprUsesEditor(e)) return true,
            .return_pair => |rp| if (exprUsesEditor(rp.first) or exprUsesEditor(rp.second)) return true,
            .if_stmt => |ifs| if (exprUsesEditor(ifs.cond) or stmtsUseEditor(ifs.then_stmts) or stmtsUseEditor(ifs.else_stmts)) return true,
            .while_stmt => |ws| if (exprUsesEditor(ws.cond) or stmtsUseEditor(ws.body)) return true,
            .for_range => |fr| if (exprUsesEditor(fr.start) or exprUsesEditor(fr.end_val) or stmtsUseEditor(fr.body)) return true,
            .for_list => |fl| if (exprUsesEditor(fl.list) or stmtsUseEditor(fl.body)) return true,
            .for_map => |fm| if (exprUsesEditor(fm.map) or stmtsUseEditor(fm.body)) return true,
            .block => |b| if (stmtsUseEditor(b.stmts)) return true,
            .return_void, .break_stmt, .continue_stmt => {},
        }
    }
    return false;
}

fn exprUsesEditor(e: *const ir.Expr) bool {
    return switch (e.kind) {
        .editor_read, .editor_action => true,
        .view_call => |vc| blk: {
            for (vc.props) |p| if (exprUsesEditor(p.value)) break :blk true;
            break :blk false;
        },
        .unary => |u| exprUsesEditor(u.operand),
        .binary => |b| exprUsesEditor(b.lhs) or exprUsesEditor(b.rhs),
        .struct_eq => |se| exprUsesEditor(se.lhs) or exprUsesEditor(se.rhs),
        .enum_eq => |ee| exprUsesEditor(ee.lhs) or exprUsesEditor(ee.rhs),
        .coalesce => |c| exprUsesEditor(c.lhs) or exprUsesEditor(c.rhs),
        .try_expr => |te| exprUsesEditor(te.call) or stmtsUseEditor(te.defers),
        .call => |c| blk: {
            if (exprUsesEditor(c.callee)) break :blk true;
            for (c.args) |a| if (exprUsesEditor(a)) break :blk true;
            break :blk false;
        },
        .extern_call => |ec| blk: {
            for (ec.args) |a| if (exprUsesEditor(a)) break :blk true;
            break :blk false;
        },
        .store_action_call => |sc| blk: {
            for (sc.args) |a| if (exprUsesEditor(a)) break :blk true;
            break :blk false;
        },
        .builtin_call => |bc| blk: {
            for (bc.args) |a| if (exprUsesEditor(a)) break :blk true;
            break :blk false;
        },
        .field_get => |fg| exprUsesEditor(fg.object),
        .list_get_checked => |lg| exprUsesEditor(lg.list) or exprUsesEditor(lg.index),
        .list_get_opt => |lg| exprUsesEditor(lg.list) or exprUsesEditor(lg.index),
        .list_len => |l| exprUsesEditor(l),
        .map_get => |mg| exprUsesEditor(mg.map) or exprUsesEditor(mg.key),
        .list_lit => |items| blk: {
            for (items) |it| if (exprUsesEditor(it)) break :blk true;
            break :blk false;
        },
        .map_lit => |ml| blk: {
            for (ml.keys) |k| if (exprUsesEditor(k)) break :blk true;
            for (ml.vals) |v| if (exprUsesEditor(v)) break :blk true;
            break :blk false;
        },
        .struct_lit => |fields| blk: {
            for (fields) |f| if (exprUsesEditor(f.value)) break :blk true;
            break :blk false;
        },
        .tagged_variant => |tv| blk: {
            for (tv.fields) |f| if (exprUsesEditor(f.value)) break :blk true;
            break :blk false;
        },
        .tagged_is => |ti| exprUsesEditor(ti.value),
        .block_expr => |be| stmtsUseEditor(be.stmts) or exprUsesEditor(be.result),
        .if_expr => |ie| exprUsesEditor(ie.cond) or stmtsUseEditor(ie.then_stmts) or exprUsesEditor(ie.then_val) or stmtsUseEditor(ie.else_stmts) or exprUsesEditor(ie.else_val),
        .match_expr => |me| blk: {
            if (exprUsesEditor(me.scrutinee)) break :blk true;
            for (me.arms) |arm| {
                if (arm.cond) |c| if (exprUsesEditor(c)) break :blk true;
                if (stmtsUseEditor(arm.binds)) break :blk true;
                if (exprUsesEditor(arm.body)) break :blk true;
            }
            break :blk false;
        },
        .number, .string, .bool_lit, .none_lit, .local, .upval, .module_get, .store_get, .closure => false,
    };
}

/// Both emitters consume the same extern metadata. All nested values live in the caller's arena.
pub fn storeMetadata(a: std.mem.Allocator, store: ir.StoreInfo) !Metadata {
    var fields = Metadata.object();
    var reads = Metadata.object();
    var writes = Metadata.object();
    for (store.states) |st| try fields.put(a, st.name, .{ .mask = st.mask });
    for (store.derives) |d| try reads.put(a, d.name, .{ .mask = d.read_mask });
    for (store.actions) |action| {
        if (action.can_throw) try writes.put(a, action.name, .{ .mask = action.write_mask });
    }
    var result = Metadata.object();
    try result.put(a, "fields", fields);
    try result.put(a, "reads", reads);
    try result.put(a, "writes", writes);
    return result;
}

pub fn colorMetadata(a: std.mem.Allocator, colors: []const ir.Projection.Color) !Metadata {
    var result = Metadata.object();
    for (colors, 1..) |color, i| {
        var entry = Metadata.object();
        if (color.fill.len > 0) try entry.put(a, "fill", Metadata.text(color.fill));
        if (color.bold) try entry.put(a, "weight", Metadata.text("bold"));
        try result.set(a, i, entry);
    }
    return result;
}

pub fn viewMetadata(a: std.mem.Allocator, deps: []const ir.StoreDependency) !Metadata {
    var result = Metadata.object();
    for (deps, 1..) |dep, i| {
        var item = Metadata.object();
        try item.put(a, "name", Metadata.text(dep.name));
        try item.put(a, "mask", .{ .mask = dep.mask });
        try result.set(a, i, item);
    }
    return result;
}

pub const Metadata = union(enum) {
    mask: u32,
    string: []const u8,
    yes,
    table: std.ArrayListUnmanaged(Field),

    const Key = union(enum) { name: []const u8, index: usize };
    const Field = struct { key: Key, value: Metadata };

    fn text(s: []const u8) Metadata {
        return .{ .string = s };
    }

    fn object() Metadata {
        return .{ .table = .empty };
    }

    fn put(self: *Metadata, a: std.mem.Allocator, key: []const u8, value: Metadata) !void {
        try self.table.append(a, .{ .key = .{ .name = key }, .value = value });
    }

    fn set(self: *Metadata, a: std.mem.Allocator, index: usize, value: Metadata) !void {
        try self.table.append(a, .{ .key = .{ .index = index }, .value = value });
    }

    pub fn write(self: Metadata, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .yes => try w.writeAll("true"),
            .mask => |mask| try w.print("{d}", .{mask}),
            .string => |s| try writeQuoted(w, s),
            .table => |table| {
                try w.writeByte('{');
                for (table.items) |field| {
                    try w.writeByte('[');
                    switch (field.key) {
                        .name => |s| try writeQuoted(w, s),
                        .index => |i| try w.print("{d}", .{i}),
                    }
                    try w.writeAll("]=");
                    try field.value.write(w);
                    try w.writeByte(',');
                }
                try w.writeByte('}');
            },
        }
    }
};

fn schema(a: std.mem.Allocator, mod: *const ir.Module, tid: types_mod.TypeId) error{OutOfMemory}!Metadata {
    var value = Metadata.object();
    const text = Metadata.text;
    switch (mod.types[tid]) {
        .number => return text("number"),
        .bool_ty => return text("boolean"),
        .text => return text("string"),
        .void_ty => return text("void"),
        .error_ty => return text("error"),
        .opaque_ty => return text("opaque"),
        .never, .none_lit => return text("any"),
        .fn_ty => return text("function"),
        .optional => |inner| {
            try value.put(a, "kind", text("opt"));
            try value.put(a, "inner", try schema(a, mod, inner));
        },
        .list => |elem| {
            try value.put(a, "kind", text("list"));
            try value.put(a, "elem", try schema(a, mod, elem));
        },
        .map => |m| {
            try value.put(a, "kind", text("map"));
            try value.put(a, "key", try schema(a, mod, m.key));
            try value.put(a, "val", try schema(a, mod, m.val));
        },
        .struct_ty => |idx| {
            const def = mod.structs[idx];
            try value.put(a, "kind", text("struct"));
            try value.put(a, "name", text(def.name));
            var fields = Metadata.object();
            for (def.fields, 1..) |f, i| {
                var pair = Metadata.object();
                try pair.set(a, 1, text(f.name));
                try pair.set(a, 2, try schema(a, mod, f.ty));
                try fields.set(a, i, pair);
            }
            try value.put(a, "fields", fields);
        },
        .enum_ty => |idx| {
            const def = mod.enums[idx];
            if (def.backing != .text) return text("any");
            try value.put(a, "kind", text("enum_text"));
            try value.put(a, "name", text(def.name));
            var vals = Metadata.object();
            for (def.variants) |v| try vals.put(a, v.text_val.?, .yes);
            try value.put(a, "vals", vals);
        },
    }
    return value;
}

/// Build a C prototype string for LuaJIT `ffi.cdef` from an `extern "c"` declaration.
pub fn buildCdef(allocator: std.mem.Allocator, mod: *const ir.Module, ext: *const ir.ExternModule) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    for (ext.functions) |f| {
        const ret_c: []const u8 = if (f.ret_val_ty) |rt| cTypeOf(mod, rt) else "void";
        try w.print("{s} {s}(", .{ ret_c, f.symbol });
        for (f.param_types, 0..) |pt, i| {
            if (i > 0) try w.writeAll(", ");
            try w.writeAll(cTypeOf(mod, pt));
        }
        try w.writeAll(");\n");
    }
    return out.toOwnedSlice();
}

fn cTypeOf(mod: *const ir.Module, tid: types_mod.TypeId) []const u8 {
    return switch (mod.types[tid]) {
        .number => "double",
        .bool_ty => "bool",
        .text => "const char*",
        .void_ty => "void",
        .opaque_ty => "void*",
        .optional => |inner| cTypeOf(mod, inner),
        else => "void*",
    };
}

fn writeQuoted(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |ch| {
        switch (ch) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => try w.writeByte(ch),
        }
    }
    try w.writeByte('"');
}

/// Build the self-contained Lua host runtime helper chunk for a module.
/// Embedded ONLY when a module uses `extern`, `store`, or `editor.*`.
pub fn buildRuntimeLua(allocator: std.mem.Allocator, mod: *const ir.Module) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;

    try w.writeAll("local _ext_specs = ");
    try writeExterns(allocator, w, mod);
    try writeRuntime(w, mod.views.len > 0, needsHost(mod));
    try w.writeAll("return _RT\n");
    return out.toOwnedSlice();
}

/// Share executable code, while every module gets a fresh runtime and extern cache.
pub fn buildBundleFactory(allocator: std.mem.Allocator, entries: anytype) !?[]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    const w = &out.writer;
    var has_views = false;
    var has_host = false;
    var needed = false;
    try w.writeAll("local specs = {\n");
    for (entries) |entry| {
        if (!needsRuntime(entry.module)) continue;
        needed = true;
        has_views = has_views or entry.module.views.len > 0;
        has_host = has_host or needsHost(entry.module);
        try w.writeAll("[");
        try writeQuoted(w, entry.name);
        try w.writeAll("] = ");
        try writeExterns(allocator, w, entry.module);
        try w.writeAll(",\n");
    }
    if (!needed) return null;
    try w.writeAll("}\nreturn function(name)\nlocal _ext_specs = specs[name]\n");
    try writeRuntime(w, has_views, has_host);
    try w.writeAll("return { __rt = _RT }\nend\n");
    return try out.toOwnedSlice();
}

pub fn externMetadata(a: std.mem.Allocator, mod: *const ir.Module) !Metadata {
    const text = Metadata.text;
    var specs = Metadata.object();
    for (mod.externs) |ext| {
        var entry = Metadata.object();
        try entry.put(a, "kind", text(if (ext.kind == .lua) "lua" else "c"));
        try entry.put(a, "target", text(ext.target));
        if (ext.kind == .c_ffi) try entry.put(a, "cdef", text(try buildCdef(a, mod, &ext)));
        var functions = Metadata.object();
        for (ext.functions, 0..) |f, fi| {
            var desc = Metadata.object();
            try desc.put(a, "sym", text(f.symbol));
            try desc.put(a, "label", text(try std.fmt.allocPrint(a, "\"{s}\".{s}()", .{ ext.target, f.name })));
            try desc.put(a, "rk", text(@tagName(f.ret_kind)));
            if (f.ret_val_ty) |rt| try desc.put(a, "schema", try schema(a, mod, rt));
            try functions.set(a, fi, desc);
        }
        try entry.put(a, "fns", functions);
        try specs.set(a, ext.id, entry);
    }
    return specs;
}

fn writeExterns(allocator: std.mem.Allocator, w: *std.Io.Writer, mod: *const ir.Module) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const specs = try externMetadata(arena.allocator(), mod);
    try specs.write(w);
    try w.writeByte('\n');
}

pub const Helper = enum {
    core,
    views,
    host,

    /// The same bodies are used by the Lua oracle and the bytecode linker.
    pub fn source(self: Helper, alloc: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(alloc);
        errdefer out.deinit();
        const w = &out.writer;
        switch (self) {
            .core => {
                try w.writeAll("function(_ext_specs)\n");
                try writeCore(w);
            },
            .views => {
                try w.writeAll("function(_RT)\n");
                try writeViews(w);
            },
            .host => {
                try w.writeAll("function(_RT)\n");
                try writeHost(w);
            },
        }
        try w.writeAll("return _RT\nend");
        return out.toOwnedSlice();
    }
};

fn writeRuntime(w: *std.Io.Writer, has_views: bool, has_host: bool) !void {
    try writeCore(w);
    if (has_views) try writeViews(w);
    if (has_host) try writeHost(w);
}

fn writeCore(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\local _RT = {}
        \\local _ext_cache = {}
        \\local function _check_val(v, schema, path, label, loc)
        \\  if schema == "any" or schema == "void" or schema == nil then return end
        \\  if schema == "number" then
        \\    if type(v) ~= "number" then
        \\      error("extern " .. label .. ": expected Number for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\    end
        \\    return
        \\  elseif schema == "boolean" then
        \\    if type(v) ~= "boolean" then
        \\      error("extern " .. label .. ": expected Bool for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\    end
        \\    return
        \\  elseif schema == "string" then
        \\    if type(v) ~= "string" then
        \\      error("extern " .. label .. ": expected Text for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\    end
        \\    return
        \\  elseif schema == "opaque" then
        \\    if v == nil then
        \\      error("extern " .. label .. ": expected opaque handle for " .. path .. ", got nil (" .. loc .. ")")
        \\    end
        \\    return
        \\  elseif schema == "error" then
        \\    if type(v) ~= "table" or type(v.message) ~= "string" then
        \\      error("extern " .. label .. ": expected Error for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\    end
        \\    return
        \\  elseif type(schema) == "table" then
        \\    if schema.kind == "opt" then
        \\      if v == nil then return end
        \\      _check_val(v, schema.inner, path, label, loc)
        \\    elseif schema.kind == "list" then
        \\      if type(v) ~= "table" then
        \\        error("extern " .. label .. ": expected List for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\      end
        \\      for i = 1, #v do
        \\        _check_val(v[i], schema.elem, path .. "[" .. tostring(i - 1) .. "]", label, loc)
        \\      end
        \\    elseif schema.kind == "struct" then
        \\      if type(v) ~= "table" then
        \\        error("extern " .. label .. ": expected " .. schema.name .. " for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\      end
        \\      for i = 1, #schema.fields do
        \\        local f = schema.fields[i]
        \\        _check_val(v[f[1]], f[2], schema.name .. "." .. f[1], label, loc)
        \\      end
        \\    elseif schema.kind == "enum_text" then
        \\      if type(v) ~= "string" or not schema.vals[v] then
        \\        error("extern " .. label .. ": invalid " .. schema.name .. " value " .. tostring(v) .. " for " .. path .. " (" .. loc .. ")")
        \\      end
        \\    end
        \\  end
        \\end
        \\
        \\function _RT._nvim_bridge()
        \\  if _RT._nvim_mod ~= nil then return _RT._nvim_mod end
        \\  local set_opt = function(name, val) vim.opt[name] = val end
        \\  local set_o = function(name, val) vim.o[name] = val end
        \\  local set_g = function(name, val) vim.g[name] = val end
        \\  _RT._nvim_mod = {
        \\    set_opt_str = set_opt,
        \\    set_opt_bool = set_opt,
        \\    set_opt_num = set_opt,
        \\    set_opt_list = set_opt,
        \\    append_opt = function(name, val) vim.opt[name]:append(val) end,
        \\    set_o_str = set_o,
        \\    set_o_bool = set_o,
        \\    set_o_num = set_o,
        \\    set_g_str = set_g,
        \\    set_g_bool = set_g,
        \\    set_g_num = set_g,
        \\    cmd = function(s) vim.cmd(s) end,
        \\    jit_opt_start = function(a, b, c) if jit and jit.opt then jit.opt.start(a, b, c) end end,
        \\    sign_define = function(name, text, texthl) vim.fn.sign_define(name, { text = text, texthl = texthl }) end,
        \\    fail = function(msg) error(tostring(msg), 2) end,
        \\    lazy_mod = function(name) return require("core.lazy")(name) end,
        \\    augroup = function(name, clear) return vim.api.nvim_create_augroup(name, { clear = clear }) end,
        \\    autocmd_cmd = function(events, group, command)
        \\      vim.api.nvim_create_autocmd(events, { group = group, command = command })
        \\    end,
        \\    autocmd_fn = function(events, group, cb, pattern)
        \\      local opts = { group = group, callback = cb }
        \\      if pattern ~= nil then opts.pattern = pattern end
        \\      vim.api.nvim_create_autocmd(events, opts)
        \\    end,
        \\    hl_yank = function() vim.hl.hl_op() end,
        \\    try_lint = function() require("lint").try_lint() end,
        \\    start_live_reload = function() require("features.LiveReload")():register_events() end,
        \\    setup_shutdown = function() require("core.system.shutdown").setup() end,
        \\    setup_vex = function()
        \\      local vex = require("ui.vex")
        \\      vex.register_commands()
        \\      vex.activate_plugins()
        \\    end,
        \\    open_composer = function() require("agent_ui").compose() end,
        \\    buf_exists = function(buf) return require("core.editor.Buffer").exists(buf) end,
        \\    buf_is_loaded = function(buf) return require("core.editor.Buffer")(buf):is_loaded() end,
        \\    buf_is_listed = function(buf) return require("core.editor.Buffer")(buf):is_listed() end,
        \\    buf_get_option = function(buf, name) return require("core.editor.Buffer")(buf):get_option(name) or "" end,
        \\    buf_get_name = function(buf) return require("core.editor.Buffer")(buf):get_name() or "" end,
        \\    sync_buf_keymap = function(buf, mode, keys, cb, desc, active)
        \\      local Buffer = require("core.editor.Buffer")
        \\      local keymap = require("core.editor.keymap")
        \\      keymap.sync_buffer(Buffer(buf), mode, keys, cb, desc, active)
        \\    end,
        \\    str_trim = function(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end,
        \\    str_sub = function(s, i, j) return j ~= nil and string.sub(s, i, j) or string.sub(s, i) end,
        \\    str_find_plain = function(s, pat, init)
        \\      local idx = string.find(s, pat, init or 1, true)
        \\      return idx
        \\    end,
        \\    str_match = function(s, pat) return string.match(s, pat) end,
        \\    is_string = function(v) return type(v) == "string" end,
        \\    resolve_ease = function(spec_ease, table_map, fallback)
        \\      if type(spec_ease) == "function" then return spec_ease end
        \\      if type(spec_ease) == "string" and table_map[spec_ease] then return table_map[spec_ease] end
        \\      return fallback
        \\    end,
        \\  }
        \\  return _RT._nvim_mod
        \\end
        \\
        \\function _RT.load_extern(id)
        \\  local mod = _ext_cache[id]
        \\  if mod ~= nil then return mod end
        \\  local spec = _ext_specs[id]
        \\  if spec.kind == "c" then
        \\    local ffi = require("ffi")
        \\    pcall(ffi.cdef, spec.cdef)
        \\    mod = (spec.target == "" or spec.target == "C") and ffi.C or ffi.load(spec.target)
        \\  elseif spec.target == "nvim" then
        \\    mod = _RT._nvim_bridge()
        \\  elseif spec.target == "math" then
        \\    mod = math
        \\  elseif spec.target == "string" then
        \\    mod = string
        \\  elseif spec.target == "vex_host" then
        \\    mod = _RT._host_mod or {}
        \\  elseif spec.target:sub(1, 4) == "vim." or spec.target:sub(1, 4) == "jit." then
        \\    local cur = _G
        \\    for seg in spec.target:gmatch("[^.]+") do
        \\      if type(cur) ~= "table" then cur = nil; break end
        \\      cur = cur[seg]
        \\    end
        \\    mod = cur or {}
        \\  else
        \\    mod = require(spec.target)
        \\  end
        \\  _ext_cache[id] = mod
        \\  return mod
        \\end
        \\
        \\function _RT.extern_call(id, fn_idx, check, loc, ...)
        \\  local mod = _RT.load_extern(id)
        \\  local fspec = _ext_specs[id].fns[fn_idx]
        \\  local fn = mod[fspec.sym]
        \\  if fn == nil then
        \\    error("extern " .. fspec.label .. ": missing symbol '" .. fspec.sym .. "' (" .. loc .. ")")
        \\  end
        \\  if fspec.rk == "fallible_val" then
        \\    local v, e = fn(...)
        \\    if e ~= nil then
        \\      if type(e) == "string" then e = { message = e } end
        \\      if check then _check_val(e, "error", "err", fspec.label, loc) end
        \\      return nil, e
        \\    end
        \\    if check then _check_val(v, fspec.schema, "return", fspec.label, loc) end
        \\    return v, nil
        \\  elseif fspec.rk == "fallible_err_only" then
        \\    local e = fn(...)
        \\    if e ~= nil then
        \\      if type(e) == "string" then e = { message = e } end
        \\      if check then _check_val(e, "error", "err", fspec.label, loc) end
        \\      return e
        \\    end
        \\    return nil
        \\  else
        \\    local v = fn(...)
        \\    if _ext_specs[id].kind == "c" then
        \\      if fspec.schema == "number" then v = tonumber(v) end
        \\      if type(fspec.schema) == "table" and fspec.schema.kind == "opt" and v == nil then return nil end
        \\    end
        \\    if check and fspec.rk == "single" then
        \\      _check_val(v, fspec.schema, "return", fspec.label, loc)
        \\    end
        \\    return v
        \\  end
        \\end
        \\
        \\local _opt_buf = { buf = 0 }
        \\function _RT.editor_read(kind)
        \\  if kind == "buffer" then
        \\    local cur_buf = (_RT._source_buf and vim.api.nvim_buf_is_valid(_RT._source_buf)) and _RT._source_buf or vim.api.nvim_get_current_buf()
        \\    local path = vim.api.nvim_buf_get_name(cur_buf)
        \\    local name = path == "" and "[No Name]" or (path:match("([^/\\]*)$") or path)
        \\    _opt_buf.buf = cur_buf
        \\    return {
        \\      id = cur_buf,
        \\      name = name,
        \\      path = path,
        \\      modified = vim.api.nvim_get_option_value("modified", _opt_buf),
        \\      filetype = vim.api.nvim_get_option_value("filetype", _opt_buf) or "",
        \\    }
        \\  elseif kind == "cursor" then
        \\    local cur_win = (_RT._source_win and vim.api.nvim_win_is_valid(_RT._source_win)) and _RT._source_win or vim.api.nvim_get_current_win()
        \\    local pos = vim.api.nvim_win_get_cursor(cur_win)
        \\    return { line = pos[1], col = pos[2] }
        \\  elseif kind == "diagnostics" then
        \\    local cur_buf = (_RT._source_buf and vim.api.nvim_buf_is_valid(_RT._source_buf)) and _RT._source_buf or vim.api.nvim_get_current_buf()
        \\    local raw = vim.diagnostic.get(cur_buf)
        \\    local out = {}
        \\    for i = 1, #raw do
        \\      local d = raw[i]
        \\      out[i] = {
        \\        buffer = d.bufnr,
        \\        line = (d.lnum or 0) + 1,
        \\        col = d.col or 0,
        \\        severity = d.severity or 1,
        \\        message = d.message or "",
        \\      }
        \\    end
        \\    return out
        \\  elseif kind == "mode" then
        \\    return vim.api.nvim_get_mode().mode
        \\  end
        \\end
        \\
        \\function _RT.editor_action(kind, a, b, c)
        \\  if kind == "jump" then
        \\    local target_win = (_RT._source_win and vim.api.nvim_win_is_valid(_RT._source_win)) and _RT._source_win or 0
        \\    if vim.api.nvim_buf_is_valid(a) then
        \\      vim.api.nvim_win_set_buf(target_win, a)
        \\      pcall(vim.api.nvim_win_set_cursor, target_win, { math.max(1, math.floor(b)), math.max(0, math.floor(c)) })
        \\    end
        \\  elseif kind == "open" then
        \\    vim.cmd.edit(vim.fn.fnameescape(a))
        \\  elseif kind == "close" then
        \\    pcall(vim.api.nvim_win_close, 0, false)
        \\  end
        \\end
        \\
        \\local function _deep_copy(v, seen)
        \\  if type(v) ~= "table" or getmetatable(v) ~= nil then return v end
        \\  seen = seen or {}
        \\  if seen[v] then return seen[v] end
        \\  local copy = {}
        \\  seen[v] = copy
        \\  for k, val in pairs(v) do
        \\    copy[_deep_copy(k, seen)] = _deep_copy(val, seen)
        \\  end
        \\  return copy
        \\end
        \\
        \\function _RT.create_store(mod_tbl, name, init_state, derives, handlers, actions, effects)
        \\  local state_map = {}
        \\  local subs, unsubs = {}, {}
        \\  local augroup = nil
        \\  local batch, changed_mask = 0, 0
        \\  local dirty = {}
        \\  local band, bor = bit.band, bit.bor
        \\  local st = {
        \\    _mounted = false,
        \\  }
        \\  mod_tbl[name] = st
        \\  for k, v in pairs(init_state) do
        \\    state_map[k] = v
        \\    st[k] = v
        \\  end
        \\  local function recompute_derives(mask)
        \\    for i = 1, #derives do
        \\      local d = derives[i]
        \\      if not mask or band(mask, effects.reads[d.name]) ~= 0 then
        \\        st[d.name] = d.fn()
        \\      end
        \\    end
        \\  end
        \\  recompute_derives()
        \\  local function notify_subs(list, mask, changed)
        \\    for i = 1, #list do
        \\      local sub = list[i]
        \\      if band(mask, sub.mask) ~= 0 then sub.cb(changed) end
        \\    end
        \\  end
        \\  local function commit()
        \\    local mask = changed_mask
        \\    if mask == 0 then return end
        \\    changed_mask = 0
        \\    local changed = dirty
        \\    if #subs > 0 then dirty = {} end
        \\    recompute_derives(mask)
        \\    if #subs > 0 then
        \\      if vim and vim.in_fast_event and vim.in_fast_event() then
        \\        local pending = subs
        \\        vim.schedule(function()
        \\          if st._mounted then notify_subs(pending, mask, changed) end
        \\        end)
        \\      else
        \\        notify_subs(subs, mask, changed)
        \\      end
        \\    end
        \\  end
        \\  function st._set(field, val)
        \\    state_map[field] = val
        \\    st[field] = val
        \\    changed_mask = bor(changed_mask, effects.fields[field])
        \\    if #subs > 0 then dirty[field] = true end
        \\    if batch == 0 then commit() end
        \\  end
        \\  local function snapshot(mask)
        \\    if mask == nil or mask == 4294967295 then return _deep_copy(state_map) end
        \\    local saved = {}
        \\    for k, bits in pairs(effects.fields) do
        \\      if band(bits, mask) ~= 0 then saved[k] = state_map[k] end
        \\    end
        \\    return saved
        \\  end
        \\  local function run_batched(fn, mask, ...)
        \\    local snap = batch == 0 and snapshot(mask)
        \\    batch = batch + 1
        \\    local ok, r1, r2 = pcall(fn, ...)
        \\    batch = batch - 1
        \\    if not ok then
        \\      if snap then
        \\        for k, bits in pairs(effects.fields) do
        \\          if not mask or band(bits, mask) ~= 0 then
        \\            state_map[k] = snap[k]
        \\            st[k] = snap[k]
        \\          end
        \\        end
        \\        dirty = {}
        \\        changed_mask = 0
        \\        recompute_derives()
        \\      end
        \\      error(r1, 0)
        \\    end
        \\    if batch == 0 then commit() end
        \\    return r1, r2
        \\  end
        \\  for aname, afn in pairs(actions) do
        \\    local mask = effects.writes[aname]
        \\    if mask then
        \\      st[aname] = function(...) return run_batched(afn, mask, ...) end
        \\    else
        \\      st[aname] = function(...)
        \\        batch = batch + 1
        \\        local r1, r2 = afn(...)
        \\        batch = batch - 1
        \\        if batch == 0 then commit() end
        \\        return r1, r2
        \\      end
        \\    end
        \\  end
        \\  function st.mount()
        \\    if st._mounted then return end
        \\    st._mounted = true
        \\    local ed_events = {}
        \\    for i = 1, #handlers do
        \\      local h = handlers[i]
        \\      for j = 1, #h.triggers do
        \\        local tr = h.triggers[j]
        \\        if tr.kind == "extern" then
        \\          local mod = _RT.load_extern(tr.extern_id)
        \\          local sub = mod[tr.sub_fn]
        \\          local function on_ev()
        \\            if vim and vim.in_fast_event and vim.in_fast_event() then
        \\              vim.schedule(function()
        \\                if st._mounted then run_batched(h.fn) end
        \\              end)
        \\            elseif st._mounted then
        \\              run_batched(h.fn)
        \\            end
        \\          end
        \\          local args = {}
        \\          for ai = 1, #tr.sub_args do args[ai] = tr.sub_args[ai] end
        \\          args[#args + 1] = on_ev
        \\          local unsub = sub(unpack(args))
        \\          if type(unsub) == "function" then
        \\            unsubs[#unsubs + 1] = unsub
        \\          end
        \\        elseif tr.kind == "editor" then
        \\          ed_events[#ed_events + 1] = { event = tr.event, fn = h.fn }
        \\        end
        \\      end
        \\    end
        \\    if #ed_events > 0 and vim and vim.api then
        \\      local gid = vim.api.nvim_create_augroup("VexStore_" .. name, { clear = true })
        \\      augroup = gid
        \\      for i = 1, #ed_events do
        \\        local ev = ed_events[i]
        \\        local cb = function() if st._mounted then run_batched(ev.fn) end end
        \\        if ev.event == "buffer_changed" then
        \\          vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost", "BufFilePost" }, { group = gid, callback = cb })
        \\          vim.api.nvim_create_autocmd("OptionSet", { group = gid, pattern = "modified", callback = cb })
        \\        elseif ev.event == "cursor_moved" then
        \\          vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, { group = gid, callback = cb })
        \\        elseif ev.event == "diagnostics_changed" then
        \\          vim.api.nvim_create_autocmd("DiagnosticChanged", { group = gid, callback = cb })
        \\        end
        \\      end
        \\    end
        \\    for i = 1, #handlers do
        \\      local h = handlers[i]
        \\      for j = 1, #h.triggers do
        \\        if h.triggers[j].kind == "mount" then run_batched(h.fn) end
        \\      end
        \\    end
        \\  end
        \\  function st.unmount()
        \\    if not st._mounted then return end
        \\    for i = 1, #handlers do
        \\      local h = handlers[i]
        \\      for j = 1, #h.triggers do
        \\        if h.triggers[j].kind == "unmount" then run_batched(h.fn) end
        \\      end
        \\    end
        \\    st._mounted = false
        \\    for i = 1, #unsubs do
        \\      pcall(unsubs[i])
        \\    end
        \\    unsubs = {}
        \\    if augroup and vim and vim.api then
        \\      pcall(vim.api.nvim_del_augroup_by_id, augroup)
        \\      augroup = nil
        \\    end
        \\  end
        \\  function st.subscribe(cb, mask)
        \\    for i = 1, #subs do
        \\      if subs[i].cb == cb then return subs[i].stop end
        \\    end
        \\    local entry = { cb = cb, mask = mask or -1 }
        \\    function entry.stop()
        \\      local keep = {}
        \\      for i = 1, #subs do
        \\        if subs[i] ~= entry then keep[#keep + 1] = subs[i] end
        \\      end
        \\      if #keep == #subs then return end
        \\      subs = keep
        \\      if #subs == 0 then st.unmount() end
        \\    end
        \\    local next_subs = {}
        \\    for i = 1, #subs do next_subs[i] = subs[i] end
        \\    next_subs[#next_subs + 1] = entry
        \\    subs = next_subs
        \\    if #subs == 1 then st.mount() end
        \\    return entry.stop
        \\  end
        \\  return st
        \\end
        \\
    );
}

fn writeViews(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\local _hl_cache = {}
        \\local function _ensure_hl(fill, weight)
        \\  if (not fill or fill == "") and weight ~= "bold" then return nil end
        \\  if fill and fill ~= "" and fill:sub(1, 1) ~= "#" and weight ~= "bold" then return fill end
        \\  local key = (fill or "") .. "|" .. (weight or "")
        \\  local name = _hl_cache[key]
        \\  if name then return name end
        \\  local clean = (fill or "none"):gsub("[^%w]", "")
        \\  name = "VexHl_" .. clean .. (weight == "bold" and "_b" or "")
        \\  if vim and vim.api then
        \\    local opts = {}
        \\    if fill and fill:sub(1, 1) == "#" then opts.fg = fill end
        \\    if weight == "bold" then opts.bold = true end
        \\    pcall(vim.api.nvim_set_hl, 0, name, opts)
        \\  end
        \\  _hl_cache[key] = name
        \\  return name
        \\end
        \\
        \\local function _collect_defs(node, defs)
        \\  if type(node) ~= "table" then return end
        \\  if node.tag == "defs" and node.children then
        \\    for i = 1, #node.children do
        \\      local c = node.children[i]
        \\      if type(c) == "table" and c.attrs and c.attrs.id then
        \\        defs[c.attrs.id] = c
        \\      end
        \\    end
        \\    return
        \\  end
        \\  if node.children then
        \\    for i = 1, #node.children do _collect_defs(node.children[i], defs) end
        \\  end
        \\end
        \\
        \\local function _merge_style(parent, attrs, defs)
        \\  local fill = parent.fill
        \\  local weight = parent.weight
        \\  if attrs then
        \\    if attrs.style and attrs.style:sub(1, 1) == "#" then
        \\      local ref = defs[attrs.style:sub(2)]
        \\      if ref and ref.attrs then
        \\        if ref.attrs.fill then fill = ref.attrs.fill end
        \\        if ref.attrs["font-weight"] then weight = ref.attrs["font-weight"] end
        \\      end
        \\    end
        \\    if attrs.fill then fill = attrs.fill end
        \\    if attrs["font-weight"] then weight = attrs["font-weight"] end
        \\  end
        \\  return { fill = fill, weight = weight }
        \\end
        \\
        \\function _RT.project_svg(root)
        \\  local defs = {}
        \\  _collect_defs(root, defs)
        \\  local lines = {}
        \\  local spans = {}
        \\  local actions = {}
        \\  local inputs = {}
        \\  local vectors = {}
        \\
        \\  local function append_text_chunks(node, style, buf, row_spans)
        \\    if type(node) == "string" then
        \\      local s = #buf
        \\      buf = buf .. node
        \\      local hl = _ensure_hl(style.fill, style.weight)
        \\      if hl and #node > 0 then
        \\        row_spans[#row_spans + 1] = { s, #buf, hl }
        \\      end
        \\      return buf
        \\    elseif type(node) == "table" then
        \\      local st = _merge_style(style, node.attrs, defs)
        \\      if node.tag == "use" and node.attrs and node.attrs.href then
        \\        local id = node.attrs.href:gsub("^#", "")
        \\        local target = defs[id]
        \\        if target then
        \\          local s = #buf
        \\          local sym = (target.tag == "circle") and "●" or "▪"
        \\          buf = buf .. sym
        \\          local hl = _ensure_hl(st.fill, st.weight)
        \\          if hl then row_spans[#row_spans + 1] = { s, #buf, hl } end
        \\        end
        \\        return buf
        \\      end
        \\      if node.children then
        \\        for i = 1, #node.children do
        \\          buf = append_text_chunks(node.children[i], st, buf, row_spans)
        \\        end
        \\      end
        \\    end
        \\    return buf
        \\  end
        \\
        \\  local function walk(node, style, cur_action)
        \\    if type(node) ~= "table" then return end
        \\    if node.tag == "defs" or node.tag == "clipPath" then return end
        \\    local attrs = node.attrs or {}
        \\    local st = _merge_style(style, attrs, defs)
        \\    local act = attrs["on:activate"] or cur_action
        \\
        \\    if node.tag == "input" then
        \\      local line_idx = #lines + 1
        \\      lines[line_idx] = (attrs.prompt or "") .. (attrs.value ~= "" and attrs.value or (attrs.placeholder or ""))
        \\      inputs[#inputs + 1] = {
        \\        line = line_idx,
        \\        value = attrs.value or "",
        \\        debounce = attrs.debounce or 0,
        \\        placeholder = attrs.placeholder or "",
        \\        prompt = attrs.prompt or "",
        \\        on_change = attrs["on:change"],
        \\        on_submit = attrs["on:submit"],
        \\      }
        \\      return
        \\    end
        \\
        \\    if node.tag == "svg" and attrs.viewBox then
        \\      local sym = "●"
        \\      local vfill = st.fill
        \\      if node.children then
        \\        for i = 1, #node.children do
        \\          local c = node.children[i]
        \\          if type(c) == "table" and c.attrs and c.attrs.fill then vfill = c.attrs.fill end
        \\        end
        \\      end
        \\      vectors[#vectors + 1] = { viewBox = attrs.viewBox, width = attrs.width, height = attrs.height, fill = vfill }
        \\      local line_idx = #lines + 1
        \\      lines[line_idx] = sym
        \\      local hl = _ensure_hl(vfill, st.weight)
        \\      if hl then spans[#spans + 1] = { line = line_idx, col_start = 0, col_end = #sym, hl = hl } end
        \\      if act then actions[line_idx] = act end
        \\      return
        \\    end
        \\
        \\    if node.tag == "text" then
        \\      local line_idx = #lines + 1
        \\      local row_spans = {}
        \\      local text = append_text_chunks(node, st, "", row_spans)
        \\      lines[line_idx] = text
        \\      for i = 1, #row_spans do
        \\        spans[#spans + 1] = { line = line_idx, col_start = row_spans[i][1], col_end = row_spans[i][2], hl = row_spans[i][3] }
        \\      end
        \\      if act then actions[line_idx] = act end
        \\      return
        \\    end
        \\
        \\    if node.tag == "g" and attrs.direction == "row" then
        \\      local line_idx = #lines + 1
        \\      local row_spans = {}
        \\      local text = ""
        \\      if node.children then
        \\        for i = 1, #node.children do
        \\          if i > 1 and #text > 0 then text = text .. " " end
        \\          text = append_text_chunks(node.children[i], st, text, row_spans)
        \\        end
        \\      end
        \\      lines[line_idx] = text
        \\      for i = 1, #row_spans do
        \\        spans[#spans + 1] = { line = line_idx, col_start = row_spans[i][1], col_end = row_spans[i][2], hl = row_spans[i][3] }
        \\      end
        \\      if act then actions[line_idx] = act end
        \\      return
        \\    end
        \\
        \\    if node.children then
        \\      for i = 1, #node.children do
        \\        walk(node.children[i], st, act)
        \\      end
        \\    end
        \\  end
        \\
        \\  walk(root, {}, nil)
        \\  return { lines = lines, spans = spans, actions = actions, inputs = inputs, vectors = vectors }
        \\end
        \\
        \\function _RT.project_statusline(root)
        \\  local plan = _RT.project_svg(root)
        \\  if #plan.lines == 0 then return "" end
        \\  local line = plan.lines[1]
        \\  local row_spans = {}
        \\  for i = 1, #plan.spans do
        \\    if plan.spans[i].line == 1 then row_spans[#row_spans + 1] = plan.spans[i] end
        \\  end
        \\  if #row_spans == 0 then return line end
        \\  local out = {}
        \\  local pos = 0
        \\  for i = 1, #row_spans do
        \\    local sp = row_spans[i]
        \\    if sp.col_start > pos then out[#out + 1] = line:sub(pos + 1, sp.col_start) end
        \\    out[#out + 1] = "%#" .. sp.hl .. "#" .. line:sub(sp.col_start + 1, sp.col_end) .. "%*"
        \\    pos = sp.col_end
        \\  end
        \\  if pos < #line then out[#out + 1] = line:sub(pos + 1) end
        \\  return table.concat(out)
        \\end
        \\
        \\local function _first_span(spans, row)
        \\  local lo, hi = 1, #spans + 1
        \\  while lo < hi do
        \\    local mid = math.floor((lo + hi) / 2)
        \\    if spans[mid].line <= row then lo = mid + 1 else hi = mid end
        \\  end
        \\  return lo
        \\end
        \\
        \\local _view_opt_buf = { buf = 0 }
        \\local _ext_opts = { end_col = 0, hl_group = nil, ephemeral = false }
        \\local _ok_tnew, _tnew = pcall(require, "table.new")
        \\local function _new_arr(n)
        \\  if _ok_tnew and n > 0 then return _tnew(n, 0) end
        \\  return {}
        \\end
        \\local _plan_mt = {
        \\  __index = function(t, k)
        \\    if k ~= "spans" then return nil end
        \\    local n = t._sn or 0
        \\    local out = _new_arr(n)
        \\    local sl, ss, se, sh = t._sl, t._ss, t._se, t._sh
        \\    for i = 1, n do
        \\      out[i] = { line = sl[i], col_start = ss[i], col_end = se[i], hl = sh[i] }
        \\    end
        \\    rawset(t, "spans", out)
        \\    return out
        \\  end,
        \\}
        \\local function _first_span_flat(sl, n, row)
        \\  local lo, hi = 1, n + 1
        \\  while lo < hi do
        \\    local mid = math.floor((lo + hi) / 2)
        \\    if sl[mid] <= row then lo = mid + 1 else hi = mid end
        \\  end
        \\  return lo
        \\end
        \\
        \\local function _paint(buf, ns, plan, first, last, ephemeral)
        \\  if plan._sn ~= nil then
        \\    local n, sl, ss, se, sh = plan._sn, plan._sl, plan._ss, plan._se, plan._sh
        \\    _ext_opts.ephemeral = ephemeral
        \\    for i = _first_span_flat(sl, n, first), n do
        \\      local line = sl[i]
        \\      if line > last then break end
        \\      _ext_opts.end_col = se[i]
        \\      _ext_opts.hl_group = sh[i]
        \\      vim.api.nvim_buf_set_extmark(buf, ns, line - 1, ss[i], _ext_opts)
        \\    end
        \\    return
        \\  end
        \\  local spans = plan.spans
        \\  _ext_opts.ephemeral = ephemeral
        \\  for i = _first_span(spans, first), #spans do
        \\    local sp = spans[i]
        \\    if sp.line > last then break end
        \\    _ext_opts.end_col = sp.col_end
        \\    _ext_opts.hl_group = sp.hl
        \\    vim.api.nvim_buf_set_extmark(buf, ns, sp.line - 1, sp.col_start, _ext_opts)
        \\  end
        \\end
        \\
        \\local function _set_viewport(handle, enable)
        \\  if not enable then
        \\    local registry = handle.viewport
        \\    if not registry then return end
        \\    handle.viewport = nil
        \\    registry.buffers[handle.buf] = nil
        \\    if not next(registry.buffers) then
        \\      vim.api.nvim_set_decoration_provider(registry.ns, {})
        \\      _G.__VEX_VIEWPORTS = nil
        \\    end
        \\    return
        \\  end
        \\  local registry = _G.__VEX_VIEWPORTS
        \\  if not registry then
        \\    registry = { ns = vim.api.nvim_create_namespace("VexViewport"), buffers = {} }
        \\    local opts = {
        \\      on_win = function(_, _, buf) return registry.buffers[buf] ~= nil end,
        \\      on_range = function(_, _, buf, first, _, last, col)
        \\        local current = registry.buffers[buf]
        \\        if current then
        \\          _paint(buf, registry.ns, current.plan, first, last + (col > 0 and 1 or 0), true)
        \\        end
        \\      end,
        \\    }
        \\    if not pcall(vim.api.nvim_set_decoration_provider, registry.ns, opts) then
        \\      opts.on_range = nil
        \\      opts.on_line = function(_, _, buf, row)
        \\        local current = registry.buffers[buf]
        \\        if current then _paint(buf, registry.ns, current.plan, row, row + 1, true) end
        \\      end
        \\      vim.api.nvim_set_decoration_provider(registry.ns, opts)
        \\    end
        \\    _G.__VEX_VIEWPORTS = registry
        \\  end
        \\  registry.buffers[handle.buf] = handle
        \\  handle.viewport = registry
        \\end
        \\
        \\local function _refresh_styles(buf, ns, old_plan, new_plan, from, to, count)
        \\  if count == 0 then return end
        \\  if old_plan._sn ~= nil and new_plan._sn ~= nil then
        \\    local on, osl, oss, ose, osh = old_plan._sn, old_plan._sl, old_plan._ss, old_plan._se, old_plan._sh
        \\    local nn, nsl, nss, nse, nsh = new_plan._sn, new_plan._sl, new_plan._ss, new_plan._se, new_plan._sh
        \\    local i, j = _first_span_flat(osl, on, from), _first_span_flat(nsl, nn, to)
        \\    for delta = 0, count - 1 do
        \\      local changed = false
        \\      local oline, nline = from + delta + 1, to + delta + 1
        \\      while true do
        \\        local left = i <= on and osl[i] == oline
        \\        local right = j <= nn and nsl[j] == nline
        \\        if not left and not right then break end
        \\        if not left or not right or osh[i] ~= nsh[j] or oss[i] ~= nss[j] or ose[i] ~= nse[j] then
        \\          changed = true
        \\        end
        \\        if left then i = i + 1 end
        \\        if right then j = j + 1 end
        \\      end
        \\      if changed then
        \\        local row = to + delta
        \\        vim.api.nvim_buf_clear_namespace(buf, ns, row, row + 1)
        \\        _paint(buf, ns, new_plan, row, row + 1, false)
        \\      end
        \\    end
        \\    return
        \\  end
        \\  local old, new = old_plan.spans, new_plan.spans
        \\  local i, j = _first_span(old, from), _first_span(new, to)
        \\  for delta = 0, count - 1 do
        \\    local changed = false
        \\    while true do
        \\      local a, b = old[i], new[j]
        \\      local left = a and a.line == from + delta + 1
        \\      local right = b and b.line == to + delta + 1
        \\      if not left and not right then break end
        \\      if not left or not right or a.hl ~= b.hl or a.col_start ~= b.col_start or a.col_end ~= b.col_end then
        \\        changed = true
        \\      end
        \\      if left then i = i + 1 end
        \\      if right then j = j + 1 end
        \\    end
        \\    if changed then
        \\      local row = to + delta
        \\      vim.api.nvim_buf_clear_namespace(buf, ns, row, row + 1)
        \\      _paint(buf, ns, new_plan, row, row + 1, false)
        \\    end
        \\  end
        \\end
        \\
        \\local function _patch_buffer(handle, ns, plan, panel)
        \\  local buf, previous = handle.buf, handle.plan
        \\  local old = previous and previous.lines or {}
        \\  local lines = plan.lines
        \\  if #lines == 0 then lines = { "" } end
        \\  if previous and #old == 0 then old = { "" } end
        \\  local pre, suf = 0, 0
        \\  while pre < #old and pre < #lines and old[pre + 1] == lines[pre + 1] do pre = pre + 1 end
        \\  while suf < #old - pre and suf < #lines - pre and old[#old - suf] == lines[#lines - suf] do suf = suf + 1 end
        \\  local old_end, new_end = #old - suf, #lines - suf
        \\  local viewport = panel and #lines > 200
        \\  local switched = viewport ~= (handle.viewport ~= nil)
        \\  if previous and not handle.viewport then
        \\    if viewport then
        \\      vim.api.nvim_buf_clear_namespace(buf, ns, 0, #old)
        \\    elseif pre < old_end then
        \\      vim.api.nvim_buf_clear_namespace(buf, ns, pre, old_end)
        \\    end
        \\  end
        \\  if not previous or pre < old_end or pre < new_end then
        \\    local mid = _new_arr(new_end - pre)
        \\    for i = pre + 1, new_end do mid[#mid + 1] = lines[i] end
        \\    _view_opt_buf.buf = buf
        \\    vim.api.nvim_set_option_value("modifiable", true, _view_opt_buf)
        \\    vim.api.nvim_buf_set_lines(buf, pre, previous and old_end or -1, false, mid)
        \\    vim.api.nvim_set_option_value("modifiable", false, _view_opt_buf)
        \\  end
        \\  handle.plan = plan
        \\  if switched then _set_viewport(handle, viewport) end
        \\  if viewport or switched then
        \\    if vim.api.nvim__redraw then vim.api.nvim__redraw({ buf = buf, valid = false, flush = false }) end
        \\  end
        \\  if viewport then return end
        \\  if switched or not previous then
        \\    _paint(buf, ns, plan, 0, #lines, false)
        \\  else
        \\    if pre < new_end then _paint(buf, ns, plan, pre, new_end, false) end
        \\    _refresh_styles(buf, ns, previous, plan, 0, 0, pre)
        \\    _refresh_styles(buf, ns, previous, plan, old_end, new_end, suf)
        \\  end
        \\end
        \\
        \\_RT.resolve_fill = _ensure_hl
        \\function _RT.status_part(value, prefix)
        \\  if value == "" then return "" end
        \\  return prefix .. value .. "%*"
        \\end
        \\
        \\function _RT.new_plan()
        \\  local n = _RT._plan_hint or 0
        \\  return setmetatable({
        \\    lines = _new_arr(n), actions = {}, inputs = {}, vectors = {},
        \\    _sl = _new_arr(n), _ss = _new_arr(n), _se = _new_arr(n), _sh = _new_arr(n), _sn = 0,
        \\    _afn = nil, _aarg = nil,
        \\  }, _plan_mt)
        \\end
        \\
        \\function _RT.emit_line(plan, action, arg)
        \\  local lines = plan.lines
        \\  local i = #lines + 1
        \\  lines[i] = ""
        \\  if action then
        \\    if arg ~= nil then
        \\      local afn = plan._afn
        \\      if not afn then
        \\        afn = {}
        \\        plan._afn = afn
        \\        plan._aarg = {}
        \\      end
        \\      afn[i] = action
        \\      plan._aarg[i] = arg
        \\    else
        \\      plan.actions[i] = action
        \\    end
        \\  end
        \\end
        \\
        \\function _RT.emit_text_line(plan, text, hl, action, arg)
        \\  local lines = plan.lines
        \\  local i = #lines + 1
        \\  lines[i] = text
        \\  if action then
        \\    if arg ~= nil then
        \\      local afn = plan._afn
        \\      if not afn then
        \\        afn = {}
        \\        plan._afn = afn
        \\        plan._aarg = {}
        \\      end
        \\      afn[i] = action
        \\      plan._aarg[i] = arg
        \\    else
        \\      plan.actions[i] = action
        \\    end
        \\  end
        \\  if hl and #text > 0 then
        \\    local n = plan._sn + 1
        \\    plan._sn = n
        \\    plan._sl[n] = i
        \\    plan._ss[n] = 0
        \\    plan._se[n] = #text
        \\    plan._sh[n] = hl
        \\  end
        \\end
        \\
        \\function _RT.emit_span(plan, text, hl)
        \\  local lines = plan.lines
        \\  local i = #lines
        \\  local prev = lines[i]
        \\  local plen = #prev
        \\  lines[i] = prev .. text
        \\  if hl and #text > 0 then
        \\    local n = plan._sn + 1
        \\    plan._sn = n
        \\    plan._sl[n] = i
        \\    plan._ss[n] = plen
        \\    plan._se[n] = plen + #text
        \\    plan._sh[n] = hl
        \\  end
        \\end
        \\
        \\function _RT.emit_gap(plan)
        \\  local i = #plan.lines
        \\  if #plan.lines[i] > 0 then plan.lines[i] = plan.lines[i] .. " " end
        \\end
        \\
        \\function _RT.emit_input(plan, attrs)
        \\  local i = #plan.lines + 1
        \\  plan.lines[i] = (attrs.prompt or "") .. (attrs.value ~= "" and attrs.value or (attrs.placeholder or ""))
        \\  plan.inputs[#plan.inputs + 1] = {
        \\    line = i, value = attrs.value or "", debounce = attrs.debounce or 0,
        \\    placeholder = attrs.placeholder or "", prompt = attrs.prompt or "",
        \\    on_change = attrs["on:change"], on_submit = attrs["on:submit"],
        \\  }
        \\end
        \\
        \\function _RT.create_view(mod_tbl, spec)
        \\  if spec.colors then
        \\    for i = 1, #spec.colors do
        \\      local color = spec.colors[i]
        \\      _ensure_hl(color.fill, color.weight)
        \\    end
        \\  end
        \\  local vw = { name = spec.name, host_kind = spec.host_kind }
        \\  mod_tbl[spec.name] = vw
        \\  local active_token = 0
        \\  local active_handle = nil
        \\
        \\  local empty = {}
        \\  local state_keys = {}
        \\  for k in pairs(spec.init_state) do state_keys[#state_keys + 1] = k end
        \\  local n_state_keys = #state_keys
        \\
        \\  local function make_state(on_change)
        \\    if n_state_keys == 0 and not on_change then return empty end
        \\    local st = {}
        \\    for i = 1, n_state_keys do
        \\      local k = state_keys[i]
        \\      st[k] = spec.init_state[k]
        \\    end
        \\    if on_change then
        \\      function st._set(k, v)
        \\        if st[k] == v then return end
        \\        st[k] = v
        \\        on_change()
        \\      end
        \\    end
        \\    return st
        \\  end
        \\
        \\  function vw.render(st, props)
        \\    return spec.render(st or make_state(nil), props or empty)
        \\  end
        \\
        \\  local last_n = 0
        \\  local function project(st, props)
        \\    if spec.direct and spec.host_kind ~= "statusline" then
        \\      _RT._plan_hint = last_n
        \\      local plan = spec.direct(st, props)
        \\      _RT._plan_hint = 0
        \\      local n = #plan.lines
        \\      if n > last_n then last_n = n + 16 end
        \\      return plan
        \\    end
        \\    return _RT.project_svg(spec.render(st, props))
        \\  end
        \\  function vw.project(props)
        \\    return project(make_state(nil), props or empty)
        \\  end
        \\
        \\  local function status(st)
        \\    if spec.direct and spec.host_kind == "statusline" then return spec.direct(st, empty) end
        \\    return _RT.project_statusline(spec.render(st, empty))
        \\  end
        \\  function vw.statusline_text()
        \\    return status(n_state_keys > 0 and make_state(nil) or empty)
        \\  end
        \\
        \\  if spec.host_kind == "statusline" then
        \\    local last_token = nil
        \\    function vw.activate()
        \\      _G.__VEX_STATUSLINES = _G.__VEX_STATUSLINES or {}
        \\      _G.__VEX_STATUSLINE_OWNERS = _G.__VEX_STATUSLINE_OWNERS or {}
        \\      local my_token = {}
        \\      last_token = my_token
        \\      local prev_owner = _G.__VEX_STATUSLINE_OWNERS[spec.name]
        \\      local saved_prev = nil
        \\      if prev_owner then
        \\        saved_prev = prev_owner.prev_sl
        \\        if prev_owner.cleanup_subs then pcall(prev_owner.cleanup_subs) end
        \\      elseif vim and vim.o then
        \\        saved_prev = vim.o.statusline
        \\      end
        \\      local st = make_state(nil)
        \\      _G.__VEX_STATUSLINES[spec.name] = function()
        \\        return status(st)
        \\      end
        \\      local expr = "%!v:lua.__VEX_STATUSLINES." .. spec.name .. "()"
        \\      if vim and vim.o then vim.o.statusline = expr end
        \\      local redraw_pending = false
        \\      local function is_current()
        \\        local cur = _G.__VEX_STATUSLINE_OWNERS and _G.__VEX_STATUSLINE_OWNERS[spec.name]
        \\        return cur ~= nil and cur.token == my_token
        \\      end
        \\      local function schedule_redraw()
        \\        if redraw_pending or not is_current() then return end
        \\        if vim and vim.o and vim.o.statusline ~= expr then return end
        \\        redraw_pending = true
        \\        vim.schedule(function()
        \\          redraw_pending = false
        \\          if is_current() and vim.o.statusline == expr then
        \\            vim.cmd("redrawstatus")
        \\          end
        \\        end)
        \\      end
        \\      local sl_unsubs = {}
        \\      for i = 1, #spec.store_deps do
        \\        local dep = mod_tbl[spec.store_deps[i].name]
        \\        if dep and dep.subscribe then
        \\          sl_unsubs[#sl_unsubs + 1] = dep.subscribe(schedule_redraw, spec.store_deps[i].mask)
        \\        end
        \\      end
        \\      local function cleanup_subs()
        \\        for i = 1, #sl_unsubs do pcall(sl_unsubs[i]) end
        \\        sl_unsubs = {}
        \\      end
        \\      local sl_augroup = nil
        \\      if vim and vim.api then
        \\        local gid = vim.api.nvim_create_augroup("VexStatusline_" .. spec.name, { clear = true })
        \\        sl_augroup = gid
        \\        if spec.editor_deps.buffer then
        \\          vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufFilePost", "BufWritePost" }, { group = gid, callback = schedule_redraw })
        \\          vim.api.nvim_create_autocmd("OptionSet", { group = gid, pattern = "modified", callback = schedule_redraw })
        \\        end
        \\        if spec.editor_deps.diagnostics then
        \\          vim.api.nvim_create_autocmd("DiagnosticChanged", { group = gid, callback = schedule_redraw })
        \\        end
        \\        if spec.editor_deps.mode then
        \\          vim.api.nvim_create_autocmd("ModeChanged", { group = gid, callback = schedule_redraw })
        \\        end
        \\      end
        \\      local function deactivate_owned()
        \\        if not is_current() then return end
        \\        _G.__VEX_STATUSLINE_OWNERS[spec.name] = nil
        \\        _G.__VEX_STATUSLINES[spec.name] = nil
        \\        cleanup_subs()
        \\        if sl_augroup and vim and vim.api then
        \\          pcall(vim.api.nvim_del_augroup_by_id, sl_augroup)
        \\          sl_augroup = nil
        \\        end
        \\        if vim and vim.o and vim.o.statusline == expr and saved_prev ~= nil then
        \\          vim.o.statusline = saved_prev
        \\        end
        \\      end
        \\      _G.__VEX_STATUSLINE_OWNERS[spec.name] = {
        \\        token = my_token,
        \\        prev_sl = saved_prev,
        \\        cleanup_subs = cleanup_subs,
        \\        deactivate = deactivate_owned,
        \\      }
        \\      return {
        \\        deactivate = deactivate_owned,
        \\      }
        \\    end
        \\    function vw.deactivate()
        \\      local cur = _G.__VEX_STATUSLINE_OWNERS and _G.__VEX_STATUSLINE_OWNERS[spec.name]
        \\      if cur and cur.token == last_token and cur.deactivate then
        \\        cur.deactivate()
        \\      end
        \\    end
        \\  else
        \\    function vw.open(props)
        \\      if active_handle and active_handle.mounted then active_handle.close() end
        \\      local src_buf = vim.api.nvim_get_current_buf()
        \\      local src_win = vim.api.nvim_get_current_win()
        \\      _RT._source_buf = src_buf
        \\      _RT._source_win = src_win
        \\      local cfg = spec.host_configs or {}
        \\      local buf = vim.api.nvim_create_buf(false, true)
        \\      vim.bo[buf].buftype = "nofile"
        \\      vim.bo[buf].bufhidden = "wipe"
        \\      vim.bo[buf].swapfile = false
        \\      local ns = vim.api.nvim_create_namespace("VexView_" .. spec.name)
        \\      local win
        \\      local width = cfg.width or 60
        \\      local height = cfg.height or 12
        \\      if spec.host_kind == "panel" then
        \\        vim.cmd("botright split")
        \\        win = vim.api.nvim_get_current_win()
        \\        vim.api.nvim_win_set_buf(win, buf)
        \\        pcall(vim.api.nvim_win_set_height, win, height)
        \\      else
        \\        local cols = vim.o.columns
        \\        local lines_o = vim.o.lines
        \\        win = vim.api.nvim_open_win(buf, true, {
        \\          relative = "editor",
        \\          width = math.min(width, math.max(20, cols - 4)),
        \\          height = math.min(height, math.max(4, lines_o - 4)),
        \\          row = math.max(1, math.floor((lines_o - height) / 2)),
        \\          col = math.max(1, math.floor((cols - width) / 2)),
        \\          style = "minimal",
        \\          border = cfg.border or "rounded",
        \\        })
        \\      end
        \\      local handle = {
        \\        buf = buf,
        \\        win = win,
        \\        input_buf = nil,
        \\        input_win = nil,
        \\        mounted = true,
        \\        plan = nil,
        \\        unsubs = {},
        \\        timers = {},
        \\        debounce_timer = nil,
        \\        augroup = nil,
        \\        render_count = 0,
        \\      }
        \\      local rerender
        \\      local st = make_state(function() if handle.mounted then rerender() end end)
        \\      handle.state = st
        \\
        \\      local function sync_timers()
        \\        local uv = vim.uv or vim.loop
        \\        if not uv then return end
        \\        for i = 1, #spec.timers do
        \\          local td = spec.timers[i]
        \\          local active = td.when_fn == nil or td.when_fn(st) == true
        \\          local cur = handle.timers[td.name]
        \\          if active then
        \\            local delay = math.max(1, math.floor(td.delay_fn(st)))
        \\            if not cur then
        \\              local t = uv.new_timer()
        \\              handle.timers[td.name] = { handle = t, delay = delay }
        \\              t:start(delay, td.is_every and delay or 0, function()
        \\                vim.schedule(function()
        \\                  if not handle.mounted then return end
        \\                  if not td.is_every and handle.timers[td.name] then
        \\                    pcall(t.stop, t)
        \\                    pcall(t.close, t)
        \\                    handle.timers[td.name] = nil
        \\                  end
        \\                  td.action_fn(st)
        \\                end)
        \\              end)
        \\            end
        \\          elseif cur then
        \\            pcall(cur.handle.stop, cur.handle)
        \\            pcall(cur.handle.close, cur.handle)
        \\            handle.timers[td.name] = nil
        \\          end
        \\        end
        \\      end
        \\
        \\      local input_syncing = false
        \\      local function sync_input(plan)
        \\        local inp = plan.inputs[1]
        \\        if not inp then return end
        \\        handle.active_input = inp
        \\        if not handle.input_buf or not vim.api.nvim_buf_is_valid(handle.input_buf) then
        \\          local ibuf = vim.api.nvim_create_buf(false, true)
        \\          vim.bo[ibuf].buftype = "nofile"
        \\          vim.bo[ibuf].bufhidden = "wipe"
        \\          vim.bo[ibuf].swapfile = false
        \\          handle.input_buf = ibuf
        \\          local iwin = vim.api.nvim_open_win(ibuf, false, {
        \\            relative = "win",
        \\            win = win,
        \\            row = inp.line - 1,
        \\            col = 0,
        \\            width = vim.api.nvim_win_get_width(win),
        \\            height = 1,
        \\            style = "minimal",
        \\            zindex = 60,
        \\          })
        \\          handle.input_win = iwin
        \\          local igid = vim.api.nvim_create_augroup("VexInput_" .. spec.name .. "_" .. ibuf, { clear = true })
        \\          handle.input_augroup = igid
        \\          local function on_text()
        \\            if input_syncing or not handle.mounted or not vim.api.nvim_buf_is_valid(ibuf) then return end
        \\            local text = (vim.api.nvim_buf_get_lines(ibuf, 0, 1, false)[1]) or ""
        \\            local cur_inp = handle.active_input
        \\            if not cur_inp or not cur_inp.on_change then return end
        \\            local db = cur_inp.debounce or 0
        \\            local uv = vim.uv or vim.loop
        \\            if db > 0 and uv then
        \\              if not handle.debounce_timer then handle.debounce_timer = uv.new_timer() end
        \\              handle.debounce_pending = true
        \\              handle.debounce_timer:stop()
        \\              handle.debounce_timer:start(db, 0, function()
        \\                vim.schedule(function()
        \\                  handle.debounce_pending = false
        \\                  if handle.mounted and handle.active_input and handle.active_input.on_change then
        \\                    local latest = vim.api.nvim_buf_is_valid(ibuf) and (vim.api.nvim_buf_get_lines(ibuf, 0, 1, false)[1] or "") or text
        \\                    handle.last_synced_value = latest
        \\                    handle.active_input.on_change(latest)
        \\                  end
        \\                end)
        \\              end)
        \\            else
        \\              handle.last_synced_value = text
        \\              cur_inp.on_change(text)
        \\            end
        \\          end
        \\          vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { group = igid, buffer = ibuf, callback = on_text })
        \\          vim.keymap.set({ "n", "i" }, "<CR>", function()
        \\            if not handle.mounted or not vim.api.nvim_buf_is_valid(ibuf) then return end
        \\            local text = (vim.api.nvim_buf_get_lines(ibuf, 0, 1, false)[1]) or ""
        \\            if handle.active_input and handle.active_input.on_submit then
        \\              handle.active_input.on_submit(text)
        \\            end
        \\          end, { buffer = ibuf, silent = true })
        \\        end
        \\        if not handle.debounce_pending and handle.last_synced_value ~= inp.value then
        \\          handle.last_synced_value = inp.value
        \\          local cur_txt = (vim.api.nvim_buf_get_lines(handle.input_buf, 0, 1, false)[1]) or ""
        \\          if cur_txt ~= inp.value then
        \\            input_syncing = true
        \\            vim.api.nvim_buf_set_lines(handle.input_buf, 0, -1, false, { inp.value })
        \\            input_syncing = false
        \\          end
        \\        end
        \\      end
        \\
        \\      rerender = function()
        \\        if not handle.mounted then return end
        \\        if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then
        \\          handle.close()
        \\          return
        \\        end
        \\        local plan = project(st, props or {})
        \\        _patch_buffer(handle, ns, plan, spec.host_kind == "panel")
        \\        handle.render_count = handle.render_count + 1
        \\        sync_input(plan)
        \\        sync_timers()
        \\      end
        \\
        \\      function handle.activate_line(line_nr)
        \\        local ln = line_nr or (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_cursor(win)[1] or 1)
        \\        local p = handle.plan
        \\        if not p then return end
        \\        local afn = p._afn and p._afn[ln]
        \\        if afn then
        \\          afn(p._aarg[ln])
        \\          return
        \\        end
        \\        local fn = p.actions[ln]
        \\        if fn then fn() end
        \\      end
        \\
        \\      function handle.close()
        \\        if not handle.mounted then return end
        \\        handle.mounted = false
        \\        _set_viewport(handle, false)
        \\        if handle.debounce_timer then
        \\          pcall(handle.debounce_timer.stop, handle.debounce_timer)
        \\          pcall(handle.debounce_timer.close, handle.debounce_timer)
        \\          handle.debounce_timer = nil
        \\        end
        \\        for k, entry in pairs(handle.timers) do
        \\          pcall(entry.handle.stop, entry.handle)
        \\          pcall(entry.handle.close, entry.handle)
        \\          handle.timers[k] = nil
        \\        end
        \\        for i = 1, #handle.unsubs do pcall(handle.unsubs[i]) end
        \\        handle.unsubs = {}
        \\        if handle.augroup then pcall(vim.api.nvim_del_augroup_by_id, handle.augroup); handle.augroup = nil end
        \\        if handle.input_augroup then pcall(vim.api.nvim_del_augroup_by_id, handle.input_augroup); handle.input_augroup = nil end
        \\        if handle.input_win and vim.api.nvim_win_is_valid(handle.input_win) then pcall(vim.api.nvim_win_close, handle.input_win, true) end
        \\        if handle.input_buf and vim.api.nvim_buf_is_valid(handle.input_buf) then pcall(vim.api.nvim_buf_delete, handle.input_buf, { force = true }) end
        \\        if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
        \\        if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
        \\        if _RT._source_buf == src_buf then _RT._source_buf = nil end
        \\        if _RT._source_win == src_win then _RT._source_win = nil end
        \\        if active_handle == handle then active_handle = nil end
        \\      end
        \\
        \\      for i = 1, #spec.store_deps do
        \\        local dep = mod_tbl[spec.store_deps[i].name]
        \\        if dep and dep.subscribe then
        \\          handle.unsubs[#handle.unsubs + 1] = dep.subscribe(function()
        \\            if handle.mounted then rerender() end
        \\          end, spec.store_deps[i].mask)
        \\        end
        \\      end
        \\      local gid = vim.api.nvim_create_augroup("VexView_" .. spec.name .. "_" .. buf, { clear = true })
        \\      handle.augroup = gid
        \\      vim.api.nvim_create_autocmd("WinClosed", {
        \\        group = gid,
        \\        pattern = tostring(win),
        \\        once = true,
        \\        callback = function() handle.close() end,
        \\      })
        \\      vim.api.nvim_create_autocmd("BufWipeout", {
        \\        group = gid,
        \\        buffer = buf,
        \\        once = true,
        \\        callback = function() handle.close() end,
        \\      })
        \\      if spec.editor_deps.buffer or spec.editor_deps.diagnostics or spec.editor_deps.cursor or spec.editor_deps.mode then
        \\        local on_ed = function() if handle.mounted then rerender() end end
        \\        if spec.editor_deps.diagnostics then
        \\          vim.api.nvim_create_autocmd("DiagnosticChanged", { group = gid, callback = on_ed })
        \\        end
        \\        if spec.editor_deps.buffer then
        \\          vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost" }, { group = gid, callback = on_ed })
        \\        end
        \\      end
        \\
        \\      vim.keymap.set("n", "<CR>", function() handle.activate_line() end, { buffer = buf, silent = true })
        \\      vim.keymap.set("n", "q", function() handle.close() end, { buffer = buf, silent = true })
        \\      vim.keymap.set("n", "<Esc>", function() handle.close() end, { buffer = buf, silent = true })
        \\
        \\      active_handle = handle
        \\      rerender()
        \\      return handle
        \\    end
        \\
        \\    function vw.activate()
        \\      local cfg = spec.host_configs or {}
        \\      _G.__VEX_POPUP_OWNERS = _G.__VEX_POPUP_OWNERS or {}
        \\      local owners = _G.__VEX_POPUP_OWNERS
        \\      local previous = owners[spec.name]
        \\      if previous then previous.deactivate() end
        \\      local owner = {}
        \\      if cfg.key then
        \\        vim.keymap.set("n", cfg.key, function() vw.open() end, { desc = "Open " .. spec.name })
        \\      end
        \\      if cfg.command then
        \\        vim.api.nvim_create_user_command(cfg.command, function() vw.open() end, {})
        \\      end
        \\      function owner.deactivate()
        \\        if owners[spec.name] ~= owner then return end
        \\        owners[spec.name] = nil
        \\        if active_handle then active_handle.close() end
        \\        if cfg.key then pcall(vim.keymap.del, "n", cfg.key) end
        \\        if cfg.command then pcall(vim.api.nvim_del_user_command, cfg.command) end
        \\      end
        \\      owners[spec.name] = owner
        \\      return owner
        \\    end
        \\  end
        \\  return vw
        \\end
        \\
    );
}

fn writeHost(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\local _HOST_SEQ = 0
        \\local _PANE_HL_LOADED = false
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
        \\local _PANE_WIN_OPT_KEYS = {
        \\  winbar = true,
        \\  winfixheight = true,
        \\  winpinned = true,
        \\  smoothscroll = true,
        \\  wrap = true,
        \\  cursorline = true,
        \\  linebreak = true,
        \\  breakindent = true,
        \\  breakindentopt = true,
        \\  list = true,
        \\  conceallevel = true,
        \\  concealcursor = true,
        \\  fillchars = true,
        \\  statuscolumn = true,
        \\  number = true,
        \\  relativenumber = true,
        \\  signcolumn = true,
        \\  winhl = true,
        \\}
        \\local _PANE_BUF_OPT_KEYS = {
        \\  buftype = true,
        \\  swapfile = true,
        \\  buflisted = true,
        \\  bufhidden = true,
        \\  filetype = true,
        \\}
        \\local _PANE_PLOT_KEYS = {
        \\  relative = true,
        \\  split = true,
        \\  win = true,
        \\  bufpos = true,
        \\  anchor = true,
        \\  row = true,
        \\  col = true,
        \\  width = true,
        \\  height = true,
        \\  border = true,
        \\  focus = true,
        \\  focusable = true,
        \\  zindex = true,
        \\}
        \\
        \\local function _host_resolve_dim(value, total)
        \\  if type(value) == "number" then return math.floor(value) end
        \\  if type(value) ~= "string" then return nil end
        \\  local pct = value:match("^(%d+)vw$") or value:match("^(%d+)vh$") or value:match("^(%d+)%%$")
        \\  if pct then return math.floor(total * tonumber(pct) / 100) end
        \\  local n = tonumber(value)
        \\  return n and math.floor(n) or nil
        \\end
        \\
        \\local function _host_convert_dim(value, parent_dim)
        \\  if value == nil then return nil end
        \\  if type(value) == "number" then return math.floor(value) end
        \\  if type(value) == "string" then
        \\    local pct = value:match("^(.-)%%$")
        \\    if pct then
        \\      local n = tonumber(pct)
        \\      if n and parent_dim then return math.floor((n / 100) * parent_dim) end
        \\    end
        \\    if value:sub(-2) == "vh" then
        \\      local n = tonumber(value:sub(1, -3))
        \\      if n then return math.floor((n / 100) * vim.o.lines) end
        \\    end
        \\    if value:sub(-2) == "vw" then
        \\      local n = tonumber(value:sub(1, -3))
        \\      if n then return math.floor((n / 100) * vim.o.columns) end
        \\    end
        \\    local n = tonumber(value)
        \\    if n then return math.floor(n) end
        \\  end
        \\  return nil
        \\end
        \\
        \\local function _host_apply_constraints(value, min_val, max_val, parent_dim)
        \\  if not value then return value end
        \\  local res = value
        \\  if min_val ~= nil then
        \\    local mn = _host_convert_dim(min_val, parent_dim)
        \\    if mn and res < mn then res = mn end
        \\  end
        \\  if max_val ~= nil then
        \\    local mx = _host_convert_dim(max_val, parent_dim)
        \\    if mx and res > mx then res = mx end
        \\  end
        \\  return res
        \\end
        \\
        \\local function _host_anchor_pos(parent, anchor, child_w, child_h, offset)
        \\  local row_off = (type(offset) == "table" and offset.row) or 0
        \\  local col_off = (type(offset) == "table" and offset.col) or 0
        \\  local vertical = "center"
        \\  if anchor:find("top", 1, true) then
        \\    vertical = "top"
        \\  elseif anchor:find("bottom", 1, true) then
        \\    vertical = "bottom"
        \\  end
        \\  local horizontal = "center"
        \\  if anchor:find("left", 1, true) then
        \\    horizontal = "left"
        \\  elseif anchor:find("right", 1, true) then
        \\    horizontal = "right"
        \\  end
        \\  local row, col
        \\  if vertical == "top" then
        \\    row = parent.row + row_off
        \\  elseif vertical == "bottom" then
        \\    row = parent.row + parent.height - child_h - row_off
        \\  else
        \\    row = parent.row + math.floor((parent.height - child_h) / 2) + row_off
        \\  end
        \\  if horizontal == "left" then
        \\    col = parent.col + col_off
        \\  elseif horizontal == "right" then
        \\    col = parent.col + parent.width - child_w - col_off
        \\  else
        \\    col = parent.col + math.floor((parent.width - child_w) / 2) + col_off
        \\  end
        \\  return row, col
        \\end
        \\
        \\local function _host_apply_win_opts(win, spec)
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
        \\local function _host_build_win_cfg(spec, line_count)
        \\  local cols = vim.o.columns
        \\  local rows = vim.o.lines
        \\  local width = _host_resolve_dim(spec.width, cols) or math.floor(cols * 0.7)
        \\  local height = _host_resolve_dim(spec.height, rows) or math.min(math.max(line_count, 1), math.floor(rows * 0.7))
        \\  if spec.max_height then height = math.min(height, spec.max_height) end
        \\  local cfg = {
        \\    relative = spec.relative or (spec.win and "win" or "editor"),
        \\    width = math.max(10, width),
        \\    height = math.max(1, height),
        \\    style = spec.style or "minimal",
        \\    border = spec.border or "rounded",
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
        \\local function _host_open_window(buf, spec, line_count)
        \\  if not spec then return nil end
        \\  local mode = spec.mode or "popup"
        \\  if mode == "split" then
        \\    local height = _host_resolve_dim(spec.height, vim.o.lines) or math.min(math.max(line_count, 1), spec.max_height or 15)
        \\    vim.cmd("botright " .. tostring(math.max(1, height)) .. "split")
        \\    local win = vim.api.nvim_get_current_win()
        \\    vim.api.nvim_win_set_buf(win, buf)
        \\    _host_apply_win_opts(win, spec)
        \\    return win
        \\  end
        \\  local cfg = _host_build_win_cfg(spec, line_count)
        \\  local enter = spec.enter ~= false and spec.focus ~= false and cfg.focusable
        \\  local win = vim.api.nvim_open_win(buf, enter, cfg)
        \\  _host_apply_win_opts(win, spec)
        \\  return win
        \\end
        \\
        \\local function _mount_plan_window(initial_plan, opts)
        \\  opts = opts or {}
        \\  if not _PANE_HL_LOADED then
        \\    _PANE_HL_LOADED = true
        \\    pcall(require, "ui.hl")
        \\  end
        \\  _HOST_SEQ = _HOST_SEQ + 1
        \\  local seq = _HOST_SEQ
        \\  local ns = vim.api.nvim_create_namespace("vex_plan_" .. tostring(seq))
        \\  local ov_ns = vim.api.nvim_create_namespace("vex_plan_ov_" .. tostring(seq))
        \\  local buf = vim.api.nvim_create_buf(false, true)
        \\  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
        \\  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
        \\  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
        \\  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
        \\  if opts.filetype and opts.filetype ~= "" then
        \\    pcall(vim.api.nvim_set_option_value, "filetype", opts.filetype, { buf = buf })
        \\  end
        \\
        \\  local function paint_plan(plan)
        \\    if not vim.api.nvim_buf_is_valid(buf) then return end
        \\    local lines = (plan and plan.lines) or { "" }
        \\    if #lines == 0 then lines = { "" } end
        \\    vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
        \\    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        \\    vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
        \\    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
        \\    for _, sp in ipairs((plan and plan.spans) or {}) do
        \\      if sp.hl and sp.hl ~= "" and sp.col_end > sp.col_start then
        \\        pcall(vim.api.nvim_buf_set_extmark, buf, ns, sp.line - 1, sp.col_start, {
        \\          end_col = sp.col_end,
        \\          hl_group = sp.hl,
        \\        })
        \\      end
        \\    end
        \\  end
        \\
        \\  paint_plan(initial_plan)
        \\  local init_lines = (initial_plan and initial_plan.lines) or { "" }
        \\  local win = _host_open_window(buf, opts.window or { mode = "popup" }, #init_lines)
        \\  local ttl_timer = nil
        \\  local augroup = vim.api.nvim_create_augroup("VexPlanWin_" .. tostring(seq), { clear = true })
        \\
        \\  local handle = {
        \\    bufnr = buf,
        \\    buf = buf,
        \\    win = win,
        \\    plan = initial_plan,
        \\    unmounted = false,
        \\  }
        \\
        \\  local function stop_ttl()
        \\    if ttl_timer then
        \\      if not ttl_timer:is_closing() then
        \\        ttl_timer:stop()
        \\        ttl_timer:close()
        \\      end
        \\      ttl_timer = nil
        \\    end
        \\  end
        \\
        \\  local function arm_ttl(ms)
        \\    stop_ttl()
        \\    if type(ms) == "number" and ms > 0 and not handle.unmounted then
        \\      local t = vim.uv.new_timer()
        \\      ttl_timer = t
        \\      t:start(ms, 0, function()
        \\        if not t:is_closing() then t:close() end
        \\        if ttl_timer == t then ttl_timer = nil end
        \\        vim.schedule(function()
        \\          if not handle.unmounted then handle:unmount() end
        \\        end)
        \\      end)
        \\    end
        \\  end
        \\
        \\  function handle:get_bufnr()
        \\    return buf
        \\  end
        \\
        \\  function handle:get_buffer()
        \\    return require("core.editor.Buffer")(buf)
        \\  end
        \\
        \\  function handle:get_window()
        \\    return win and require("core.editor.Window")(win) or nil
        \\  end
        \\
        \\  function handle:get_lines()
        \\    if not vim.api.nvim_buf_is_valid(buf) then return {} end
        \\    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        \\  end
        \\
        \\  function handle:bind_keys(mappings)
        \\    if not vim.api.nvim_buf_is_valid(buf) then return self end
        \\    for lhs, spec in pairs(mappings or {}) do
        \\      if type(spec) == "function" then
        \\        vim.keymap.set("n", lhs, spec, { buffer = buf, silent = true, nowait = true })
        \\      elseif type(spec) == "table" and type(spec[1]) == "function" then
        \\        vim.keymap.set("n", lhs, spec[1], { buffer = buf, silent = true, nowait = true, desc = spec.desc or "" })
        \\      elseif type(spec) == "string" then
        \\        vim.keymap.set("n", lhs, function()
        \\          if not handle.unmounted then handle:dispatch(spec) end
        \\        end, { buffer = buf, silent = true, nowait = true })
        \\      end
        \\    end
        \\    return self
        \\  end
        \\
        \\  function handle:is_valid()
        \\    if self.unmounted then return false end
        \\    if not vim.api.nvim_buf_is_valid(buf) then return false end
        \\    if win ~= nil and not vim.api.nvim_win_is_valid(win) then return false end
        \\    return true
        \\  end
        \\
        \\  function handle:is_destroyed()
        \\    return not self:is_valid()
        \\  end
        \\
        \\  function handle:focus()
        \\    if win and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_set_current_win, win) end
        \\    return self
        \\  end
        \\
        \\  function handle:is_focused()
        \\    return win ~= nil and vim.api.nvim_win_is_valid(win) and vim.api.nvim_get_current_win() == win
        \\  end
        \\
        \\  function handle:get_lnum()
        \\    if win and vim.api.nvim_win_is_valid(win) then
        \\      return vim.api.nvim_win_get_cursor(win)[1]
        \\    end
        \\    return 1
        \\  end
        \\
        \\  function handle:set_lnum(lnum)
        \\    if win and vim.api.nvim_win_is_valid(win) then
        \\      local count = vim.api.nvim_buf_line_count(buf)
        \\      local clamped = math.max(1, math.min(lnum, count))
        \\      pcall(vim.api.nvim_win_set_cursor, win, { clamped, 0 })
        \\    end
        \\    return self
        \\  end
        \\
        \\  function handle:set_config(cfg)
        \\    if win and vim.api.nvim_win_is_valid(win) and type(cfg) == "table" then
        \\      local cur = vim.api.nvim_win_get_config(win)
        \\      local merged = {}
        \\      for k, v in pairs(cur) do merged[k] = v end
        \\      for k, v in pairs(cfg) do merged[k] = v end
        \\      pcall(vim.api.nvim_win_set_config, win, merged)
        \\    end
        \\    return self
        \\  end
        \\
        \\  function handle:set_size(w_val, h_val)
        \\    if not (win and vim.api.nvim_win_is_valid(win)) then return self end
        \\    local cur = vim.api.nvim_win_get_config(win)
        \\    if cur.relative == "" then
        \\      if h_val then pcall(vim.api.nvim_win_set_height, win, math.max(1, math.floor(h_val))) end
        \\      if w_val then pcall(vim.api.nvim_win_set_width, win, math.max(1, math.floor(w_val))) end
        \\      return self
        \\    end
        \\    local width = w_val and math.max(10, math.floor(w_val)) or cur.width
        \\    local height = h_val and math.max(1, math.floor(h_val)) or cur.height
        \\    cur.width = width
        \\    cur.height = height
        \\    if cur.relative == "editor" then
        \\      cur.row = math.floor((vim.o.lines - height) / 2)
        \\      cur.col = math.floor((vim.o.columns - width) / 2)
        \\    end
        \\    pcall(vim.api.nvim_win_set_config, win, cur)
        \\    return self
        \\  end
        \\
        \\  function handle:set_overlay(row, col, texts)
        \\    if not vim.api.nvim_buf_is_valid(buf) then return self end
        \\    vim.api.nvim_buf_clear_namespace(buf, ov_ns, 0, -1)
        \\    if texts then
        \\      pcall(vim.api.nvim_buf_set_extmark, buf, ov_ns, row, col, {
        \\        virt_text = texts,
        \\        virt_text_pos = "overlay",
        \\      })
        \\    end
        \\    return self
        \\  end
        \\
        \\  function handle:dispatch(event_name, row)
        \\    local p = self.plan
        \\    if not (p and p.hits) then return false end
        \\    local target_row = row ~= nil and row or (self:get_lnum() - 1)
        \\    for _, hit in ipairs(p.hits) do
        \\      if hit.row == target_row and (hit.trigger == nil or hit.trigger == "" or hit.trigger == event_name) then
        \\        if type(opts.on_hit) == "function" then opts.on_hit(hit, event_name) end
        \\        return true
        \\      end
        \\    end
        \\    return false
        \\  end
        \\
        \\  function handle:update(new_plan, new_ttl_ms)
        \\    self.plan = new_plan
        \\    paint_plan(new_plan)
        \\    if new_ttl_ms ~= nil then arm_ttl(new_ttl_ms) end
        \\    return self
        \\  end
        \\
        \\  function handle:unmount()
        \\    if self.unmounted then return end
        \\    self.unmounted = true
        \\    stop_ttl()
        \\    if augroup then
        \\      pcall(vim.api.nvim_del_augroup_by_id, augroup)
        \\      augroup = nil
        \\    end
        \\    if win and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
        \\    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
        \\    if type(opts.on_close) == "function" then opts.on_close(self) end
        \\  end
        \\
        \\  function handle:destroy()
        \\    self:unmount()
        \\  end
        \\
        \\  for _, kspec in ipairs(opts.keys or {}) do
        \\    if kspec.lhs and kspec.lhs ~= "" then
        \\      vim.keymap.set("n", kspec.lhs, function()
        \\        if handle.unmounted then return end
        \\        if type(kspec.fn) == "function" then
        \\          kspec.fn(handle)
        \\        elseif kspec.event then
        \\          handle:dispatch(kspec.event)
        \\        end
        \\      end, { buffer = buf, silent = true, nowait = true, desc = kspec.desc or "" })
        \\    end
        \\  end
        \\
        \\  if win and vim.api.nvim_win_is_valid(win) then
        \\    vim.api.nvim_create_autocmd("WinClosed", {
        \\      group = augroup,
        \\      pattern = tostring(win),
        \\      once = true,
        \\      callback = function() handle:unmount() end,
        \\    })
        \\  end
        \\  vim.api.nvim_create_autocmd("BufWipeout", {
        \\    group = augroup,
        \\    buffer = buf,
        \\    once = true,
        \\    callback = function() handle:unmount() end,
        \\  })
        \\
        \\  if opts.ttl_ms then arm_ttl(opts.ttl_ms) end
        \\  return handle
        \\end
        \\
        \\local _PANE_METHODS = {}
        \\local _PANE_MT = { __index = _PANE_METHODS }
        \\
        \\function _PANE_METHODS:_is_float()
        \\  local mode = self._config.window_mode
        \\  return mode == "floating" or mode == "popup" or mode == "lens"
        \\end
        \\
        \\function _PANE_METHODS:_is_split()
        \\  local plot = self._win_plot or {}
        \\  return not self:_is_float() and (plot.relative or "") == ""
        \\end
        \\
        \\function _PANE_METHODS:_resolve_surface()
        \\  local Backdrop = require("ui.pixel.Backdrop")
        \\  if not self._surface_prop or not Backdrop.available() then return nil end
        \\  if not self:_is_float() and not self:_is_split() then return nil end
        \\  return require("ui.pixel.surface").resolve(self._surface_prop)
        \\end
        \\
        \\function _PANE_METHODS:_build_window_options()
        \\  local options = self._config.win_options
        \\  if not self._surface then return options end
        \\  local object = require("core.utils.object")
        \\  local surface = require("ui.pixel.surface")
        \\  if self:_is_float() then return object.extend(options, { winhl = surface.winhl(options.winhl) }) end
        \\  local list = require("core.utils.list")
        \\  local extra = {}
        \\  if options.winbar and options.winbar ~= "" then
        \\    for _, group in ipairs(surface.winbar_groups) do
        \\      extra[#extra + 1] = group .. ":" .. group
        \\    end
        \\  end
        \\  local winhl = table.concat(list.extend({ options.winhl or "" }, extra), ",")
        \\  return object.extend(options, { winhl = surface.winhl(winhl), statuscolumn = " " })
        \\end
        \\
        \\function _PANE_METHODS:_apply_win_options()
        \\  if not self._window or not self._window:is_valid() then return self end
        \\  for key, value in pairs(self:_build_window_options()) do
        \\    self._window:set_option(key, value)
        \\  end
        \\  return self
        \\end
        \\
        \\function _PANE_METHODS:_mount_backdrop()
        \\  if not self._surface then return self end
        \\  local Backdrop = require("ui.pixel.Backdrop")
        \\  local surface = require("ui.pixel.surface")
        \\  local card = self._surface
        \\  local window = self._window
        \\  self._backdrop = Backdrop({
        \\    window = window,
        \\    key = card.focus and function()
        \\      return tostring(window:is_focused())
        \\    end or nil,
        \\    draw = function(bitmap, size)
        \\      surface.draw(bitmap, size, card, window:is_focused())
        \\    end,
        \\  })
        \\  self._backdrop:refresh()
        \\  return self
        \\end
        \\
        \\function _PANE_METHODS:_destroy_backdrop()
        \\  if self._backdrop then self._backdrop:destroy() end
        \\  self._backdrop = nil
        \\  return self
        \\end
        \\
        \\function _PANE_METHODS:_refresh_backdrop()
        \\  if self._backdrop then self._backdrop:refresh() end
        \\  return self
        \\end
        \\
        \\function _PANE_METHODS:is_mounted() return self._mounted end
        \\function _PANE_METHODS:is_valid()
        \\  return self._mounted and self._buffer and self._buffer:is_valid() and self._window and self._window:is_valid()
        \\end
        \\function _PANE_METHODS:set_window_mode(mode) self._config.window_mode = mode; return self end
        \\function _PANE_METHODS:apply_layout(win_plot)
        \\  local Window = require("core.editor.Window")
        \\  local object = require("core.utils.object")
        \\  local border = self._win_plot and self._win_plot.border
        \\  local slot = win_plot.slot
        \\  win_plot = object.assign({}, win_plot)
        \\  win_plot.slot = nil
        \\  if slot and border and win_plot.width and win_plot.height then
        \\    local bounds = Window.border_sides(border)
        \\    win_plot.width = math.max(1, win_plot.width - bounds.left - bounds.right)
        \\    win_plot.height = math.max(1, win_plot.height - bounds.top - bounds.bottom)
        \\  end
        \\  local focusable = self._win_plot and self._win_plot.focusable
        \\  self._win_plot = object.assign(self._win_plot or {}, win_plot)
        \\  if focusable ~= nil then self._win_plot.focusable = focusable end
        \\  return self
        \\end
        \\function _PANE_METHODS:mount()
        \\  if self._mounted then return self end
        \\  local Buffer = require("core.editor.Buffer")
        \\  local Window = require("core.editor.Window")
        \\  local object = require("core.utils.object")
        \\  local surface = require("ui.pixel.surface")
        \\  self._buffer = Buffer():create()
        \\  self._buffer:assign_options(self._config.buf_options)
        \\  local win_plot = object.assign({}, self._win_plot or {})
        \\  local window_mode = self._config.window_mode or "popup"
        \\  if win_plot.width then win_plot.width = _host_resolve_dim(win_plot.width, Window.screen_width()) end
        \\  if win_plot.height then win_plot.height = _host_resolve_dim(win_plot.height, Window.screen_height()) end
        \\  if (window_mode == "screen" or window_mode == "split") and not win_plot.split then
        \\    win_plot = object.extend(win_plot, { win_options = self._config.win_options })
        \\    win_plot.mode = window_mode
        \\  elseif window_mode == "split" and win_plot.split then
        \\    win_plot.mode = "popup"
        \\  else
        \\    win_plot.mode = window_mode
        \\  end
        \\  self._surface = self:_resolve_surface()
        \\  if self._surface and self:_is_float() then win_plot.border = surface.window_border(self._surface) end
        \\  self._window = Window:open(self._buffer, win_plot)
        \\  self:_apply_win_options()
        \\  self:_mount_backdrop()
        \\  self._mounted = true
        \\  return self
        \\end
        \\function _PANE_METHODS:forget()
        \\  if not self._mounted then return self end
        \\  self:_destroy_backdrop()
        \\  if self._window and self._window:is_valid() then self._window:close() end
        \\  self._window, self._buffer, self._surface = nil, nil, nil
        \\  self._mounted = false
        \\  return self
        \\end
        \\function _PANE_METHODS:unmount()
        \\  if not self._mounted then return self end
        \\  local buffer = self._buffer
        \\  self:forget()
        \\  if buffer and buffer:is_valid() then buffer:delete({ force = true }) end
        \\  return self
        \\end
        \\function _PANE_METHODS:get_buffer() return self._buffer end
        \\function _PANE_METHODS:get_window() return self._window end
        \\function _PANE_METHODS:get_lines() return self:is_valid() and self._buffer:get_lines() or {} end
        \\function _PANE_METHODS:set_lines(lines) if self:is_valid() then self._buffer:set_lines(lines) end; return self end
        \\function _PANE_METHODS:set_text(row, col, text, end_row, end_col)
        \\  if self:is_valid() then self._buffer:set_text(row, col, text, end_row, end_col) end
        \\  return self
        \\end
        \\function _PANE_METHODS:get_line_count() return self:is_valid() and self._buffer:get_line_count() or 0 end
        \\function _PANE_METHODS:get_cursor() return self:is_valid() and self._window:get_cursor() or { 1, 0 } end
        \\function _PANE_METHODS:set_cursor(cursor) if self:is_valid() then self._window:set_cursor(cursor) end; return self end
        \\function _PANE_METHODS:get_lnum() return self:is_valid() and self._window:get_lnum() or 1 end
        \\function _PANE_METHODS:set_lnum(lnum) if self:is_valid() then self._window:set_lnum(lnum) end; return self end
        \\function _PANE_METHODS:scroll_to(placement, offset) if self:is_valid() then self._window:scroll_to(placement, offset) end; return self end
        \\function _PANE_METHODS:get_width() return self:is_valid() and self._window:get_width() or 0 end
        \\function _PANE_METHODS:set_width(w_val) if self:is_valid() then self._window:set_width(w_val); self:_refresh_backdrop() end; return self end
        \\function _PANE_METHODS:get_height() return self:is_valid() and self._window:get_height() or 0 end
        \\function _PANE_METHODS:set_height(h_val) if self:is_valid() then self._window:set_height(h_val); self:_refresh_backdrop() end; return self end
        \\function _PANE_METHODS:focus() if self:is_valid() then self._window:focus() end; return self end
        \\function _PANE_METHODS:is_focused() return self:is_valid() and self._window:is_focused() or false end
        \\function _PANE_METHODS:start_insert() if self:is_valid() then self._window:start_insert() end; return self end
        \\function _PANE_METHODS:stop_insert() if self:is_valid() then require("core.editor.Window").stop_insert() end; return self end
        \\function _PANE_METHODS:set_name(name) if self:is_valid() then self._buffer:set_name(name) end; return self end
        \\function _PANE_METHODS:set_filetype(ft)
        \\  if self:is_valid() then self._buffer:set_option("filetype", ft); self._buffer:set_option("syntax", ft) end
        \\  return self
        \\end
        \\function _PANE_METHODS:set_footer(footer)
        \\  if not self:is_valid() then return self end
        \\  local config = self._window:get_config()
        \\  if config.relative == "" or not config.border or config.border == "none" then return self end
        \\  config.footer = type(footer) == "string" and { { footer, "UiMuted" } } or footer
        \\  config.footer_pos = "center"
        \\  self._window:set_config(config)
        \\  self:_refresh_backdrop()
        \\  return self
        \\end
        \\function _PANE_METHODS:set_buf_option(k, v) if self:is_valid() then self._buffer:set_option(k, v) end; return self end
        \\function _PANE_METHODS:set_buf_var(k, v) if self:is_valid() then self._buffer:set_var(k, v) end; return self end
        \\function _PANE_METHODS:set_win_option(k, v) if self:is_valid() then self._window:set_option(k, v) end; return self end
        \\function _PANE_METHODS:set_config(config)
        \\  if not self:is_valid() then return self end
        \\  if self._surface and self:_is_float() then
        \\    local object = require("core.utils.object")
        \\    local surface = require("ui.pixel.surface")
        \\    config = object.extend(config, { border = surface.window_border(self._surface) })
        \\  end
        \\  self._window:set_config(config)
        \\  self:_refresh_backdrop()
        \\  return self
        \\end
        \\function _PANE_METHODS:place_extmark_text(o) return self:is_valid() and self._buffer:place_extmark_text(o) or nil end
        \\function _PANE_METHODS:place_extmark_highlight(o) return self:is_valid() and self._buffer:place_extmark_highlight(o) or nil end
        \\function _PANE_METHODS:place_extmark_virt_lines(o) return self:is_valid() and self._buffer:place_extmark_virt_lines(o) or nil end
        \\function _PANE_METHODS:clear_extmarks() if self:is_valid() then self._buffer:clear_extmarks() end; return self end
        \\function _PANE_METHODS:clear_extmark_texts() if self:is_valid() then self._buffer:clear_extmark_texts() end; return self end
        \\function _PANE_METHODS:clear_extmark_highlights(f, t) if self:is_valid() then self._buffer:clear_extmark_highlights(f, t) end; return self end
        \\function _PANE_METHODS:set_keymap(opts_or_mode, callback_or_key, handler, desc)
        \\  if not self:is_valid() then return self end
        \\  local event = require("core.event")
        \\  if type(opts_or_mode) == "table" then
        \\    self._buffer:set_keymap(opts_or_mode, opts_or_mode.expr and callback_or_key or event.async(callback_or_key))
        \\  else
        \\    self._buffer:set_keymap({ mode = opts_or_mode, key = callback_or_key, desc = desc or "" }, event.async(handler))
        \\  end
        \\  return self
        \\end
        \\function _PANE_METHODS:on_event(ev, cb) if self:is_valid() then self._buffer:on(ev, cb) end; return self end
        \\function _PANE_METHODS:on_click(clicks, o)
        \\  if not self:is_valid() then return function() end end
        \\  local mouse = require("core.editor.mouse")
        \\  local object = require("core.utils.object")
        \\  return mouse.attach(self._buffer, object.extend(o or {}, { clicks = clicks }))
        \\end
        \\function _PANE_METHODS:attach_to_changes(o) if self:is_valid() then self._buffer:attach_to_changes(o) end; return self end
        \\
        \\local function _create_pane(props)
        \\  props = props or {}
        \\  if not _PANE_HL_LOADED then
        \\    _PANE_HL_LOADED = true
        \\    require("ui.hl")
        \\  end
        \\  local object = require("core.utils.object")
        \\  return setmetatable({
        \\    _buffer = nil,
        \\    _window = nil,
        \\    _mounted = false,
        \\    _surface_prop = props.surface,
        \\    _surface = nil,
        \\    _backdrop = nil,
        \\    _win_plot = object.assign({}, props.win_plot or {}),
        \\    _config = {
        \\      window_mode = props.window_mode,
        \\      buf_options = props.buf_options or { modifiable = false, buflisted = false, bufhidden = "wipe" },
        \\      win_options = props.win_options or { winhl = "Normal:UiNormal", signcolumn = "auto", wrap = false, number = false, cursorline = false },
        \\    },
        \\  }, _PANE_MT)
        \\end
        \\
        \\local function _pane_merge_plot(dst, src)
        \\  if type(src) ~= "table" then return dst end
        \\  if src.relative ~= nil then
        \\    dst.split = nil
        \\  elseif src.split ~= nil then
        \\    dst.relative = nil; dst.bufpos = nil; dst.row = nil; dst.col = nil
        \\    dst.anchor = nil; dst.border = nil; dst.style = nil; dst.zindex = nil
        \\  end
        \\  for k, v in pairs(src) do dst[k] = v end
        \\  return dst
        \\end
        \\
        \\local function _pane_build_opts(node, extra_buf_opts, extra_win_opts)
        \\  local buf_opts = { buflisted = false, bufhidden = "wipe" }
        \\  if type(node.buf_options) == "table" then for k, v in pairs(node.buf_options) do buf_opts[k] = v end end
        \\  for k in pairs(_PANE_BUF_OPT_KEYS) do if node[k] ~= nil then buf_opts[k] = node[k] end end
        \\  if node.editable ~= nil then buf_opts.modifiable = node.editable == true end
        \\  if node.modifiable ~= nil then buf_opts.modifiable = node.modifiable == true end
        \\  if type(extra_buf_opts) == "table" then for k, v in pairs(extra_buf_opts) do buf_opts[k] = v end end
        \\  if buf_opts.modifiable == nil then buf_opts.modifiable = buf_opts.buftype == "acwrite" end
        \\  local win_opts = { winhl = "Normal:UiNormal", wrap = false, number = false, relativenumber = false, cursorline = false }
        \\  if type(node.win_options) == "table" then for k, v in pairs(node.win_options) do win_opts[k] = v end end
        \\  for k in pairs(_PANE_WIN_OPT_KEYS) do if node[k] ~= nil then win_opts[k] = node[k] end end
        \\  if type(extra_win_opts) == "table" then for k, v in pairs(extra_win_opts) do win_opts[k] = v end end
        \\  return buf_opts, win_opts
        \\end
        \\
        \\local function _pane_mount_direct(spec, node, opts, panes, pane_list)
        \\  local buf_opts, win_opts = _pane_build_opts(node, opts.buf_options, opts.win_options)
        \\  local plot = {}
        \\  local spec_plot = {}
        \\  for k in pairs(_PANE_PLOT_KEYS) do if spec[k] ~= nil then spec_plot[k] = spec[k] end end
        \\  _pane_merge_plot(plot, spec_plot)
        \\  local node_plot = {}
        \\  for k in pairs(_PANE_PLOT_KEYS) do if node[k] ~= nil then node_plot[k] = node[k] end end
        \\  _pane_merge_plot(plot, node_plot)
        \\  if type(node.win_plot) == "table" then _pane_merge_plot(plot, node.win_plot) end
        \\  if type(spec.win_plot) == "table" then _pane_merge_plot(plot, spec.win_plot) end
        \\  if type(opts.win_plot) == "table" then _pane_merge_plot(plot, opts.win_plot) end
        \\  local window_mode = spec.window_mode or spec.mode
        \\  if node.window_mode ~= nil then window_mode = node.window_mode end
        \\  if node.mode ~= nil then window_mode = node.mode end
        \\  if opts.mode ~= nil then window_mode = opts.mode end
        \\  if opts.window_mode ~= nil then window_mode = opts.window_mode end
        \\  if plot.split ~= nil then
        \\    window_mode = "split"
        \\  elseif plot.relative ~= nil and plot.relative ~= "" then
        \\    if window_mode == nil or window_mode == "split" or window_mode == "screen" then window_mode = "floating" end
        \\  end
        \\  local pane_surface = node.surface
        \\  if pane_surface == nil and spec.surface ~= nil then pane_surface = spec.surface end
        \\  if opts.surface ~= nil then pane_surface = opts.surface end
        \\  if pane_surface == false then pane_surface = nil end
        \\  local pane = _create_pane({ buf_options = buf_opts, win_options = win_opts, win_plot = plot, window_mode = window_mode, surface = pane_surface })
        \\  pane:mount()
        \\  if node.id ~= nil then panes[node.id] = pane end
        \\  pane_list[#pane_list + 1] = pane
        \\  if node.focus or plot.focus then pane:focus() end
        \\end
        \\
        \\local function _pane_mount_node(node, bounds, mode, zindex, panes, pane_list, slotted, single_opts)
        \\  if not node then return end
        \\  if node.kind == "pane" then
        \\    local buf_opts, win_opts = _pane_build_opts(node, single_opts and single_opts.buf_options or nil, single_opts and single_opts.win_options or nil)
        \\    local init_plot = {}
        \\    if node.focusable ~= nil then init_plot.focusable = node.focusable end
        \\    if node.border ~= nil then init_plot.border = node.border end
        \\    local pane_surface = node.surface
        \\    if single_opts and single_opts.surface ~= nil then pane_surface = single_opts.surface end
        \\    if pane_surface == false then pane_surface = nil end
        \\    local pane = _create_pane({ buf_options = buf_opts, win_options = win_opts, win_plot = init_plot, surface = pane_surface })
        \\    pane:set_window_mode(mode)
        \\    pane:apply_layout({
        \\      relative = "editor",
        \\      row = bounds.row,
        \\      col = bounds.col,
        \\      width = math.max(1, bounds.width),
        \\      height = math.max(1, bounds.height),
        \\      style = "minimal",
        \\      zindex = node.zindex or zindex,
        \\      focusable = node.focusable ~= false,
        \\      slot = slotted or nil,
        \\    })
        \\    pane:mount()
        \\    if node.id ~= nil then panes[node.id] = pane end
        \\    pane_list[#pane_list + 1] = pane
        \\    if node.focus then pane:focus() end
        \\    return
        \\  end
        \\  local children = node.children or {}
        \\  if #children == 0 then return end
        \\  local dir = node.direction or "vertical"
        \\  local is_horiz = dir == "horizontal" or dir == "row"
        \\  local gap = tonumber(node.gap) or 0
        \\  local main_size = is_horiz and bounds.width or bounds.height
        \\  local cross_size = is_horiz and bounds.height or bounds.width
        \\  local available = main_size - gap * (#children - 1)
        \\  local fixed, flexes = {}, {}
        \\  local total_fixed, total_flex = 0, 0
        \\  for i, child in ipairs(children) do
        \\    local dim_val = is_horiz and child.width or child.height
        \\    local parsed = dim_val ~= nil and _host_convert_dim(dim_val, main_size) or nil
        \\    if parsed then
        \\      fixed[i] = parsed
        \\      total_fixed = total_fixed + parsed
        \\    else
        \\      local f = tonumber(child.flex) or 1
        \\      flexes[i] = f
        \\      total_flex = total_flex + f
        \\    end
        \\  end
        \\  local flex_space = math.max(0, available - total_fixed)
        \\  local sizes, total_alloc = {}, 0
        \\  for i = 1, #children do
        \\    sizes[i] = fixed[i] or (total_flex > 0 and math.floor((flexes[i] / total_flex) * flex_space) or 0)
        \\    total_alloc = total_alloc + sizes[i]
        \\  end
        \\  local remainder = available - total_alloc
        \\  if remainder > 0 then
        \\    local flex_count = 0
        \\    for i = 1, #children do if flexes[i] then flex_count = flex_count + 1 end end
        \\    if flex_count > 0 then
        \\      local per = math.floor(remainder / flex_count)
        \\      local extra = remainder % flex_count
        \\      for i = 1, #children do
        \\        if flexes[i] then
        \\          sizes[i] = sizes[i] + per
        \\          if extra > 0 then sizes[i] = sizes[i] + 1; extra = extra - 1 end
        \\        end
        \\      end
        \\    end
        \\  end
        \\  local pos = 0
        \\  for i, child in ipairs(children) do
        \\    local sz = sizes[i]
        \\    local alloc = is_horiz and { row = bounds.row, col = bounds.col + pos, width = sz, height = cross_size }
        \\      or { row = bounds.row + pos, col = bounds.col, width = cross_size, height = sz }
        \\    local cw = child.width ~= nil and _host_convert_dim(child.width, bounds.width) or alloc.width
        \\    local ch = child.height ~= nil and _host_convert_dim(child.height, bounds.height) or alloc.height
        \\    cw = _host_apply_constraints(cw, child.min_width, child.max_width, bounds.width)
        \\    ch = _host_apply_constraints(ch, child.min_height, child.max_height, bounds.height)
        \\    local cr, cc = alloc.row, alloc.col
        \\    if child.anchor then cr, cc = _host_anchor_pos(bounds, child.anchor, cw, ch, child.offset) end
        \\    _pane_mount_node(child, { row = cr, col = cc, width = cw, height = ch }, mode, zindex, panes, pane_list, true, nil)
        \\    pos = pos + sz + gap
        \\  end
        \\end
        \\
        \\local function _mount_pane_group(win_spec, tree, opts)
        \\  opts = opts or {}
        \\  local spec = {}
        \\  if type(win_spec) == "table" then for k, v in pairs(win_spec) do spec[k] = v end end
        \\  if type(opts.window) == "table" then for k, v in pairs(opts.window) do spec[k] = v end end
        \\  if opts.mode ~= nil then spec.mode = opts.mode end
        \\  if opts.window_mode ~= nil then spec.window_mode = opts.window_mode end
        \\  if opts.width ~= nil then spec.width = opts.width end
        \\  if opts.height ~= nil then spec.height = opts.height end
        \\  if opts.anchor ~= nil then spec.anchor = opts.anchor end
        \\  if opts.zindex ~= nil then spec.zindex = opts.zindex end
        \\  local root_node = tree
        \\  local resolved_mode = spec.window_mode or spec.mode
        \\  if root_node and root_node.kind == "pane" then
        \\    if root_node.window_mode ~= nil then resolved_mode = root_node.window_mode end
        \\    if root_node.mode ~= nil then resolved_mode = root_node.mode end
        \\  end
        \\  if opts.mode ~= nil then resolved_mode = opts.mode end
        \\  if opts.window_mode ~= nil then resolved_mode = opts.window_mode end
        \\  local panes, pane_list = {}, {}
        \\  local is_direct_single = root_node and root_node.kind == "pane" and (
        \\    type(opts.win_plot) == "table" or type(spec.win_plot) == "table" or type(root_node.win_plot) == "table"
        \\    or resolved_mode == "split" or resolved_mode == "screen"
        \\    or root_node.split ~= nil or spec.split ~= nil or root_node.bufpos ~= nil or spec.bufpos ~= nil
        \\    or root_node.win ~= nil or spec.win ~= nil or root_node.relative ~= nil or spec.relative ~= nil
        \\  )
        \\  if is_direct_single then
        \\    _pane_mount_direct(spec, root_node, opts, panes, pane_list)
        \\  else
        \\    local mode = resolved_mode or "popup"
        \\    local zindex = spec.zindex or 2
        \\    local vp = { row = 0, col = 0, width = vim.o.columns, height = vim.o.lines }
        \\    local width = _host_convert_dim(spec.width ~= nil and spec.width or "80vw", vp.width) or vp.width
        \\    local height = _host_convert_dim(spec.height ~= nil and spec.height or "60vh", vp.height) or vp.height
        \\    width = _host_apply_constraints(width, spec.min_width, spec.max_width, vp.width)
        \\    height = _host_apply_constraints(height, spec.min_height, spec.max_height, vp.height)
        \\    local anchor = spec.anchor
        \\    if anchor == nil and spec.row == nil and spec.col == nil then anchor = "center" end
        \\    local row, col
        \\    if anchor then
        \\      local ref = vp
        \\      if spec.row ~= nil or spec.col ~= nil then
        \\        ref = { row = _host_convert_dim(spec.row, vp.height) or 0, col = _host_convert_dim(spec.col, vp.width) or 0, width = 1, height = 1 }
        \\      end
        \\      row, col = _host_anchor_pos(ref, anchor, width, height, spec.offset)
        \\    else
        \\      row = _host_convert_dim(spec.row, vp.height) or 0
        \\      col = _host_convert_dim(spec.col, vp.width) or 0
        \\    end
        \\    local single_opts = root_node and root_node.kind == "pane" and opts or nil
        \\    _pane_mount_node(root_node, { row = row, col = col, width = width, height = height }, mode, zindex, panes, pane_list, false, single_opts)
        \\  end
        \\  local augroup, dismiss_timer = nil, nil
        \\  local function cleanup_listener()
        \\    if dismiss_timer then
        \\      if not dismiss_timer:is_closing() then dismiss_timer:stop(); dismiss_timer:close() end
        \\      dismiss_timer = nil
        \\    end
        \\    if augroup then pcall(vim.api.nvim_del_augroup_by_id, augroup); augroup = nil end
        \\  end
        \\  local handle = { panes = panes, elements = panes, unmounted = false }
        \\  function handle:is_valid()
        \\    if self.unmounted then return false end
        \\    for _, pane in ipairs(pane_list) do if not pane:is_valid() then return false end end
        \\    return true
        \\  end
        \\  function handle:is_destroyed() return self.unmounted or not self:is_valid() end
        \\  function handle:get_pane(id) return self.panes[id] end
        \\  function handle:focus(id)
        \\    local target = id and self.panes[id] or pane_list[1]
        \\    if target and target:is_valid() then target:focus() end
        \\  end
        \\  function handle:unmount()
        \\    if self.unmounted then return end
        \\    self.unmounted = true
        \\    cleanup_listener()
        \\    if type(opts.before_destroy) == "function" then opts.before_destroy(self) end
        \\    for _, pane in ipairs(pane_list) do if pane:is_mounted() then pane:unmount() end end
        \\    if type(opts.on_close) == "function" then opts.on_close(self) end
        \\    if type(opts.on_destroy) == "function" then opts.on_destroy(self) end
        \\  end
        \\  function handle:destroy() self:unmount() end
        \\  local auto_dismiss = spec.auto_dismiss
        \\  if opts.auto_dismiss ~= nil then auto_dismiss = opts.auto_dismiss end
        \\  if auto_dismiss ~= false then
        \\    _HOST_SEQ = _HOST_SEQ + 1
        \\    augroup = vim.api.nvim_create_augroup("VexPaneGroup_" .. tostring(_HOST_SEQ), { clear = true })
        \\    vim.api.nvim_create_autocmd("WinLeave", {
        \\      group = augroup,
        \\      callback = function()
        \\        if handle.unmounted then return end
        \\        if dismiss_timer then
        \\          if not dismiss_timer:is_closing() then dismiss_timer:stop(); dismiss_timer:close() end
        \\          dismiss_timer = nil
        \\        end
        \\        local timer = vim.uv.new_timer()
        \\        dismiss_timer = timer
        \\        timer:start(50, 0, function()
        \\          if not timer:is_closing() then timer:close() end
        \\          if dismiss_timer == timer then dismiss_timer = nil end
        \\          vim.schedule(function()
        \\            if handle.unmounted then return end
        \\            local cur_win = vim.api.nvim_get_current_win()
        \\            for _, pane in ipairs(pane_list) do
        \\              if pane:is_valid() then
        \\                local win = pane:get_window()
        \\                if win and win.win_id == cur_win then return end
        \\              end
        \\            end
        \\            handle:unmount()
        \\          end)
        \\        end)
        \\      end,
        \\    })
        \\  end
        \\  return handle
        \\end
        \\
        \\_RT._host_mod = {
        \\  mount_plan = _mount_plan_window,
        \\  mount_panes = _mount_pane_group,
        \\}
        \\
    );
}
