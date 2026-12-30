const std = @import("std");
const ir = @import("../ir.zig");
const ir_walk = @import("../ir_walk.zig");
const types = @import("../types.zig");

pub fn needsRuntime(mod: *const ir.Module) bool {
    if (mod.stores.len > 0 or mod.views.len > 0) return true;
    for (mod.externs) |ext| if (ext.needsResolver()) return true;
    return usesEditor(mod);
}

pub fn usesEditor(mod: *const ir.Module) bool {
    for (mod.functions) |*f| {
        if (stmtsUseEditor(f.body)) return true;
    }
    for (mod.consts) |c| {
        var finder = EditorFinder{};
        ir_walk.walkExpr(&finder, c.value);
        if (finder.found) return true;
    }
    return false;
}

pub fn needsViews(mod: *const ir.Module) bool {
    return mod.views.len > 0 or usesEditor(mod);
}

const EditorFinder = struct {
    found: bool = false,

    pub fn onStmt(self: *EditorFinder, _: ir.Stmt) bool {
        return !self.found;
    }

    pub fn onExpr(self: *EditorFinder, e: *const ir.Expr) bool {
        if (self.found) return false;
        if (e.kind == .editor_read or e.kind == .editor_action) {
            self.found = true;
            return false;
        }
        return true;
    }
};

fn stmtsUseEditor(stmts: []const ir.Stmt) bool {
    var finder = EditorFinder{};
    ir_walk.walkStmts(&finder, stmts);
    return finder.found;
}

/// Both emitters consume the same extern metadata. All nested values live in the caller's arena.
pub fn storeMetadata(a: std.mem.Allocator, store: ir.StoreInfo) !Metadata {
    var fields = Metadata.object();
    var reads = Metadata.object();
    var writes = Metadata.object();
    for (store.states) |st| try fields.put(a, st.name, .{ .mask = st.mask });
    var fetches = Metadata.object();
    for (store.derives) |d| {
        try reads.put(a, d.name, .{ .mask = d.read_mask });
        if (d.async_spec) |spec| {
            var config = Metadata.object();
            try config.put(a, "source", Metadata.text(spec.source));
            try config.put(a, "capacity", .{ .mask = spec.capacity });
            try config.put(a, "debounce", .{ .mask = spec.debounce });
            if (spec.keep_previous) try config.put(a, "keep", .yes);
            try fetches.put(a, d.name, config);
        }
    }
    var modes = Metadata.object();
    for (store.actions) |action| {
        if (action.status) |mode| {
            try modes.put(a, mode.field, Metadata.text(mode.policy));
            try reads.put(a, mode.field, .{ .mask = mode.mask });
        }
        if (action.can_throw) try writes.put(a, action.name, .{ .mask = action.write_mask });
    }
    var result = Metadata.object();
    try result.put(a, "fields", fields);
    try result.put(a, "reads", reads);
    if (fetches.table.items.len > 0) try result.put(a, "fetches", fetches);
    if (modes.table.items.len > 0) try result.put(a, "modes", modes);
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

fn schema(a: std.mem.Allocator, mod: *const ir.Module, tid: types.TypeId) error{OutOfMemory}!Metadata {
    var value = Metadata.object();
    const text = Metadata.text;
    switch (mod.types[tid]) {
        .number => return text("number"),
        .bool_ty => return text("boolean"),
        .text => return text("string"),
        .void_ty => return text("void"),
        .error_ty => return text("error"),
        .opaque_ty => return text("opaque"),
        .never, .none_lit, .invalid => return text("any"),
        .fn_ty => return text("function"),
        .task => return text("any"),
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

fn cTypeOf(mod: *const ir.Module, tid: types.TypeId) []const u8 {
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

/// Build the self-contained Lua VM kernel chunk for a module.
/// Embedded ONLY when a module uses `extern`, `store`, `view`, or `editor.*`.
pub fn buildRuntimeLua(allocator: std.mem.Allocator, mod: *const ir.Module) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;

    try w.writeAll("local _ext_specs = ");
    try writeExterns(allocator, w, mod);
    try writeCore(w);
    try w.writeAll("return _RT\n");
    return out.toOwnedSlice();
}

/// Share executable code, while every module gets a fresh runtime and extern cache.
pub fn buildBundleFactory(allocator: std.mem.Allocator, entries: anytype) !?[]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    const w = &out.writer;
    var needed = false;
    try w.writeAll("local specs = {\n");
    for (entries) |entry| {
        if (!needsRuntime(entry.module)) continue;
        needed = true;
        try w.writeAll("[");
        try writeQuoted(w, entry.name);
        try w.writeAll("] = ");
        try writeExterns(allocator, w, entry.module);
        try w.writeAll(",\n");
    }
    if (!needed) return null;
    try w.writeAll("}\nreturn function(name, attach_views)\nlocal _ext_specs = specs[name]\n");
    try writeCore(w);
    try w.writeAll("if attach_views then attach_views(_RT) end\nreturn { __rt = _RT }\nend\n");
    return try out.toOwnedSlice();
}

pub fn externMetadata(a: std.mem.Allocator, mod: *const ir.Module) !Metadata {
    const text = Metadata.text;
    var specs = Metadata.object();
    for (mod.externs) |ext| {
        if (!ext.needsResolver()) continue;
        var entry = Metadata.object();
        try entry.put(a, "kind", text(if (ext.kind == .lua) "lua" else "c"));
        try entry.put(a, "target", text(ext.target));
        if (ext.kind == .c_ffi) try entry.put(a, "cdef", text(try buildCdef(a, mod, &ext)));
        var functions = Metadata.object();
        for (ext.functions, 0..) |f, fi| {
            if (f.direct) continue;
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

    /// The same body is used by the Lua oracle and the bytecode linker.
    pub fn source(self: Helper, alloc: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(alloc);
        errdefer out.deinit();
        const w = &out.writer;
        switch (self) {
            .core => {
                try w.writeAll("function(_ext_specs)\n");
                try writeCore(w);
            },
        }
        try w.writeAll("return _RT\nend");
        return out.toOwnedSlice();
    }
};

fn writeCore(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\local _RT = {}
        \\local _ext_cache = {}
        \\local function _check_val(v, schema, path, label, loc)
        \\  if schema == "any" or schema == "void" or schema == nil then return end
        \\  if schema == "number" or schema == "boolean" or schema == "string" then
        \\    if type(v) ~= schema then
        \\      local expected = schema == "number" and "Number" or schema == "boolean" and "Bool" or "Text"
        \\      error("extern " .. label .. ": expected " .. expected .. " for " .. path .. ", got " .. type(v) .. " (" .. loc .. ")")
        \\    end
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
        \\function _RT.load_extern(id)
        \\  local mod = _ext_cache[id]
        \\  if mod ~= nil then return mod end
        \\  local spec = _ext_specs[id]
        \\  if spec.kind == "c" then
        \\    local ffi = require("ffi")
        \\    pcall(ffi.cdef, spec.cdef)
        \\    mod = (spec.target == "" or spec.target == "C") and ffi.C or ffi.load(spec.target)
        \\  elseif spec.target == "_G" or spec.target == "math" or spec.target == "string" or spec.target == "table" or spec.target == "bit" then
        \\    mod = _G[spec.target]
        \\  elseif spec.target == "vim" or spec.target:sub(1, 4) == "vim." or spec.target == "jit" or spec.target:sub(1, 4) == "jit." then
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
        \\function _RT.async_call(id, idx, async, loc, ...)
        \\  local spec = _ext_specs[id].fns[idx]
        \\  local fn = _RT.load_extern(id)[spec.sym]
        \\  if not fn then error("extern " .. spec.label .. ": missing symbol '" .. spec.sym .. "' (" .. loc .. ")") end
        \\  local args, n = {...}, select("#", ...) + 1
        \\  return async.start_extern(function(done)
        \\    args[n] = function(v, e)
        \\      if spec.rk == "fallible_err_only" then e = v elseif spec.rk ~= "fallible_val" then e = nil end
        \\      if type(e) == "string" then e = { message = e } end
        \\      if e ~= nil then v = nil end
        \\      local ok, msg = pcall(_check_val, e or v, e ~= nil and "error" or spec.schema, e ~= nil and "err" or "return", spec.label, loc)
        \\      if spec.rk == "fallible_err_only" then v = e end
        \\      done(v, e, msg)
        \\    end
        \\    local stop = fn(unpack(args, 1, n))
        \\    if type(stop) == "function" then return stop end
        \\  end)
        \\end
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
        \\function _RT.create_store(mod_tbl, name, init_state, derives, handlers, actions, effects, invs)
        \\  local state_map, subs, unsubs = {}, {}, {}
        \\  local augroup, publish
        \\  local batch, changed_mask, dirty = 0, 0, {}
        \\  local band, bor = bit.band, bit.bor
        \\  local st, rt = { _mounted = false }, mod_tbl.__async
        \\  mod_tbl[name] = st
        \\  if effects.modes then
        \\    for field, mode in pairs(effects.modes) do
        \\      st[field] = rt.create_action(mode, function() publish(field, st[field]) end)
        \\    end
        \\  end
        \\  for k, v in pairs(init_state) do state_map[k], st[k] = v, v end
        \\  local function recompute_derives(mask)
        \\    local fetches = effects.fetches
        \\    for _, d in ipairs(derives) do
        \\      local cfg = fetches and fetches[d.name]
        \\      if cfg then
        \\        if not d.task then
        \\          d.task = rt.create_derive(d.fn, function() publish(d.name, rt.snapshot_derive(d.task)) end, cfg.capacity, cfg.debounce, cfg.keep or false)
        \\          st[d.name] = rt.snapshot_derive(d.task)
        \\          st["$invalidate:" .. d.name] = function(k) rt.invalidate_key(d.task, k or st[cfg.source]) end
        \\        end
        \\      elseif not mask or band(mask, effects.reads[d.name]) ~= 0 then
        \\        st[d.name] = d.fn()
        \\      end
        \\    end
        \\  end
        \\  local function check_invariants()
        \\    if not invs then return end
        \\    for i = 1, #invs do
        \\      if not invs[i].fn() then error(invs[i].loc .. ": invariant '" .. invs[i].label .. "' violated", 0) end
        \\    end
        \\  end
        \\  if invs then st["$check"] = check_invariants end
        \\  recompute_derives()
        \\  check_invariants()
        \\  local function notify_subs(list, mask, changed)
        \\    for _, sub in ipairs(list) do
        \\      if band(mask, sub.mask) ~= 0 then sub.cb(changed) end
        \\    end
        \\  end
        \\  local function commit(mounting)
        \\    if effects.fetches and st._mounted then
        \\      batch = batch + 1
        \\      for _, d in ipairs(derives) do
        \\        local cfg = effects.fetches[d.name]
        \\        if cfg and (mounting or band(changed_mask, effects.fields[cfg.source]) ~= 0) then rt.select_key(d.task, st[cfg.source]) end
        \\      end
        \\      batch = batch - 1
        \\    end
        \\    if changed_mask == 0 then return end
        \\    local mask, changed = changed_mask, dirty
        \\    changed_mask = 0
        \\    if #subs > 0 then dirty = {} end
        \\    recompute_derives(mask)
        \\    check_invariants()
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
        \\  function publish(field, val)
        \\    st[field] = val
        \\    changed_mask = bor(changed_mask, effects.fields[field] or effects.reads[field])
        \\    if #subs > 0 then dirty[field] = true end
        \\    if batch == 0 then commit() end
        \\  end
        \\  function st._set(field, val)
        \\    state_map[field] = val
        \\    publish(field, val)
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
        \\            state_map[k], st[k] = snap[k], snap[k]
        \\          end
        \\        end
        \\        dirty, changed_mask = {}, 0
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
        \\  local function lifecycle(kind)
        \\    for _, h in ipairs(handlers) do
        \\      for _, tr in ipairs(h.triggers) do
        \\        if tr.kind == kind then run_batched(h.fn) end
        \\      end
        \\    end
        \\  end
        \\  function st.mount()
        \\    if st._mounted then return end
        \\    st._mounted = true
        \\    if effects.fetches then commit(true) end
        \\    local ed_events = {}
        \\    for _, h in ipairs(handlers) do
        \\      for _, tr in ipairs(h.triggers) do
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
        \\          if type(unsub) == "function" then unsubs[#unsubs + 1] = unsub end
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
        \\    lifecycle("mount")
        \\  end
        \\  function st.unmount()
        \\    if not st._mounted then return end
        \\    lifecycle("unmount")
        \\    st._mounted = false
        \\    if effects.modes then for field in pairs(effects.modes) do rt.stop_action(st[field]) end end
        \\    if effects.fetches then
        \\      for _, d in ipairs(derives) do
        \\        if d.task then rt.unmount_derive(d.task); st[d.name] = rt.snapshot_derive(d.task) end
        \\      end
        \\      recompute_derives()
        \\    end
        \\    for i = 1, #unsubs do pcall(unsubs[i]) end
        \\    unsubs = {}
        \\    if augroup and vim and vim.api then
        \\      pcall(vim.api.nvim_del_augroup_by_id, augroup)
        \\      augroup = nil
        \\    end
        \\  end
        \\  function st.subscribe(cb, mask)
        \\    for _, sub in ipairs(subs) do if sub.cb == cb then return sub.stop end end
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
        \\    for i, sub in ipairs(subs) do next_subs[i] = sub end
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
