const std = @import("std");
const ir = @import("../ir.zig");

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
});

const EmitError = std.Io.Writer.Error;

const InheritedStyle = struct {
    fill: ?ir.AttrValue = null,
    stroke: ?ir.AttrValue = null,
    font_weight: ?ir.AttrValue = null,
};

pub const NvimEmitter = struct {
    writer: *std.Io.Writer,
    indent: usize = 0,
    module_defs: []const ir.DefEntry = &.{},
    temp_counter: usize = 0,

    pub fn emitModule(writer: *std.Io.Writer, module: ir.Module) !void {
        var emitter = NvimEmitter{
            .writer = writer,
            .module_defs = module.defs,
        };

        try emitter.emitPreamble();

        var emitted_import = false;
        for (module.imports, 0..) |imp, idx| {
            if (try emitter.emitImport(imp, idx)) emitted_import = true;
        }
        if (emitted_import) try emitter.writer.writeByte('\n');

        try emitter.emitManifest(module);
        try emitter.writer.writeByte('\n');

        for (module.components) |comp| {
            try emitter.emitComponent(comp);
            try emitter.writer.writeByte('\n');
        }

        try emitter.writeLine("local exported = { __manifest = MANIFEST, __direct = true }");
        var has_explicit_export = false;
        for (module.components) |comp| {
            if (comp.exported or comp.is_view) has_explicit_export = true;
        }
        for (module.components) |comp| {
            if (!has_explicit_export or comp.exported or comp.is_view) {
                try emitter.writer.print("exported.{s} = {s}\n", .{ comp.name, comp.name });
            }
        }
        try emitter.writeLine("return exported");
    }

    fn nextTemp(self: *NvimEmitter) usize {
        const id = self.temp_counter;
        self.temp_counter += 1;
        return id;
    }

    fn emitPreamble(self: *NvimEmitter) EmitError!void {
        try self.writer.writeAll(
            \\-- luacheck: no unused args
            \\local _B = {
            \\  contains = function(h, n)
            \\    if type(h) ~= 'string' or type(n) ~= 'string' then return false end
            \\    return h:find(n, 1, true) ~= nil
            \\  end,
            \\  len = function(v)
            \\    if type(v) == 'string' or type(v) == 'table' then return #v end
            \\    return 0
            \\  end,
            \\  filter = function(list, pred)
            \\    local out = {}
            \\    if type(list) ~= 'table' then return out end
            \\    for _, item in ipairs(list) do
            \\      if pred(item) then out[#out + 1] = item end
            \\    end
            \\    return out
            \\  end,
            \\  format = string.format,
            \\  min = math.min,
            \\  max = math.max,
            \\  floor = math.floor,
            \\  ceil = math.ceil,
            \\  sqrt = math.sqrt,
            \\  str = function(v) return v == nil and '' or tostring(v) end,
            \\}
            \\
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
            \\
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
            \\
            \\local function _sanitize(raw)
            \\  if raw == nil then return '' end
            \\  return (tostring(raw):gsub('[\r\n]+', ' '))
            \\end
            \\
            \\local function _display_width(s)
            \\  if vim and vim.fn and vim.fn.strdisplaywidth then return vim.fn.strdisplaywidth(s) end
            \\  return #s
            \\end
            \\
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
            \\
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
            \\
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
            \\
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
            \\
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
            \\  if not (win and vim.api.nvim_win_is_valid(win) and spec and spec.win_options) then return end
            \\  for k, v in pairs(spec.win_options) do
            \\    pcall(vim.api.nvim_set_option_value, k, v, { win = win })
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
            \\
            \\local function _load_direct(path)
            \\  local loader = require('ui.pact.loader')
            \\  local mod, err = loader.load(path, { target = 'nvim' })
            \\  if not mod then error(err or ('failed to load pact module ' .. tostring(path)), 0) end
            \\  return mod
            \\end
            \\
            \\
        );
    }

    fn emitImport(self: *NvimEmitter, imp: ir.ImportDecl, index: usize) EmitError!bool {
        if (imp.component_names.len == 0) return false;
        try self.writeIndent();
        try self.writer.print("local mod_{d} = _load_direct(", .{index});
        try self.writeLuaString(imp.path);
        try self.writer.writeAll(")\n");
        for (imp.component_names) |name| {
            try self.writeIndent();
            try self.writer.print("local {s} = mod_{d}.{s}\n", .{ name, index, name });
        }
        return true;
    }

    fn emitTypeSchema(self: *NvimEmitter, t: ir.TypeRef) EmitError!void {
        switch (t) {
            .id => try self.writer.writeAll("{ kind = 'id' }"),
            .text => try self.writer.writeAll("{ kind = 'text' }"),
            .number => try self.writer.writeAll("{ kind = 'number' }"),
            .bool => try self.writer.writeAll("{ kind = 'bool' }"),
            .any => try self.writer.writeAll("{ kind = 'any' }"),
            .model => |name| {
                try self.writer.writeAll("{ kind = 'model', name = ");
                try self.writeLuaString(name);
                try self.writer.writeAll(" }");
            },
            .port => |name| {
                try self.writer.writeAll("{ kind = 'port', name = ");
                try self.writeLuaString(name);
                try self.writer.writeAll(" }");
            },
            .list => |inner| {
                try self.writer.writeAll("{ kind = 'list', item = ");
                try self.emitTypeSchema(inner.*);
                try self.writer.writeAll(" }");
            },
            .optional => |inner| {
                try self.writer.writeAll("{ kind = 'optional', inner = ");
                try self.emitTypeSchema(inner.*);
                try self.writer.writeAll(" }");
            },
            .string_union => |values| {
                try self.writer.writeAll("{ kind = 'union', values = { ");
                for (values, 0..) |val, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writeLuaString(val);
                }
                try self.writer.writeAll(" } }");
            },
        }
    }

    fn emitManifest(self: *NvimEmitter, module: ir.Module) EmitError!void {
        try self.writeLine("local MANIFEST = {");
        self.indent += 1;

        try self.writeLine("models = {");
        self.indent += 1;
        for (module.models) |m| {
            try self.writeIndent();
            try self.writer.writeByte('[');
            try self.writeLuaString(m.name);
            try self.writer.writeAll("] = {\n");
            self.indent += 1;
            for (m.fields) |field| {
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(field.name);
                try self.writer.writeAll("] = ");
                try self.emitTypeSchema(field.type_ref);
                try self.writer.writeAll(",\n");
            }
            self.indent -= 1;
            try self.writeLine("},");
        }
        self.indent -= 1;
        try self.writeLine("},");

        try self.writeLine("ports = {");
        self.indent += 1;
        for (module.ports) |p| {
            try self.writeIndent();
            try self.writer.writeByte('[');
            try self.writeLuaString(p.name);
            try self.writer.writeAll("] = {\n");
            self.indent += 1;
            try self.writeLine("sources = {");
            self.indent += 1;
            for (p.sources) |src| {
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(src.name);
                try self.writer.writeAll("] = ");
                try self.emitTypeSchema(src.type_ref);
                try self.writer.writeAll(",\n");
            }
            self.indent -= 1;
            try self.writeLine("},");
            try self.writeLine("intents = {");
            self.indent += 1;
            for (p.intents) |intent| {
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(intent.name);
                try self.writer.writeAll("] = { ");
                for (intent.params, 0..) |param, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writer.writeAll("{ name = ");
                    try self.writeLuaString(param.name);
                    try self.writer.writeAll(", type = ");
                    try self.emitTypeSchema(param.type_ref);
                    try self.writer.writeAll(" }");
                }
                try self.writer.writeAll(" },\n");
            }
            self.indent -= 1;
            try self.writeLine("},");
            self.indent -= 1;
            try self.writeLine("},");
        }
        self.indent -= 1;
        try self.writeLine("},");

        try self.writeLine("views = {");
        self.indent += 1;
        for (module.components) |comp| {
            if (!comp.is_view) continue;
            try self.writeIndent();
            try self.writer.writeByte('[');
            try self.writeLuaString(comp.name);
            try self.writer.writeAll("] = { ports = { ");
            var first = true;
            for (comp.params) |param| {
                if (!param.is_port) continue;
                if (!first) try self.writer.writeAll(", ");
                first = false;
                try self.writer.writeAll("{ param = ");
                try self.writeLuaString(param.name);
                try self.writer.writeAll(", port = ");
                try self.writeLuaString(param.type_ref.port);
                try self.writer.writeAll(" }");
            }
            try self.writer.writeAll(" } },\n");
        }
        self.indent -= 1;
        try self.writeLine("},");

        self.indent -= 1;
        try self.writeLine("}");
    }

    fn emitComponent(self: *NvimEmitter, comp: ir.Component) EmitError!void {
        try self.writer.print("local {s} = {{ name = ", .{comp.name});
        try self.writeLuaString(comp.name);
        try self.writer.print(", is_view = {s}, manifest = MANIFEST, ports = {{ ", .{if (comp.is_view) "true" else "false"});
        var first_port = true;
        for (comp.params) |param| {
            if (!param.is_port) continue;
            if (!first_port) try self.writer.writeAll(", ");
            first_port = false;
            try self.writer.writeAll("{ param = ");
            try self.writeLuaString(param.name);
            try self.writer.writeAll(", port = ");
            try self.writeLuaString(param.type_ref.port);
            try self.writer.writeAll(" }");
        }
        try self.writer.writeAll(" } }\n");

        try self.writer.print("function {s}._emit(ctx, props, key_path)\n", .{comp.name});
        self.indent += 1;
        try self.writeLine("local host = ctx.host");

        for (comp.params) |param| {
            if (param.default) |def| {
                try self.writeIndent();
                try self.writer.print("if props.{s} == nil then props.{s} = ", .{ param.name, param.name });
                try self.emitExpr(def);
                try self.writer.writeAll(" end\n");
            }
        }

        try self.writeLine("local st = ctx.states[key_path]");
        try self.writeLine("if not st then");
        self.indent += 1;
        try self.writeLine("st = {");
        self.indent += 1;
        for (comp.states) |slot| {
            try self.writeIndent();
            try self.writer.print("{s} = ", .{slot.name});
            try self.emitExpr(slot.init);
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writeLine("}");
        try self.writeLine("ctx.states[key_path] = st");
        self.indent -= 1;
        try self.writeLine("end");

        try self.writeLine("local dv = {}");
        for (comp.derives) |slot| {
            try self.writeIndent();
            try self.writer.print("dv.{s} = ", .{slot.name});
            try self.emitExpr(slot.value);
            try self.writer.writeByte('\n');
        }

        for (comp.body) |node| {
            try self.emitNode(node, .{}, comp.defs);
        }

        self.indent -= 1;
        try self.writeLine("end");

        if (comp.is_view) {
            try self.emitViewApi(comp);
        }
    }

    fn emitViewApi(self: *NvimEmitter, comp: ir.Component) EmitError!void {
        try self.writer.print("\nfunction {s}.project(props, opts)\n", .{comp.name});
        self.indent += 1;
        try self.writeLine("opts = opts or {}");
        try self.writeLine("local ctx = {");
        self.indent += 1;
        try self.writeLine("lines = {},");
        try self.writeLine("highlights = {},");
        try self.writeLine("hits = {},");
        try self.writeLine("surfaces = {},");
        try self.writeLine("frames = {},");
        try self.writeLine("indent = 0,");
        try self.writeLine("inline_row = nil,");
        try self.writeLine("width = opts.width,");
        try self.writeLine("pixels = opts.pixels == true,");
        try self.writeLine("current_key = nil,");
        try self.writeLine("buffer_mode = nil,");
        try self.writeLine("buffer_key = nil,");
        try self.writeLine("window = nil,");
        try self.writeLine("states = opts.states or {},");
        try self.writeLine("on_change = opts.on_change,");
        try self.writeLine("host = opts.host or { theme = _DEFAULT_THEME, capability = { pixels = opts.pixels == true } },");
        self.indent -= 1;
        try self.writeLine("}");
        try self.writer.print("  {s}._emit(ctx, props or {{}}, ", .{comp.name});
        try self.writeLuaString(comp.name);
        try self.writer.writeAll(")\n");
        try self.writeLine("if #ctx.lines == 0 then ctx.lines[1] = '' end");
        try self.writeLine("local extmarks = {}");
        try self.writeLine("for _, h in ipairs(ctx.highlights) do");
        self.indent += 1;
        try self.writeLine("if h.fill then extmarks[#extmarks + 1] = { hl = h.fill, row = h.row, col_range = { from = h.col_start, to = h.col_end } } end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("return {");
        self.indent += 1;
        try self.writeLine("lines = ctx.lines,");
        try self.writeLine("highlights = ctx.highlights,");
        try self.writeLine("extmarks = extmarks,");
        try self.writeLine("chunks = _build_chunks(ctx.lines, ctx.highlights),");
        try self.writeLine("hits = ctx.hits,");
        try self.writeLine("surfaces = ctx.surfaces,");
        try self.writeLine("window = ctx.window,");
        try self.writeLine("buffer_mode = ctx.buffer_mode,");
        try self.writeLine("buffer_key = ctx.buffer_key,");
        try self.writeLine("dispatch = function(event_name, row, payload) return _dispatch(ctx.hits, event_name, row, payload) end,");
        self.indent -= 1;
        try self.writeLine("}");
        self.indent -= 1;
        try self.writeLine("end");

        try self.writer.print("\nfunction {s}.mount(opts)\n", .{comp.name});
        self.indent += 1;
        try self.writeLine("opts = opts or {}");
        try self.writeLine("local states = {}");
        try self.writeLine("local props = {}");
        try self.writeLine("for k, v in pairs(opts.props or {}) do props[k] = v end");
        try self.writeLine("local resolved_ports = {}");
        try self.writeLine("local unsubs = {}");
        try self.writeLine("if #(");
        self.indent += 1;
        try self.writer.print("  {s}.ports\n", .{comp.name});
        self.indent -= 1;
        try self.writeLine(") > 0 then");
        self.indent += 1;
        try self.writeLine("local port_mod = require('ui.pact.port')");
        try self.writer.print("for _, binding in ipairs({s}.ports) do\n", .{comp.name});
        self.indent += 1;
        try self.writeLine("local ch, err = port_mod.resolve(binding, MANIFEST, opts)");
        try self.writeLine("if not ch then error(err or ('missing port ' .. binding.port), 0) end");
        try self.writeLine("resolved_ports[binding.param] = ch");
        try self.writeLine("props[binding.param] = ch");
        self.indent -= 1;
        try self.writeLine("end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("local buf = opts.bufnr or vim.api.nvim_create_buf(false, true)");
        try self.writeLine("local owns_buf = opts.bufnr == nil");
        try self.writeLine("if owns_buf then");
        self.indent += 1;
        try self.writeLine("vim.bo[buf].buftype = 'nofile'");
        try self.writeLine("vim.bo[buf].bufhidden = 'wipe'");
        try self.writeLine("vim.bo[buf].swapfile = false");
        try self.writeLine("vim.bo[buf].buflisted = false");
        try self.writeLine("if opts.filetype then vim.bo[buf].filetype = opts.filetype end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeIndent();
        try self.writer.writeAll("local ns = vim.api.nvim_create_namespace('pact.direct.");
        try self.writer.writeAll(comp.name);
        try self.writer.writeAll("')\n");
        try self.writeIndent();
        try self.writer.writeAll("local ov_ns = vim.api.nvim_create_namespace('pact.direct.");
        try self.writer.writeAll(comp.name);
        try self.writer.writeAll(".overlay')\n");
        try self.writeLine("local handle = { bufnr = buf, win = opts.win, namespace = ns, overlay_namespace = ov_ns, ports = resolved_ports, unmounted = false, plan = nil, keymaps = {} }");
        try self.writeLine("local function render()");
        self.indent += 1;
        try self.writeLine("if handle.unmounted or not vim.api.nvim_buf_is_valid(buf) then return false end");
        try self.writer.print("local plan = {s}.project(props, {{ width = opts.width, pixels = opts.pixels, host = opts.host, states = states, on_change = render }})\n", .{comp.name});
        try self.writeLine("handle.plan = plan");
        try self.writeLine("if plan.buffer_mode ~= 'attached' then");
        self.indent += 1;
        try self.writeLine("vim.bo[buf].modifiable = true");
        try self.writeLine("vim.api.nvim_buf_set_lines(buf, 0, -1, false, plan.lines)");
        try self.writeLine("vim.bo[buf].modifiable = false");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)");
        try self.writeLine("for _, h in ipairs(plan.highlights) do");
        self.indent += 1;
        try self.writeLine("local grp = _ensure_hl(h.fill, h.bold)");
        try self.writeLine("if grp then");
        self.indent += 1;
        try self.writeLine("pcall(vim.api.nvim_buf_set_extmark, buf, ns, h.row, h.col_start, { end_col = h.col_end, hl_group = grp })");
        self.indent -= 1;
        try self.writeLine("end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("if not handle.win and (plan.window or opts.window) then");
        self.indent += 1;
        try self.writeLine("handle.win = _open_window(buf, opts.window or plan.window, #plan.lines)");
        try self.writeLine("handle._owns_win = true");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("return true");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("for _, ch in pairs(resolved_ports) do");
        self.indent += 1;
        try self.writeLine("unsubs[#unsubs + 1] = ch:subscribe(function() render() end)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:render() return render() end");
        try self.writeLine("function handle:is_valid() return not self.unmounted and vim.api.nvim_buf_is_valid(buf) and (not self.win or vim.api.nvim_win_is_valid(self.win)) end");
        try self.writeLine("function handle:is_destroyed() return self.unmounted or not self:is_valid() end");
        try self.writeLine("function handle:get_bufnr() return buf end");
        try self.writeLine("function handle:get_lines() return vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {} end");
        try self.writeLine("function handle:get_cursor() return (self.win and vim.api.nvim_win_is_valid(self.win)) and vim.api.nvim_win_get_cursor(self.win) or { 1, 0 } end");
        try self.writeLine("function handle:get_lnum() return self:get_cursor()[1] end");
        try self.writeLine("function handle:set_lnum(lnum) if self.win and vim.api.nvim_win_is_valid(self.win) then vim.api.nvim_win_set_cursor(self.win, { lnum, 0 }) end end");
        try self.writeLine("function handle:focus() if self.win and vim.api.nvim_win_is_valid(self.win) then vim.api.nvim_set_current_win(self.win) end end");
        try self.writeLine("function handle:is_focused() return self.win ~= nil and vim.api.nvim_get_current_win() == self.win end");
        try self.writeLine("function handle:get_window() return { win_id = self.win, set_config = function(_, cfg) self:set_config(cfg) end } end");
        try self.writeLine("function handle:set_config(cfg)");
        self.indent += 1;
        try self.writeLine("if not (self.win and vim.api.nvim_win_is_valid(self.win)) then return end");
        try self.writeLine("local cur = vim.api.nvim_win_get_config(self.win)");
        try self.writeLine("local next_cfg = _build_win_cfg(cfg, #(self.plan and self.plan.lines or {}))");
        try self.writeLine("if cfg.height == nil and cur.height then next_cfg.height = cur.height end");
        try self.writeLine("if cfg.border == nil and cur.border then next_cfg.border = cur.border end");
        try self.writeLine("if cfg.title == nil and cur.title then next_cfg.title = cur.title end");
        try self.writeLine("vim.api.nvim_win_set_config(self.win, next_cfg)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:set_size(width, height)");
        self.indent += 1;
        try self.writeLine("if not (self.win and vim.api.nvim_win_is_valid(self.win)) then return end");
        try self.writeLine("local cur = vim.api.nvim_win_get_config(self.win)");
        try self.writeLine("local cols, rows = vim.o.columns, vim.o.lines");
        try self.writeLine("local w = math.max(1, _resolve_dim(width, cols) or cur.width)");
        try self.writeLine("local h = math.max(1, _resolve_dim(height, rows) or cur.height)");
        try self.writeLine("local next_cfg = { width = w, height = h }");
        try self.writeLine("if cur.relative == 'editor' then");
        self.indent += 1;
        try self.writeLine("next_cfg.relative = 'editor'");
        try self.writeLine("next_cfg.row = math.floor((rows - h) / 2)");
        try self.writeLine("next_cfg.col = math.floor((cols - w) / 2)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("vim.api.nvim_win_set_config(self.win, next_cfg)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:set_overlay(row, col, texts)");
        self.indent += 1;
        try self.writeLine("if not vim.api.nvim_buf_is_valid(buf) then return end");
        try self.writeLine("vim.api.nvim_buf_clear_namespace(buf, ov_ns, 0, -1)");
        try self.writeLine("if texts then pcall(vim.api.nvim_buf_set_extmark, buf, ov_ns, row, col, { virt_text = texts, virt_text_pos = 'overlay' }) end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:dispatch(event_name, row, payload)");
        self.indent += 1;
        try self.writeLine("if not self.plan then return false end");
        try self.writeLine("local r = row ~= nil and row or (self.win and vim.api.nvim_win_is_valid(self.win) and (vim.api.nvim_win_get_cursor(self.win)[1] - 1) or 0)");
        try self.writeLine("return self.plan.dispatch(event_name, r, payload)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:bind_keys(map)");
        self.indent += 1;
        try self.writeLine("for lhs, ev in pairs(map or {}) do");
        self.indent += 1;
        try self.writeLine("self.keymaps[lhs] = true");
        try self.writeLine("local target, desc = ev, nil");
        try self.writeLine("if type(ev) == 'table' then target, desc = ev[1], ev.desc end");
        try self.writeLine("vim.keymap.set('n', lhs, function()");
        self.indent += 1;
        try self.writeLine("if type(target) == 'function' then target(self) else self:dispatch(target) end");
        self.indent -= 1;
        try self.writeLine("end, { buffer = buf, silent = true, nowait = true, desc = desc })");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("return self");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:unmount()");
        self.indent += 1;
        try self.writeLine("if self.unmounted then return end");
        try self.writeLine("self.unmounted = true");
        try self.writeLine("for _, unsub in ipairs(unsubs) do unsub() end");
        try self.writeLine("if vim.api.nvim_buf_is_valid(buf) then");
        self.indent += 1;
        try self.writeLine("vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)");
        try self.writeLine("vim.api.nvim_buf_clear_namespace(buf, ov_ns, 0, -1)");
        try self.writeLine("for lhs in pairs(self.keymaps) do pcall(vim.keymap.del, 'n', lhs, { buffer = buf }) end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("if self._owns_win and self.win and vim.api.nvim_win_is_valid(self.win) then");
        self.indent += 1;
        try self.writeLine("pcall(vim.api.nvim_win_close, self.win, true)");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("if type(opts.on_close) == 'function' then opts.on_close(self) end");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("function handle:destroy() self:unmount() end");
        try self.writeLine("render()");
        try self.writeLine("if opts.keys then handle:bind_keys(opts.keys) end");
        try self.writeLine("if handle.win and vim.api.nvim_win_is_valid(handle.win) then");
        self.indent += 1;
        try self.writeLine("vim.api.nvim_create_autocmd('WinClosed', { pattern = tostring(handle.win), once = true, callback = function() handle:unmount() end })");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("if vim.api.nvim_buf_is_valid(buf) then");
        self.indent += 1;
        try self.writeLine("vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, once = true, callback = function() handle:unmount() end })");
        self.indent -= 1;
        try self.writeLine("end");
        try self.writeLine("return handle");
        self.indent -= 1;
        try self.writeLine("end");
    }

    fn findDef(self: *const NvimEmitter, id: []const u8, local_defs: []const ir.DefEntry) ?ir.ElementNode {
        for (local_defs) |def| {
            if (std.mem.eql(u8, def.id, id)) return def.element;
        }
        for (self.module_defs) |def| {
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
            .font_weight = self.resolveAttr(elem, "font-weight", local_defs) orelse inherited.font_weight,
        };
    }

    fn emitNode(
        self: *NvimEmitter,
        node: ir.Node,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
    ) EmitError!void {
        switch (node) {
            .element => |elem| try self.emitElement(elem, inherited, local_defs),
            .text_literal => |lit| {
                if (lit.value.len > 0) {
                    try self.writeIndent();
                    try self.writer.writeAll("_append(ctx, ");
                    try self.writeLuaString(lit.value);
                    try self.writer.writeAll(", ");
                    try self.emitOptAttrValue(inherited.fill);
                    try self.writer.writeAll(", ");
                    try self.emitBoldCheck(inherited.font_weight);
                    try self.writer.writeAll(")\n");
                }
            },
            .text_expr => |texpr| {
                try self.writeIndent();
                try self.writer.writeAll("_append(ctx, ");
                try self.emitExpr(texpr.expr);
                try self.writer.writeAll(", ");
                try self.emitOptAttrValue(inherited.fill);
                try self.writer.writeAll(", ");
                try self.emitBoldCheck(inherited.font_weight);
                try self.writer.writeAll(")\n");
            },
            .repeat => |rep| {
                const tid = self.nextTemp();
                try self.writeIndent();
                try self.writer.print("local _seen_{d} = {{}}\n", .{tid});
                try self.writeIndent();
                try self.writer.print("for _, loop_{d} in ipairs(", .{rep.depth});
                try self.emitExpr(rep.iterable);
                try self.writer.writeAll(" or {}) do\n");
                self.indent += 1;
                try self.writeIndent();
                try self.writer.print("local key_{d} = tostring(", .{rep.depth});
                try self.emitExpr(rep.key);
                try self.writer.writeAll(" or '')\n");
                try self.writeIndent();
                try self.writer.print("if key_{d} == '' or _seen_{d}[key_{d}] then error('invalid or duplicate key: ' .. key_{d}, 0) end\n", .{ rep.depth, tid, rep.depth, rep.depth });
                try self.writeIndent();
                try self.writer.print("_seen_{d}[key_{d}] = true\n", .{ tid, rep.depth });
                try self.writeIndent();
                try self.writer.print("local _pk_{d} = ctx.current_key\n", .{tid});
                try self.writeIndent();
                try self.writer.print("ctx.current_key = _pk_{d} and (_pk_{d} .. '/' .. key_{d}) or key_{d}\n", .{ tid, tid, rep.depth, rep.depth });
                for (rep.body) |child| {
                    try self.emitNode(child, inherited, local_defs);
                }
                try self.writeIndent();
                try self.writer.print("ctx.current_key = _pk_{d}\n", .{tid});
                self.indent -= 1;
                try self.writeLine("end");
            },
            .conditional => |cond| {
                try self.writeIndent();
                try self.writer.writeAll("if ");
                try self.emitExpr(cond.condition);
                try self.writer.writeAll(" then\n");
                self.indent += 1;
                for (cond.then_body) |child| {
                    try self.emitNode(child, inherited, local_defs);
                }
                self.indent -= 1;
                if (cond.else_body.len > 0) {
                    try self.writeLine("else");
                    self.indent += 1;
                    for (cond.else_body) |child| {
                        try self.emitNode(child, inherited, local_defs);
                    }
                    self.indent -= 1;
                }
                try self.writeLine("end");
            },
        }
    }

    fn emitElement(
        self: *NvimEmitter,
        elem: ir.ElementNode,
        inherited: InheritedStyle,
        local_defs: []const ir.DefEntry,
    ) EmitError!void {
        if (elem.kind == .defs) return;

        const style = self.resolveStyle(elem, inherited, local_defs);
        const has_events = elem.events.len > 0;
        const hit_tid = if (has_events) self.nextTemp() else 0;
        if (has_events) {
            try self.writeIndent();
            try self.writer.print("local _hs_{d} = ctx.inline_row and (ctx.inline_row - 1) or #ctx.lines\n", .{hit_tid});
        }

        switch (elem.kind) {
            .window => {
                try self.writeLine("ctx.window = {");
                self.indent += 1;
                for (elem.attrs) |attr| {
                    try self.writeIndent();
                    try self.writer.writeByte('[');
                    try self.writeLuaString(attr.name);
                    try self.writer.writeAll("] = ");
                    try self.emitAttrValue(attr.value);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("}");
                for (elem.children) |child| {
                    try self.emitNode(child, style, local_defs);
                }
            },
            .buffer => {
                if (findAttr(elem.attrs, "mode")) |m| {
                    try self.writeIndent();
                    try self.writer.writeAll("ctx.buffer_mode = ");
                    try self.emitAttrValue(m);
                    try self.writer.writeByte('\n');
                }
                if (findAttr(elem.attrs, "key")) |k| {
                    try self.writeIndent();
                    try self.writer.writeAll("ctx.buffer_key = ");
                    try self.emitAttrValue(k);
                    try self.writer.writeByte('\n');
                }
                for (elem.children) |child| {
                    try self.emitNode(child, style, local_defs);
                }
            },
            .component => {
                const tid = self.nextTemp();
                try self.writeIndent();
                try self.writer.print("local _cp_{d} = {{ ", .{tid});
                for (elem.attrs, 0..) |attr, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writer.writeByte('[');
                    try self.writeLuaString(attr.name);
                    try self.writer.writeAll("] = ");
                    try self.emitAttrValue(attr.value);
                }
                try self.writer.writeAll(" }\n");
                try self.writeIndent();
                try self.writer.print("{s}._emit(ctx, _cp_{d}, key_path .. '/{s}:' .. tostring(ctx.current_key or {d}))\n", .{
                    elem.tag,
                    tid,
                    elem.tag,
                    tid,
                });
            },
            .text, .tspan => {
                if (elem.children.len == 0) {
                    try self.writeLine("_append(ctx, '', nil, false)");
                } else {
                    const tid = self.nextTemp();
                    try self.writeIndent();
                    try self.writer.print("local _tr_{d} = ctx.inline_row or (#ctx.lines + 1)\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("local _pi_{d} = ctx.inline_row\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("ctx.inline_row = _tr_{d}\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("_ensure_line(ctx, _tr_{d})\n", .{tid});
                    for (elem.children) |child| {
                        try self.emitNode(child, style, local_defs);
                    }
                    try self.writeIndent();
                    try self.writer.print("ctx.inline_row = _pi_{d}\n", .{tid});
                    if (findAttr(elem.attrs, "stroke")) |stroke_val| {
                        try self.writeIndent();
                        try self.writer.print("if not _pi_{d} then ctx.highlights[#ctx.highlights + 1] = {{ row = _tr_{d} - 1, col_start = 0, col_end = #(ctx.lines[_tr_{d}] or ''), fill = ", .{ tid, tid, tid });
                        try self.emitAttrValue(stroke_val);
                        try self.writer.writeAll(", bold = false } end\n");
                    }
                }
            },
            .input => {
                const tid = self.nextTemp();
                try self.writeIndent();
                try self.writer.print("local _iv_{d} = ", .{tid});
                if (findAttr(elem.attrs, "value")) |v| {
                    try self.emitAttrValue(v);
                } else {
                    try self.writer.writeAll("''");
                }
                try self.writer.writeByte('\n');
                try self.writeIndent();
                try self.writer.print("local _ip_{d} = ", .{tid});
                if (findAttr(elem.attrs, "placeholder")) |p| {
                    try self.emitAttrValue(p);
                } else {
                    try self.writer.writeAll("''");
                }
                try self.writer.writeByte('\n');
                try self.writeIndent();
                try self.writer.print("local _ir_{d} = ctx.inline_row or (#ctx.lines + 1)\n", .{tid});
                try self.writeIndent();
                try self.writer.print("local _pi_{d} = ctx.inline_row\n", .{tid});
                try self.writeIndent();
                try self.writer.print("ctx.inline_row = _ir_{d}\n", .{tid});
                try self.writeLine("_append(ctx, '[ ', '#3b4261', false)");
                try self.writeIndent();
                try self.writer.print("local _is_{d} = _sanitize(_iv_{d})\n", .{ tid, tid });
                try self.writeIndent();
                try self.writer.print("if _is_{d} ~= '' then _append(ctx, _is_{d}, ", .{ tid, tid });
                try self.emitOptAttrValue(style.fill);
                try self.writer.print(", false) else _append(ctx, _sanitize(_ip_{d}), '#565f89', false) end\n", .{tid});
                try self.writeLine("_append(ctx, ' ]', '#3b4261', false)");
                try self.writeIndent();
                try self.writer.print("ctx.inline_row = _pi_{d}\n", .{tid});
            },
            .svg => {
                const tid = self.nextTemp();
                try self.writeIndent();
                try self.writer.print("local _fb_{d} = ", .{tid});
                if (findAttr(elem.attrs, "fallback")) |fb| {
                    try self.emitAttrValue(fb);
                } else {
                    try self.writer.writeAll("'  '");
                }
                try self.writer.writeByte('\n');
                try self.writeIndent();
                try self.writer.print("if ctx.pixels then _append(ctx, '  ', nil, false) else _append(ctx, _fb_{d}, ", .{tid});
                try self.emitOptAttrValue(style.fill);
                try self.writer.writeAll(", false) end\n");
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
                const tid = self.nextTemp();

                if (stroke_attr) |sa| {
                    try self.writeIndent();
                    try self.writer.print("local _bx_{d} = not ctx.inline_row\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("local _bi_{d} = ctx.indent\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("if _bx_{d} then _bi_{d} = _open_box(ctx, ", .{ tid, tid });
                    try self.emitAttrValue(sa);
                    try self.writer.writeAll(", ");
                    try self.emitOptAttrValue(rx_attr);
                    try self.writer.writeAll(", ");
                    try self.emitOptAttrValue(pad_attr);
                    try self.writer.writeAll(") end\n");
                } else if (pad_attr) |pa| {
                    try self.writeIndent();
                    try self.writer.print("local _bi_{d} = ctx.indent\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("if not ctx.inline_row then ctx.indent = ctx.indent + (tonumber(", .{});
                    try self.emitAttrValue(pa);
                    try self.writer.writeAll(") or 0) end\n");
                }

                if (is_row) {
                    try self.writeIndent();
                    try self.writer.print("local _ri_{d} = ctx.inline_row or (#ctx.lines + 1)\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("local _pi_{d} = ctx.inline_row\n", .{tid});
                    try self.writeIndent();
                    try self.writer.print("ctx.inline_row = _ri_{d}\n", .{tid});
                    if (gap_attr) |ga| {
                        try self.writeIndent();
                        try self.writer.print("local _gn_{d} = tonumber(", .{tid});
                        try self.emitAttrValue(ga);
                        try self.writer.writeAll(") or 0\n");
                        try self.writeIndent();
                        try self.writer.print("local _gs_{d} = _gn_{d} > 0 and string.rep(' ', _gn_{d}) or ''\n", .{ tid, tid, tid });
                    }
                    for (elem.children, 0..) |child, idx| {
                        if (gap_attr != null and idx > 0) {
                            try self.writeIndent();
                            try self.writer.print("if _gs_{d} ~= '' and ctx.lines[_ri_{d}] and #ctx.lines[_ri_{d}] > 0 then ctx.lines[_ri_{d}] = ctx.lines[_ri_{d}] .. _gs_{d} end\n", .{ tid, tid, tid, tid, tid, tid });
                        }
                        try self.emitNode(child, style, local_defs);
                    }
                    try self.writeIndent();
                    try self.writer.print("ctx.inline_row = _pi_{d}\n", .{tid});
                } else {
                    for (elem.children, 0..) |child, idx| {
                        if (gap_attr != null and idx > 0) {
                            try self.writeIndent();
                            try self.writer.writeAll("if not ctx.inline_row then for _ = 1, (tonumber(");
                            try self.emitAttrValue(gap_attr.?);
                            try self.writer.writeAll(") or 0) do local _b = #ctx.lines + 1; if #ctx.frames > 0 then _ensure_line(ctx, _b) else ctx.lines[_b] = '' end end end\n");
                        }
                        try self.emitNode(child, style, local_defs);
                    }
                }

                if (stroke_attr != null) {
                    try self.writeIndent();
                    try self.writer.print("if _bx_{d} then _close_box(ctx, _bi_{d}) end\n", .{ tid, tid });
                } else if (pad_attr != null) {
                    try self.writeIndent();
                    try self.writer.print("ctx.indent = _bi_{d}\n", .{tid});
                }
            },
            else => {
                for (elem.children) |child| {
                    try self.emitNode(child, style, local_defs);
                }
            },
        }

        if (has_events) {
            try self.writeIndent();
            try self.writer.print("ctx.hits[#ctx.hits + 1] = {{ row_start = _hs_{d}, row_end = math.max(_hs_{d}, #ctx.lines - 1), key = ctx.current_key, events = {{\n", .{ hit_tid, hit_tid });
            self.indent += 1;
            for (elem.events) |ev| {
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(ev.event);
                try self.writer.writeAll("] = function(event, value)\n");
                self.indent += 1;
                try self.writeIndent();
                try self.writer.writeAll("local _res = ");
                try self.emitExpr(ev.body);
                try self.writer.writeByte('\n');
                try self.writeLine("return _res");
                self.indent -= 1;
                try self.writeLine("end,");
            }
            self.indent -= 1;
            try self.writeLine("} }");
        }
    }

    fn emitOptAttrValue(self: *NvimEmitter, opt: ?ir.AttrValue) EmitError!void {
        if (opt) |v| {
            try self.emitAttrValue(v);
        } else {
            try self.writer.writeAll("nil");
        }
    }

    fn emitBoldCheck(self: *NvimEmitter, opt: ?ir.AttrValue) EmitError!void {
        if (opt) |v| {
            if (v == .string) {
                try self.writer.writeAll(if (std.mem.eql(u8, v.string, "bold")) "true" else "false");
            } else {
                try self.writer.writeByte('(');
                try self.emitAttrValue(v);
                try self.writer.writeAll(" == 'bold')");
            }
        } else {
            try self.writer.writeAll("false");
        }
    }

    fn emitAttrValue(self: *NvimEmitter, value: ir.AttrValue) EmitError!void {
        switch (value) {
            .string => |s| try self.writeLuaString(s),
            .expr => |ex| try self.emitExpr(ex),
            .bare_true => try self.writer.writeAll("true"),
        }
    }

    fn emitExpr(self: *NvimEmitter, expr: *const ir.Expr) EmitError!void {
        switch (expr.kind) {
            .string => |s| try self.writeLuaString(s),
            .number => |n| try self.writer.writeAll(n),
            .boolean => |b| try self.writer.writeAll(if (b) "true" else "false"),
            .none => try self.writer.writeAll("nil"),
            .param_ref => |p| try self.writer.print("props.{s}", .{p.name}),
            .state_ref => |s| try self.writer.print("st.{s}", .{s.name}),
            .derive_ref => |d| try self.writer.print("dv.{s}", .{d.name}),
            .loop_ref => |l| try self.writer.print("loop_{d}", .{l.depth}),
            .host_ref => |name| {
                if (std.mem.eql(u8, name, "value") or std.mem.eql(u8, name, "event")) {
                    try self.writer.writeAll(name);
                } else if (std.mem.eql(u8, name, "theme") or std.mem.eql(u8, name, "capability")) {
                    try self.writer.print("host.{s}", .{name});
                } else if (pure_builtins.has(name)) {
                    try self.writer.print("_B.{s}", .{name});
                } else {
                    try self.writer.print("host.dispatch({s})", .{name});
                }
            },
            .port_source => |ps| {
                try self.writer.print("props.{s}:read(", .{ps.param});
                try self.writeLuaString(ps.source);
                try self.writer.writeByte(')');
            },
            .port_intent_call => |pi| {
                try self.writer.print("props.{s}:emit(", .{pi.param});
                try self.writeLuaString(pi.intent);
                try self.writer.writeAll(", { ");
                for (pi.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg);
                }
                try self.writer.writeAll(" })");
            },
            .member => |m| {
                try self.emitExpr(m.object);
                try self.writer.print(".{s}", .{m.field});
            },
            .index => |i| {
                try self.emitExpr(i.object);
                try self.writer.writeByte('[');
                try self.emitExpr(i.key);
                try self.writer.writeByte(']');
            },
            .unary => |u| {
                try self.writer.writeByte('(');
                switch (u.op) {
                    .not => try self.writer.writeAll("not "),
                    .negate => try self.writer.writeByte('-'),
                }
                try self.emitExpr(u.operand);
                try self.writer.writeByte(')');
            },
            .binary => |b| {
                try self.writer.writeByte('(');
                try self.emitExpr(b.left);
                const op = switch (b.op) {
                    .add => " + ",
                    .sub => " - ",
                    .mul => " * ",
                    .div => " / ",
                    .eq => " == ",
                    .neq => " ~= ",
                    .lt => " < ",
                    .lte => " <= ",
                    .gt => " > ",
                    .gte => " >= ",
                    .@"and" => " and ",
                    .@"or" => " or ",
                };
                try self.writer.writeAll(op);
                try self.emitExpr(b.right);
                try self.writer.writeByte(')');
            },
            .conditional => |c| {
                try self.writer.writeAll("(function() if ");
                try self.emitExpr(c.condition);
                try self.writer.writeAll(" then return ");
                try self.emitExpr(c.then_expr);
                try self.writer.writeAll(" else return ");
                try self.emitExpr(c.else_expr);
                try self.writer.writeAll(" end end)()");
            },
            .call => |c| {
                if (c.callee.kind == .host_ref) {
                    const name = c.callee.kind.host_ref;
                    if (pure_builtins.has(name)) {
                        try self.writer.print("_B.{s}(", .{name});
                        for (c.args, 0..) |arg, idx| {
                            if (idx > 0) try self.writer.writeAll(", ");
                            try self.emitExpr(arg);
                        }
                        try self.writer.writeByte(')');
                        return;
                    }
                }
                try self.emitExpr(c.callee);
                try self.writer.writeByte('(');
                for (c.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg);
                }
                try self.writer.writeByte(')');
            },
            .assign_state => |a| {
                try self.writer.print("(function() st.{s} = ", .{a.name});
                try self.emitExpr(a.value);
                try self.writer.writeAll("; if ctx.on_change then ctx.on_change() end end)()");
            },
            .array => |items| {
                try self.writer.writeAll("{ ");
                for (items, 0..) |item, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(item);
                }
                try self.writer.writeAll(" }");
            },
            .record => |fields| {
                try self.writer.writeAll("{ ");
                for (fields, 0..) |field, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.writer.print("{s} = ", .{field.name});
                    try self.emitExpr(field.value);
                }
                try self.writer.writeAll(" }");
            },
        }
    }

    fn writeIndent(self: *NvimEmitter) EmitError!void {
        for (0..self.indent) |_| {
            try self.writer.writeAll("  ");
        }
    }

    fn writeLine(self: *NvimEmitter, line: []const u8) EmitError!void {
        try self.writeIndent();
        try self.writer.writeAll(line);
        try self.writer.writeByte('\n');
    }

    fn writeLuaString(self: *NvimEmitter, value: []const u8) EmitError!void {
        try self.writer.writeByte('\'');
        for (value) |c| {
            switch (c) {
                '\'' => try self.writer.writeAll("\\'"),
                '\\' => try self.writer.writeAll("\\\\"),
                '\n' => try self.writer.writeAll("\\n"),
                '\r' => try self.writer.writeAll("\\r"),
                '\t' => try self.writer.writeAll("\\t"),
                else => try self.writer.writeByte(c),
            }
        }
        try self.writer.writeByte('\'');
    }
};
