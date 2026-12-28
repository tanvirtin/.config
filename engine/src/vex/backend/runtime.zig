const std = @import("std");
const ir = @import("../ir.zig");
const types_mod = @import("../types.zig");

pub fn needsRuntime(mod: *const ir.Module) bool {
    if (mod.externs.len > 0 or mod.stores.len > 0) return true;
    for (mod.functions) |*f| {
        if (stmtsUseEditor(f.body)) return true;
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

/// Build a compact Lua table descriptor of a Vex type for runtime extern boundary checks.
pub fn writeTypeSchema(w: *std.Io.Writer, mod: *const ir.Module, tid: types_mod.TypeId) !void {
    switch (mod.types[tid]) {
        .number => try w.writeAll("\"number\""),
        .bool_ty => try w.writeAll("\"boolean\""),
        .text => try w.writeAll("\"string\""),
        .void_ty => try w.writeAll("\"void\""),
        .error_ty => try w.writeAll("\"error\""),
        .opaque_ty => try w.writeAll("\"opaque\""),
        .never, .none_lit => try w.writeAll("\"any\""),
        .optional => |inner| {
            try w.writeAll("{ kind = \"opt\", inner = ");
            try writeTypeSchema(w, mod, inner);
            try w.writeAll(" }");
        },
        .list => |elem| {
            try w.writeAll("{ kind = \"list\", elem = ");
            try writeTypeSchema(w, mod, elem);
            try w.writeAll(" }");
        },
        .map => |m| {
            try w.writeAll("{ kind = \"map\", key = ");
            try writeTypeSchema(w, mod, m.key);
            try w.writeAll(", val = ");
            try writeTypeSchema(w, mod, m.val);
            try w.writeAll(" }");
        },
        .struct_ty => |sidx| {
            const sdef = &mod.structs[sidx];
            try w.writeAll("{ kind = \"struct\", name = ");
            try writeQuoted(w, sdef.name);
            try w.writeAll(", fields = { ");
            for (sdef.fields, 0..) |f, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll("{ ");
                try writeQuoted(w, f.name);
                try w.writeAll(", ");
                try writeTypeSchema(w, mod, f.ty);
                try w.writeAll(" }");
            }
            try w.writeAll(" } }");
        },
        .enum_ty => |eidx| {
            const edef = &mod.enums[eidx];
            if (edef.backing == .text) {
                try w.writeAll("{ kind = \"enum_text\", name = ");
                try writeQuoted(w, edef.name);
                try w.writeAll(", vals = { ");
                for (edef.variants, 0..) |v, i| {
                    if (i > 0) try w.writeAll(", ");
                    try w.writeAll("[");
                    try writeQuoted(w, v.text_val.?);
                    try w.writeAll("] = true");
                }
                try w.writeAll(" } }");
            } else {
                try w.writeAll("\"any\"");
            }
        },
        .fn_ty => try w.writeAll("\"function\""),
    }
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

    try w.writeAll(
        \\local _RT = {}
        \\local _ext_cache = {}
        \\local _ext_specs = {
        \\
    );

    for (mod.externs) |ext| {
        try w.print("  [{d}] = {{ kind = \"{s}\", target = ", .{ ext.id, if (ext.kind == .lua) "lua" else "c" });
        try writeQuoted(w, ext.target);
        if (ext.kind == .c_ffi) {
            const cdef = try buildCdef(allocator, mod, &ext);
            defer allocator.free(cdef);
            try w.writeAll(", cdef = ");
            try writeQuoted(w, cdef);
        }
        try w.writeAll(", fns = { ");
        for (ext.functions, 0..) |f, fi| {
            if (fi > 0) try w.writeAll(", ");
            try w.print("[{d}] = {{ sym = ", .{fi});
            try writeQuoted(w, f.symbol);
            try w.writeAll(", label = ");
            const lbl = try std.fmt.allocPrint(allocator, "\"{s}\".{s}()", .{ ext.target, f.name });
            defer allocator.free(lbl);
            try writeQuoted(w, lbl);
            try w.print(", rk = \"{s}\"", .{@tagName(f.ret_kind)});
            if (f.ret_val_ty) |rt| {
                try w.writeAll(", schema = ");
                try writeTypeSchema(w, mod, rt);
            }
            try w.writeAll(" }");
        }
        try w.writeAll(" } },\n");
    }

    try w.writeAll(
        \\}
        \\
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
        \\function _RT.load_extern(id)
        \\  local mod = _ext_cache[id]
        \\  if mod ~= nil then return mod end
        \\  local spec = _ext_specs[id]
        \\  if spec.kind == "c" then
        \\    local ffi = require("ffi")
        \\    pcall(ffi.cdef, spec.cdef)
        \\    mod = (spec.target == "" or spec.target == "C") and ffi.C or ffi.load(spec.target)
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
        \\function _RT.editor_read(kind)
        \\  if kind == "buffer" then
        \\    local buf = vim.api.nvim_get_current_buf()
        \\    local path = vim.api.nvim_buf_get_name(buf)
        \\    local name = path == "" and "[No Name]" or vim.fn.fnamemodify(path, ":t")
        \\    return {
        \\      id = buf,
        \\      name = name,
        \\      path = path,
        \\      modified = vim.bo[buf].modified,
        \\      filetype = vim.bo[buf].filetype or "",
        \\    }
        \\  elseif kind == "cursor" then
        \\    local pos = vim.api.nvim_win_get_cursor(0)
        \\    return { line = pos[1], col = pos[2] }
        \\  elseif kind == "diagnostics" then
        \\    local raw = vim.diagnostic.get(0)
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
        \\    if vim.api.nvim_buf_is_valid(a) then
        \\      vim.api.nvim_win_set_buf(0, a)
        \\      pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, math.floor(b)), math.max(0, math.floor(c)) })
        \\    end
        \\  elseif kind == "open" then
        \\    vim.cmd.edit(vim.fn.fnameescape(a))
        \\  elseif kind == "close" then
        \\    pcall(vim.api.nvim_win_close, 0, false)
        \\  end
        \\end
        \\
        \\function _RT.create_store(mod_tbl, name, init_state, derives, handlers, actions)
        \\  local st = {
        \\    _name = name,
        \\    _state = {},
        \\    _subs = {},
        \\    _sub_count = 0,
        \\    _unsubs = {},
        \\    _augroup = nil,
        \\    _mounted = false,
        \\    _batch = 0,
        \\    _dirty = {},
        \\    _has_dirty = false,
        \\  }
        \\  mod_tbl[name] = st
        \\  for k, v in pairs(init_state) do
        \\    st._state[k] = v
        \\    st[k] = v
        \\  end
        \\  local function recompute_derives()
        \\    for i = 1, #derives do
        \\      local d = derives[i]
        \\      st[d.name] = d.fn()
        \\    end
        \\  end
        \\  recompute_derives()
        \\  local function notify_subs(changed)
        \\    local list = {}
        \\    for cb in pairs(st._subs) do list[#list + 1] = cb end
        \\    for i = 1, #list do
        \\      list[i](changed)
        \\    end
        \\  end
        \\  local function commit()
        \\    if not st._has_dirty then return end
        \\    local changed = st._dirty
        \\    st._dirty = {}
        \\    st._has_dirty = false
        \\    recompute_derives()
        \\    if st._sub_count > 0 then
        \\      if vim and vim.in_fast_event and vim.in_fast_event() then
        \\        vim.schedule(function() notify_subs(changed) end)
        \\      else
        \\        notify_subs(changed)
        \\      end
        \\    end
        \\  end
        \\  function st._set(field, val)
        \\    st._state[field] = val
        \\    st[field] = val
        \\    st._dirty[field] = true
        \\    st._has_dirty = true
        \\    if st._batch == 0 then commit() end
        \\  end
        \\  local function run_batched(fn, ...)
        \\    st._batch = st._batch + 1
        \\    local ok, r1, r2 = pcall(fn, ...)
        \\    st._batch = st._batch - 1
        \\    if st._batch == 0 then commit() end
        \\    if not ok then error(r1, 0) end
        \\    return r1, r2
        \\  end
        \\  for aname, afn in pairs(actions) do
        \\    st[aname] = function(...) return run_batched(afn, ...) end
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
        \\            st._unsubs[#st._unsubs + 1] = unsub
        \\          end
        \\        elseif tr.kind == "editor" then
        \\          ed_events[#ed_events + 1] = { event = tr.event, fn = h.fn }
        \\        end
        \\      end
        \\    end
        \\    if #ed_events > 0 and vim and vim.api then
        \\      local gid = vim.api.nvim_create_augroup("VexStore_" .. name, { clear = true })
        \\      st._augroup = gid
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
        \\    for i = 1, #st._unsubs do
        \\      pcall(st._unsubs[i])
        \\    end
        \\    st._unsubs = {}
        \\    if st._augroup and vim and vim.api then
        \\      pcall(vim.api.nvim_del_augroup_by_id, st._augroup)
        \\      st._augroup = nil
        \\    end
        \\  end
        \\  function st.subscribe(cb)
        \\    if not st._subs[cb] then
        \\      st._subs[cb] = true
        \\      st._sub_count = st._sub_count + 1
        \\      if st._sub_count == 1 then st.mount() end
        \\    end
        \\    return function()
        \\      if st._subs[cb] then
        \\        st._subs[cb] = nil
        \\        st._sub_count = st._sub_count - 1
        \\        if st._sub_count == 0 then st.unmount() end
        \\      end
        \\    end
        \\  end
        \\  return st
        \\end
        \\return _RT
        \\
    );

    return out.toOwnedSlice();
}
