const std = @import("std");
const ir = @import("../ir.zig");

const HandlerAction = struct {
    id: u32,
    event: []const u8,
    body: *const ir.Expr,
    arg0: ?*const ir.Expr = null,
    arg1: ?*const ir.Expr = null,
};

const EmitError = std.Io.Writer.Error || std.mem.Allocator.Error;

pub const ZigEmitter = struct {
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    module: ir.Module,
    indent: usize = 0,
    temp_seq: usize = 0,
    actions: std.ArrayListUnmanaged(HandlerAction) = .empty,

    pub fn emitModule(alloc: std.mem.Allocator, writer: *std.Io.Writer, module: ir.Module) !void {
        var emitter = ZigEmitter{
            .alloc = alloc,
            .writer = writer,
            .module = module,
        };
        defer emitter.actions.deinit(alloc);
        try emitter.writeModule();
    }

    fn writeIndent(self: *ZigEmitter) !void {
        for (0..self.indent * 4) |_| try self.writer.writeByte(' ');
    }

    fn writeModule(self: *ZigEmitter) !void {
        try self.writer.writeAll(
            \\const std = @import("std");
            \\const tui = @import("pact_tui");
            \\
            \\
        );

        for (self.module.models) |model| {
            try self.emitModel(model);
            try self.writer.writeByte('\n');
        }

        for (self.module.ports) |port| {
            try self.emitPort(port);
            try self.writer.writeByte('\n');
        }

        for (self.module.components) |comp| {
            try self.emitComponent(comp);
            try self.writer.writeByte('\n');
        }
    }

    fn emitModel(self: *ZigEmitter, model: ir.ModelDef) !void {
        try self.writer.print("pub const {s} = struct {{\n", .{model.name});
        self.indent += 1;
        for (model.fields) |field| {
            try self.writeIndent();
            try self.emitFieldIdent(field.name);
            try self.writer.writeAll(": ");
            try self.emitTypeRef(field.type_ref);
            try self.writer.writeAll(" = ");
            try self.emitDefaultForType(field.type_ref);
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writer.writeAll("};\n");
    }

    fn emitPort(self: *ZigEmitter, port: ir.PortDef) !void {
        try self.writer.print("pub const {s} = struct {{\n", .{port.name});
        self.indent += 1;
        for (port.sources) |src| {
            try self.writeIndent();
            try self.emitFieldIdent(src.name);
            try self.writer.writeAll(": ");
            try self.emitTypeRef(src.type_ref);
            try self.writer.writeAll(" = ");
            try self.emitDefaultForType(src.type_ref);
            try self.writer.writeAll(",\n");
        }
        for (port.intents) |intent| {
            try self.writeIndent();
            try self.writer.print("on_{s}: ?*const fn (?*anyopaque", .{intent.name});
            for (intent.params) |p| {
                try self.writer.writeAll(", ");
                try self.emitTypeRef(p.type_ref);
            }
            try self.writer.writeAll(") void = null,\n");
        }
        try self.writeIndent();
        try self.writer.writeAll("ctx: ?*anyopaque = null,\n");

        for (port.intents) |intent| {
            try self.writer.writeByte('\n');
            try self.writeIndent();
            try self.writer.print("pub fn emit_{s}(self: {s}", .{ intent.name, port.name });
            for (intent.params) |p| {
                try self.writer.writeAll(", ");
                try self.emitFieldIdent(p.name);
                try self.writer.writeAll(": ");
                try self.emitTypeRef(p.type_ref);
            }
            try self.writer.writeAll(") void {\n");
            self.indent += 1;
            try self.writeIndent();
            try self.writer.print("if (self.on_{s}) |cb| cb(self.ctx", .{intent.name});
            for (intent.params) |p| {
                try self.writer.writeAll(", ");
                try self.emitFieldIdent(p.name);
            }
            try self.writer.writeAll(");\n");
            self.indent -= 1;
            try self.writeIndent();
            try self.writer.writeAll("}\n");
        }

        self.indent -= 1;
        try self.writer.writeAll("};\n");
    }

    fn emitComponent(self: *ZigEmitter, comp: ir.Component) !void {
        self.actions.clearRetainingCapacity();
        self.temp_seq = 0;

        try self.writer.print("pub const {s} = struct {{\n", .{comp.name});
        self.indent += 1;

        try self.writeIndent();
        try self.writer.writeAll("pub const Props = struct {\n");
        self.indent += 1;
        for (comp.params) |param| {
            try self.writeIndent();
            try self.emitFieldIdent(param.name);
            try self.writer.writeAll(": ");
            try self.emitTypeRef(param.type_ref);
            try self.writer.writeAll(" = ");
            if (param.default) |def_expr| {
                try self.emitExpr(def_expr, null);
            } else {
                try self.emitDefaultForType(param.type_ref);
            }
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("};\n\n");

        try self.writeIndent();
        try self.writer.writeAll("pub const State = struct {\n");
        self.indent += 1;
        for (comp.states) |st| {
            try self.writeIndent();
            try self.emitFieldIdent(st.name);
            try self.writer.writeAll(": ");
            try self.emitStateType(st);
            try self.writer.writeAll(" = ");
            try self.emitExpr(st.init, null);
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("};\n\n");

        try self.writeIndent();
        try self.writer.writeAll("pub fn renderInto(frame: *tui.Frame, props: Props, state: *State, inherited_fg: ?[]const u8, in_row: bool) !void {\n");
        self.indent += 1;
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(props);\n");
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(state);\n");
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(inherited_fg);\n");
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(in_row);\n");
        try self.writeIndent();
        try self.writer.writeAll("const theme = frame.theme();\n");
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(theme);\n");

        for (comp.derives) |dv| {
            try self.writeIndent();
            try self.writer.writeAll("const ");
            try self.emitFieldIdent(dv.name);
            try self.writer.writeAll(" = ");
            try self.emitExpr(dv.value, null);
            try self.writer.writeAll(";\n");
            try self.writeIndent();
            try self.writer.writeAll("tui.keep(");
            try self.emitFieldIdent(dv.name);
            try self.writer.writeAll(");\n");
        }

        for (comp.body) |node| {
            try self.emitNode(node, false, 0, "inherited_fg", false);
        }

        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("}\n\n");

        try self.writeIndent();
        try self.writer.writeAll("pub fn render(alloc: std.mem.Allocator, props: Props, state: *State, opts: tui.RenderOptions) !tui.Frame {\n");
        self.indent += 1;
        try self.writeIndent();
        try self.writer.writeAll("var frame = tui.Frame.init(alloc, opts);\n");
        try self.writeIndent();
        try self.writer.writeAll("errdefer frame.deinit();\n");
        try self.writeIndent();
        try self.writer.writeAll("try renderInto(&frame, props, state, null, false);\n");
        try self.writeIndent();
        try self.writer.writeAll("return frame;\n");
        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("}\n\n");

        try self.emitDispatchFn();

        self.indent -= 1;
        try self.writer.writeAll("};\n");
    }

    fn emitDispatchFn(self: *ZigEmitter) !void {
        try self.writeIndent();
        try self.writer.writeAll("pub fn dispatch(props: Props, state: *State, frame: *const tui.Frame, event: []const u8, row: usize) bool {\n");
        self.indent += 1;
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(props);\n");
        try self.writeIndent();
        try self.writer.writeAll("tui.keep(state);\n");
        try self.writeIndent();
        try self.writer.writeAll("const hit = frame.findHit(event, row) orelse return false;\n");
        try self.writeIndent();
        try self.writer.writeAll("switch (hit.action_id) {\n");
        self.indent += 1;
        for (self.actions.items) |action| {
            try self.writeIndent();
            try self.writer.print("{d} => {{\n", .{action.id});
            self.indent += 1;
            try self.emitActionBody(action);
            try self.writeIndent();
            try self.writer.writeAll("return true;\n");
            self.indent -= 1;
            try self.writeIndent();
            try self.writer.writeAll("},\n");
        }
        try self.writeIndent();
        try self.writer.writeAll("else => return false,\n");
        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("}\n");
        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("}\n");
    }

    fn emitActionBody(self: *ZigEmitter, action: HandlerAction) !void {
        switch (action.body.kind) {
            .assign_state => |asgn| {
                try self.writeIndent();
                try self.writer.writeAll("state.");
                try self.emitFieldIdent(asgn.name);
                try self.writer.writeAll(" = ");
                try self.emitExpr(asgn.value, action.arg0);
                try self.writer.writeAll(";\n");
            },
            .port_intent_call => |pic| {
                try self.writeIndent();
                try self.writer.print("props.{s}.emit_{s}(", .{ pic.param, pic.intent });
                for (pic.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    if (idx == 0 and action.arg0 != null) {
                        try self.writer.writeAll("hit.arg0");
                    } else if (idx == 1 and action.arg1 != null) {
                        try self.writer.writeAll("hit.arg1");
                    } else {
                        try self.emitExpr(arg, null);
                    }
                }
                try self.writer.writeAll(");\n");
            },
            else => {},
        }
    }

    fn emitNode(
        self: *ZigEmitter,
        node: ir.Node,
        in_row: bool,
        row_gap: usize,
        fg_var: []const u8,
        in_svg: bool,
    ) EmitError!void {
        switch (node) {
            .element => |elem| try self.emitElement(elem, in_row, row_gap, fg_var, in_svg),
            .text_literal => |lit| {
                if (lit.value.len == 0) return;
                try self.writeIndent();
                try self.writer.writeAll("try frame.append(");
                try self.emitStringLit(lit.value);
                try self.writer.print(", {s}, false);\n", .{fg_var});
                if (!in_row) {
                    try self.writeIndent();
                    try self.writer.writeAll("frame.newLine();\n");
                }
            },
            .text_expr => |te| {
                try self.writeIndent();
                try self.writer.writeAll("try frame.append(");
                try self.emitExpr(te.expr, null);
                try self.writer.print(", {s}, false);\n", .{fg_var});
                if (!in_row) {
                    try self.writeIndent();
                    try self.writer.writeAll("frame.newLine();\n");
                }
            },
            .repeat => |rep| {
                try self.writeIndent();
                try self.writer.writeAll("for (");
                try self.emitExpr(rep.iterable, null);
                try self.writer.print(") |{s}| {{\n", .{rep.item});
                self.indent += 1;
                for (rep.body) |child| {
                    try self.emitNode(child, in_row, row_gap, fg_var, in_svg);
                }
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("}\n");
            },
            .conditional => |cond| {
                try self.writeIndent();
                try self.writer.writeAll("if (");
                try self.emitExpr(cond.condition, null);
                try self.writer.writeAll(") {\n");
                self.indent += 1;
                for (cond.then_body) |child| {
                    try self.emitNode(child, in_row, row_gap, fg_var, in_svg);
                }
                self.indent -= 1;
                if (cond.else_body.len > 0) {
                    try self.writeIndent();
                    try self.writer.writeAll("} else {\n");
                    self.indent += 1;
                    for (cond.else_body) |child| {
                        try self.emitNode(child, in_row, row_gap, fg_var, in_svg);
                    }
                    self.indent -= 1;
                }
                try self.writeIndent();
                try self.writer.writeAll("}\n");
            },
            .when_let => |wl| {
                try self.writeIndent();
                try self.writer.writeAll("if (");
                try self.emitExpr(wl.value, null);
                try self.writer.print(") |{s}| {{\n", .{wl.binding});
                self.indent += 1;
                for (wl.then_body) |child| {
                    try self.emitNode(child, in_row, row_gap, fg_var, in_svg);
                }
                self.indent -= 1;
                if (wl.else_body.len > 0) {
                    try self.writeIndent();
                    try self.writer.writeAll("} else {\n");
                    self.indent += 1;
                    for (wl.else_body) |child| {
                        try self.emitNode(child, in_row, row_gap, fg_var, in_svg);
                    }
                    self.indent -= 1;
                }
                try self.writeIndent();
                try self.writer.writeAll("}\n");
            },
        }
    }

    fn findDef(self: *const ZigEmitter, ref_id: []const u8) ?ir.ElementNode {
        const clean = if (std.mem.startsWith(u8, ref_id, "#")) ref_id[1..] else ref_id;
        for (self.module.defs) |def| {
            if (std.mem.eql(u8, def.id, clean)) return def.element;
        }
        for (self.module.imported_defs) |def| {
            if (std.mem.eql(u8, def.id, clean)) return def.element;
        }
        return null;
    }

    fn findAttr(elem: ir.ElementNode, style_def: ?ir.ElementNode, name: []const u8) ?ir.AttrValue {
        for (elem.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, name)) return attr.value;
        }
        if (style_def) |def| {
            for (def.attrs) |attr| {
                if (std.mem.eql(u8, attr.name, name)) return attr.value;
            }
        }
        return null;
    }

    fn styleDefFor(self: *const ZigEmitter, elem: ir.ElementNode) ?ir.ElementNode {
        for (elem.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, "style")) {
                if (attr.value == .string) return self.findDef(attr.value.string);
            }
        }
        return null;
    }

    fn nextTemp(self: *ZigEmitter) usize {
        const id = self.temp_seq;
        self.temp_seq += 1;
        return id;
    }

    fn emitElement(
        self: *ZigEmitter,
        elem: ir.ElementNode,
        in_row: bool,
        row_gap: usize,
        fg_var: []const u8,
        in_svg: bool,
    ) EmitError!void {
        _ = row_gap;
        const style_def = self.styleDefFor(elem);

        if (elem.kind == .defs or elem.kind == .key) return;

        if (elem.kind == .window or elem.kind == .buffer or elem.kind == .pane) {
            for (elem.children) |child| {
                try self.emitNode(child, in_row, 0, fg_var, in_svg);
            }
            return;
        }

        if (elem.kind == .component) {
            const tmp_state = self.nextTemp();
            try self.writeIndent();
            try self.writer.print("var _child_state_{d} = {s}.State{{}};\n", .{ tmp_state, elem.tag });
            try self.writeIndent();
            try self.writer.print("try {s}.renderInto(frame, .{{", .{elem.tag});
            for (elem.attrs, 0..) |attr, idx| {
                if (idx > 0) try self.writer.writeAll(", ");
                try self.writer.writeByte('.');
                try self.emitFieldIdent(attr.name);
                try self.writer.writeAll(" = ");
                try self.emitAttrValue(attr.value);
            }
            try self.writer.print("}}, &_child_state_{d}, {s}, {});\n", .{ tmp_state, fg_var, in_row });
            if (!in_row) {
                try self.writeIndent();
                try self.writer.writeAll("frame.newLine();\n");
            }
            return;
        }

        if (elem.kind == .group) {
            const is_row = blk: {
                if (findAttr(elem, style_def, "direction")) |val| {
                    if (val == .string and std.mem.eql(u8, val.string, "row")) break :blk true;
                }
                break :blk false;
            };
            const gap: usize = blk: {
                if (findAttr(elem, style_def, "gap")) |val| {
                    if (val == .expr and val.expr.kind == .number) {
                        break :blk std.fmt.parseInt(usize, val.expr.kind.number, 10) catch 0;
                    }
                }
                break :blk 0;
            };

            const next_fg = if (findAttr(elem, style_def, "fill")) |fill_val| blk: {
                const tid = self.nextTemp();
                const name = try std.fmt.allocPrint(self.alloc, "_fg_{d}", .{tid});
                try self.writeIndent();
                try self.writer.print("const {s}: ?[]const u8 = ", .{name});
                try self.emitAttrValue(fill_val);
                try self.writer.writeAll(";\n");
                break :blk name;
            } else fg_var;

            if (is_row) {
                const start_col_var = if (gap > 0 and elem.children.len > 1) blk: {
                    const tid = self.nextTemp();
                    const name = try std.fmt.allocPrint(self.alloc, "_row_col_{d}", .{tid});
                    try self.writeIndent();
                    try self.writer.print("const {s} = frame.currentCol();\n", .{name});
                    break :blk name;
                } else null;
                for (elem.children, 0..) |child, idx| {
                    if (idx > 0 and gap > 0) {
                        try self.writeIndent();
                        try self.writer.print("frame.armGap({s}, {d});\n", .{ start_col_var.?, gap });
                    }
                    try self.emitNode(child, true, gap, next_fg, in_svg);
                }
                if (start_col_var != null) {
                    try self.writeIndent();
                    try self.writer.writeAll("frame.clearGap();\n");
                }
                if (!in_row) {
                    try self.writeIndent();
                    try self.writer.writeAll("if (!in_row) frame.newLine();\n");
                }
            } else {
                for (elem.children) |child| {
                    try self.emitNode(child, false, 0, next_fg, in_svg);
                }
            }
            return;
        }

        if (elem.kind == .svg) {
            const cols = attrNumberOr(elem, style_def, "width", 2);
            const rows = attrNumberOr(elem, style_def, "height", 1);
            try self.writeIndent();
            try self.writer.print("try frame.beginSvg({d}, {d}, ", .{ cols, rows });
            if (findAttr(elem, style_def, "viewBox")) |vb| {
                try self.emitAttrValue(vb);
            } else {
                try self.writer.writeAll("\"0 0 16 16\"");
            }
            try self.writer.writeAll(", ");
            if (findAttr(elem, style_def, "fallback")) |fb| {
                try self.emitAttrValue(fb);
            } else {
                try self.writer.writeAll("\"\"");
            }
            try self.writer.print(", {s});\n", .{fg_var});

            for (elem.children) |child| {
                try self.emitNode(child, true, 0, fg_var, true);
            }

            try self.writeIndent();
            try self.writer.writeAll("try frame.endSvg();\n");
            if (!in_row) {
                try self.writeIndent();
                try self.writer.writeAll("frame.newLine();\n");
            }
            return;
        }

        if (elem.kind == .use_ref and in_svg) {
            if (findAttr(elem, style_def, "href")) |href_val| {
                if (href_val == .string) {
                    if (self.findDef(href_val.string)) |target| {
                        try self.emitSvgPrimitive(target, elem, fg_var);
                    }
                }
            }
            return;
        }

        if (in_svg) {
            try self.emitSvgPrimitive(elem, null, fg_var);
            return;
        }

        if (elem.kind == .rect) {
            const bid = self.nextTemp();
            const start_row_var = if (elem.events.len > 0) blk: {
                const name = try std.fmt.allocPrint(self.alloc, "_box_start_{d}", .{bid});
                try self.writeIndent();
                try self.writer.print("const {s} = frame.currentRow();\n", .{name});
                break :blk name;
            } else null;
            try self.writeIndent();
            try self.writer.print("const _box_{d} = try frame.openBox(", .{bid});
            if (findAttr(elem, style_def, "stroke")) |st| {
                try self.emitAttrValue(st);
            } else {
                try self.writer.writeAll("null");
            }
            try self.writer.print(", {d}, {d});\n", .{
                attrFloatOr(elem, style_def, "rx", 0.0),
                attrNumberOr(elem, style_def, "padding", 0),
            });

            for (elem.children) |child| {
                try self.emitNode(child, false, 0, fg_var, false);
            }

            try self.writeIndent();
            try self.writer.print("try frame.closeBox(_box_{d});\n", .{bid});

            if (start_row_var) |srv| {
                for (elem.events) |ev| {
                    try self.emitRegisterHit(ev, srv, "frame.currentRow() -| 1");
                }
            }
            return;
        }

        if (elem.kind == .text or elem.kind == .tspan) {
            const row_var = if (elem.events.len > 0) blk: {
                const tid = self.nextTemp();
                const name = try std.fmt.allocPrint(self.alloc, "_row_{d}", .{tid});
                try self.writeIndent();
                try self.writer.print("const {s} = frame.currentRow();\n", .{name});
                break :blk name;
            } else null;

            const bold = blk: {
                if (findAttr(elem, style_def, "font-weight")) |fw| {
                    if (fw == .string and std.mem.eql(u8, fw.string, "bold")) break :blk true;
                }
                break :blk false;
            };
            const fill_expr = findAttr(elem, style_def, "fill");

            for (elem.children) |child| {
                switch (child) {
                    .text_literal => |lit| {
                        try self.writeIndent();
                        try self.writer.writeAll("try frame.append(");
                        try self.emitStringLit(lit.value);
                        try self.writer.writeAll(", ");
                        if (fill_expr) |fv| try self.emitAttrValue(fv) else try self.writer.writeAll(fg_var);
                        try self.writer.print(", {});\n", .{bold});
                    },
                    .text_expr => |te| {
                        try self.writeIndent();
                        try self.writer.writeAll("try frame.append(");
                        try self.emitExpr(te.expr, null);
                        try self.writer.writeAll(", ");
                        if (fill_expr) |fv| try self.emitAttrValue(fv) else try self.writer.writeAll(fg_var);
                        try self.writer.print(", {});\n", .{bold});
                    },
                    else => try self.emitNode(child, true, 0, fg_var, false),
                }
            }

            if (row_var) |rv| {
                for (elem.events) |ev| {
                    try self.emitRegisterHit(ev, rv, rv);
                }
            }

            if (!in_row and elem.kind == .text) {
                try self.writeIndent();
                try self.writer.writeAll("frame.newLine();\n");
            }
            return;
        }
    }

    fn emitSvgPrimitive(
        self: *ZigEmitter,
        base: ir.ElementNode,
        override: ?ir.ElementNode,
        fg_var: []const u8,
    ) !void {
        const attr_fn = struct {
            fn get(ovr: ?ir.ElementNode, b: ir.ElementNode, name: []const u8) ?ir.AttrValue {
                if (ovr) |o| {
                    for (o.attrs) |a| {
                        if (std.mem.eql(u8, a.name, name)) return a.value;
                    }
                }
                for (b.attrs) |a| {
                    if (std.mem.eql(u8, a.name, name)) return a.value;
                }
                return null;
            }
        }.get;

        switch (base.kind) {
            .circle => {
                try self.writeIndent();
                try self.writer.writeAll("try frame.svgCircle(");
                try self.emitFloatAttr(attr_fn(override, base, "cx"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "cy"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "r"), "4.0");
                try self.writer.writeAll(", ");
                if (attr_fn(override, base, "fill")) |f| try self.emitAttrValue(f) else try self.writer.writeAll(fg_var);
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "opacity"), "1.0");
                try self.writer.writeAll(");\n");
            },
            .rect => {
                try self.writeIndent();
                try self.writer.writeAll("try frame.svgRect(");
                try self.emitFloatAttr(attr_fn(override, base, "x"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "y"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "width"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "height"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "rx"), "0.0");
                try self.writer.writeAll(", ");
                if (attr_fn(override, base, "fill")) |f| try self.emitAttrValue(f) else try self.writer.writeAll("null");
                try self.writer.writeAll(", ");
                if (attr_fn(override, base, "stroke")) |s| try self.emitAttrValue(s) else try self.writer.writeAll("null");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "stroke-width"), "1.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "opacity"), "1.0");
                try self.writer.writeAll(");\n");
            },
            .line => {
                try self.writeIndent();
                try self.writer.writeAll("try frame.svgLine(");
                try self.emitFloatAttr(attr_fn(override, base, "x1"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "y1"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "x2"), "0.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "y2"), "0.0");
                try self.writer.writeAll(", ");
                if (attr_fn(override, base, "stroke")) |s| try self.emitAttrValue(s) else try self.writer.writeAll(fg_var);
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "stroke-width"), "1.0");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "opacity"), "1.0");
                try self.writer.writeAll(");\n");
            },
            .path => {
                try self.writeIndent();
                try self.writer.writeAll("try frame.svgPath(");
                if (attr_fn(override, base, "d")) |d| try self.emitAttrValue(d) else try self.writer.writeAll("\"\"");
                try self.writer.writeAll(", ");
                if (attr_fn(override, base, "stroke")) |s| try self.emitAttrValue(s) else try self.writer.writeAll(fg_var);
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "stroke-width"), "1.5");
                try self.writer.writeAll(", ");
                try self.emitFloatAttr(attr_fn(override, base, "opacity"), "1.0");
                try self.writer.writeAll(");\n");
            },
            else => {},
        }
    }

    fn emitRegisterHit(self: *ZigEmitter, ev: ir.EventHandler, row_start_expr: []const u8, row_end_expr: []const u8) !void {
        const action_id: u32 = @intCast(self.actions.items.len);
        var arg0: ?*const ir.Expr = null;
        var arg1: ?*const ir.Expr = null;

        switch (ev.body.kind) {
            .port_intent_call => |pic| {
                if (pic.args.len > 0) arg0 = pic.args[0];
                if (pic.args.len > 1) arg1 = pic.args[1];
            },
            .assign_state => |asgn| {
                arg0 = findFirstLoopExpr(asgn.value);
            },
            else => {},
        }

        try self.actions.append(self.alloc, .{
            .id = action_id,
            .event = ev.event,
            .body = ev.body,
            .arg0 = arg0,
            .arg1 = arg1,
        });

        try self.writeIndent();
        try self.writer.print("try frame.registerHit({s}, {s}, ", .{ row_start_expr, row_end_expr });
        try self.emitStringLit(ev.event);
        try self.writer.print(", {d}, ", .{action_id});
        if (arg0) |a0| try self.emitExpr(a0, null) else try self.writer.writeAll("\"\"");
        try self.writer.writeAll(", ");
        if (arg1) |a1| try self.emitExpr(a1, null) else try self.writer.writeAll("\"\"");
        try self.writer.writeAll(");\n");
    }

    fn findFirstLoopExpr(expr: *const ir.Expr) ?*const ir.Expr {
        switch (expr.kind) {
            .loop_ref => return expr,
            .member => |m| {
                if (findFirstLoopExpr(m.object) != null) return expr;
                return null;
            },
            .conditional => |c| {
                return findFirstLoopExpr(c.condition) orelse
                    findFirstLoopExpr(c.then_expr) orelse
                    findFirstLoopExpr(c.else_expr);
            },
            .binary => |b| {
                return findFirstLoopExpr(b.left) orelse findFirstLoopExpr(b.right);
            },
            .unary => |u| return findFirstLoopExpr(u.operand),
            else => return null,
        }
    }

    fn emitFloatAttr(self: *ZigEmitter, attr: ?ir.AttrValue, default_val: []const u8) !void {
        const val = attr orelse {
            try self.writer.writeAll(default_val);
            return;
        };
        switch (val) {
            .expr => |e| try self.emitExpr(e, null),
            .string => |s| try self.writer.writeAll(s),
            .bare_true => try self.writer.writeAll("1.0"),
        }
    }

    fn emitAttrValue(self: *ZigEmitter, val: ir.AttrValue) !void {
        switch (val) {
            .string => |s| try self.emitStringLit(s),
            .expr => |e| try self.emitExpr(e, null),
            .bare_true => try self.writer.writeAll("true"),
        }
    }

    fn exprMatches(a: *const ir.Expr, b: *const ir.Expr) bool {
        if (a == b) return true;
        return switch (a.kind) {
            .loop_ref => |la| switch (b.kind) {
                .loop_ref => |lb| std.mem.eql(u8, la.name, lb.name),
                else => false,
            },
            .member => |ma| switch (b.kind) {
                .member => |mb| std.mem.eql(u8, ma.field, mb.field) and exprMatches(ma.object, mb.object),
                else => false,
            },
            else => false,
        };
    }

    fn emitExpr(self: *ZigEmitter, expr: *const ir.Expr, captured_arg0: ?*const ir.Expr) EmitError!void {
        if (captured_arg0) |cap| {
            if (exprMatches(expr, cap)) {
                try self.writer.writeAll("hit.arg0");
                return;
            }
        }
        switch (expr.kind) {
            .string => |s| try self.emitStringLit(s),
            .number => |n| try self.writer.writeAll(n),
            .boolean => |b| try self.writer.writeAll(if (b) "true" else "false"),
            .none => try self.writer.writeAll("null"),
            .param_ref => |p| {
                try self.writer.writeAll("props.");
                try self.emitFieldIdent(p.name);
            },
            .state_ref => |s| {
                try self.writer.writeAll("state.");
                try self.emitFieldIdent(s.name);
            },
            .derive_ref => |d| try self.emitFieldIdent(d.name),
            .loop_ref => |l| try self.emitFieldIdent(l.name),
            .host_ref => |h| try self.emitFieldIdent(h),
            .port_source => |ps| {
                try self.writer.print("props.{s}.", .{ps.param});
                try self.emitFieldIdent(ps.source);
            },
            .member => |m| {
                try self.emitExpr(m.object, captured_arg0);
                try self.writer.writeByte('.');
                try self.emitFieldIdent(m.field);
            },
            .index => |ix| {
                try self.emitExpr(ix.object, captured_arg0);
                try self.writer.writeByte('[');
                try self.emitExpr(ix.key, captured_arg0);
                try self.writer.writeByte(']');
            },
            .unary => |u| {
                switch (u.op) {
                    .not => try self.writer.writeAll("!("),
                    .negate => try self.writer.writeAll("-("),
                }
                try self.emitExpr(u.operand, captured_arg0);
                try self.writer.writeByte(')');
            },
            .binary => |b| {
                if (b.op == .eq or b.op == .neq) {
                    const use_str_eq = isStringLike(b.left) or isStringLike(b.right);
                    if (use_str_eq) {
                        if (b.op == .neq) try self.writer.writeByte('!');
                        try self.writer.writeAll("tui.eqlStr(");
                        try self.emitExpr(b.left, captured_arg0);
                        try self.writer.writeAll(", ");
                        try self.emitExpr(b.right, captured_arg0);
                        try self.writer.writeByte(')');
                        return;
                    }
                }
                try self.writer.writeByte('(');
                try self.emitExpr(b.left, captured_arg0);
                try self.writer.writeAll(switch (b.op) {
                    .add => " + ",
                    .sub => " - ",
                    .mul => " * ",
                    .div => " / ",
                    .eq => " == ",
                    .neq => " != ",
                    .lt => " < ",
                    .lte => " <= ",
                    .gt => " > ",
                    .gte => " >= ",
                    .@"and" => " and ",
                    .@"or" => " or ",
                });
                try self.emitExpr(b.right, captured_arg0);
                try self.writer.writeByte(')');
            },
            .conditional => |c| {
                try self.writer.writeAll("if (");
                try self.emitExpr(c.condition, captured_arg0);
                try self.writer.writeAll(") ");
                try self.emitExpr(c.then_expr, captured_arg0);
                try self.writer.writeAll(" else ");
                try self.emitExpr(c.else_expr, captured_arg0);
            },
            .call => |c| {
                try self.emitExpr(c.callee, captured_arg0);
                try self.writer.writeByte('(');
                for (c.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg, captured_arg0);
                }
                try self.writer.writeByte(')');
            },
            .assign_state => |asgn| {
                try self.writer.writeAll("state.");
                try self.emitFieldIdent(asgn.name);
                try self.writer.writeAll(" = ");
                try self.emitExpr(asgn.value, captured_arg0);
            },
            .port_intent_call => |pic| {
                try self.writer.print("props.{s}.emit_{s}(", .{ pic.param, pic.intent });
                for (pic.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg, captured_arg0);
                }
                try self.writer.writeByte(')');
            },
            .editor_action => try self.writer.writeAll("{}"),
            .array => try self.writer.writeAll("&.{}"),
            .record => try self.writer.writeAll(".{}"),
        }
    }

    fn isStringLike(expr: *const ir.Expr) bool {
        switch (expr.type_ref) {
            .id, .text, .string_union => return true,
            .optional => |inner| return switch (inner.*) {
                .id, .text, .string_union => true,
                else => false,
            },
            else => {},
        }
        return switch (expr.kind) {
            .string, .state_ref, .member, .param_ref, .loop_ref => true,
            else => false,
        };
    }

    fn emitTypeRef(self: *ZigEmitter, t: ir.TypeRef) EmitError!void {
        switch (t) {
            .id, .text, .string_union, .any => try self.writer.writeAll("[]const u8"),
            .number => try self.writer.writeAll("f64"),
            .bool => try self.writer.writeAll("bool"),
            .model => |name| try self.writer.writeAll(name),
            .port => |name| try self.writer.writeAll(name),
            .list => |inner| {
                try self.writer.writeAll("[]const ");
                try self.emitTypeRef(inner.*);
            },
            .optional => |inner| {
                try self.writer.writeByte('?');
                try self.emitTypeRef(inner.*);
            },
        }
    }

    fn emitDefaultForType(self: *ZigEmitter, t: ir.TypeRef) EmitError!void {
        switch (t) {
            .id, .text, .string_union, .any => try self.writer.writeAll("\"\""),
            .number => try self.writer.writeAll("0"),
            .bool => try self.writer.writeAll("false"),
            .model, .port => try self.writer.writeAll(".{}"),
            .list => try self.writer.writeAll("&.{}"),
            .optional => try self.writer.writeAll("null"),
        }
    }

    fn emitStateType(self: *ZigEmitter, st: ir.StateSlot) !void {
        const raw = st.type_name orelse {
            switch (st.init.kind) {
                .boolean => try self.writer.writeAll("bool"),
                .number => try self.writer.writeAll("f64"),
                .none => try self.writer.writeAll("?[]const u8"),
                else => try self.writer.writeAll("[]const u8"),
            }
            return;
        };
        if (std.mem.endsWith(u8, raw, "?")) {
            try self.writer.writeByte('?');
            const inner = raw[0 .. raw.len - 1];
            try self.emitNamedType(inner);
        } else {
            try self.emitNamedType(raw);
        }
    }

    fn emitNamedType(self: *ZigEmitter, name: []const u8) !void {
        if (std.mem.eql(u8, name, "Id") or std.mem.eql(u8, name, "Text") or std.mem.eql(u8, name, "Any")) {
            try self.writer.writeAll("[]const u8");
        } else if (std.mem.eql(u8, name, "Number")) {
            try self.writer.writeAll("f64");
        } else if (std.mem.eql(u8, name, "Bool")) {
            try self.writer.writeAll("bool");
        } else {
            try self.writer.writeAll(name);
        }
    }

    fn emitFieldIdent(self: *ZigEmitter, name: []const u8) !void {
        if (isZigKeyword(name)) {
            try self.writer.print("@\"{s}\"", .{name});
        } else {
            try self.writer.writeAll(name);
        }
    }

    fn emitStringLit(self: *ZigEmitter, value: []const u8) !void {
        try self.writer.writeByte('"');
        for (value) |ch| {
            switch (ch) {
                '\\' => try self.writer.writeAll("\\\\"),
                '"' => try self.writer.writeAll("\\\""),
                '\n' => try self.writer.writeAll("\\n"),
                '\r' => try self.writer.writeAll("\\r"),
                '\t' => try self.writer.writeAll("\\t"),
                else => try self.writer.writeByte(ch),
            }
        }
        try self.writer.writeByte('"');
    }

    fn attrNumberOr(elem: ir.ElementNode, style_def: ?ir.ElementNode, name: []const u8, fallback: usize) usize {
        const val = findAttr(elem, style_def, name) orelse return fallback;
        if (val == .expr and val.expr.kind == .number) {
            return std.fmt.parseInt(usize, val.expr.kind.number, 10) catch fallback;
        }
        return fallback;
    }

    fn attrFloatOr(elem: ir.ElementNode, style_def: ?ir.ElementNode, name: []const u8, fallback: f64) f64 {
        const val = findAttr(elem, style_def, name) orelse return fallback;
        if (val == .expr and val.expr.kind == .number) {
            return std.fmt.parseFloat(f64, val.expr.kind.number) catch fallback;
        }
        return fallback;
    }

    fn isZigKeyword(name: []const u8) bool {
        const keywords = std.StaticStringMap(void).initComptime(.{
            .{ "error", {} },
            .{ "type", {} },
            .{ "align", {} },
            .{ "const", {} },
            .{ "var", {} },
            .{ "fn", {} },
            .{ "struct", {} },
            .{ "enum", {} },
            .{ "union", {} },
            .{ "return", {} },
            .{ "break", {} },
            .{ "continue", {} },
            .{ "switch", {} },
            .{ "while", {} },
            .{ "for", {} },
            .{ "if", {} },
            .{ "else", {} },
            .{ "and", {} },
            .{ "or", {} },
            .{ "try", {} },
            .{ "catch", {} },
            .{ "defer", {} },
            .{ "errdefer", {} },
            .{ "test", {} },
            .{ "pub", {} },
            .{ "comptime", {} },
            .{ "inline", {} },
            .{ "export", {} },
            .{ "extern", {} },
            .{ "null", {} },
            .{ "undefined", {} },
        });
        return keywords.has(name);
    }
};
