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
});

const EmitError = std.Io.Writer.Error;

pub const LuaEmitter = struct {
    writer: *std.Io.Writer,
    indent: usize = 0,

    pub fn emitModule(writer: *std.Io.Writer, module: ir.Module) !void {
        var emitter = LuaEmitter{ .writer = writer };
        try emitter.writeLine("-- luacheck: no unused args");
        try emitter.writeLine("local scene = require('ui.pact.scene')");
        try emitter.writeLine("local state = require('ui.pact.state')");
        try emitter.writer.writeByte('\n');

        try emitter.writeLine("local MODULE_DEFS = {}");
        var emitted_import = false;
        for (module.imports, 0..) |imp, idx| {
            if (try emitter.emitImport(imp, idx)) emitted_import = true;
        }
        if (emitted_import) try emitter.writer.writeByte('\n');

        if (module.defs.len > 0) {
            for (module.defs) |def| {
                try emitter.writeIndent();
                try emitter.writer.writeAll("MODULE_DEFS[");
                try emitter.writeLuaString(def.id);
                try emitter.writer.writeAll("] = ");
                try emitter.emitElement(def.element);
                try emitter.writer.writeByte('\n');
            }
            try emitter.writer.writeByte('\n');
        } else if (!emitted_import) {
            try emitter.writer.writeByte('\n');
        }

        try emitter.emitManifest(module);
        try emitter.writer.writeByte('\n');

        for (module.components) |comp| {
            try emitter.emitComponent(comp);
            try emitter.writer.writeByte('\n');
        }

        try emitter.writeLine("local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }");
        var has_explicit_export = false;
        for (module.components) |comp| {
            if (comp.exported or comp.is_view) has_explicit_export = true;
        }
        for (module.components) |comp| {
            if (!has_explicit_export or comp.exported or comp.is_view) {
                try emitter.writeField("exported", comp.name);
                try emitter.writer.print(" = {s}{s}\n", .{ ast.componentPrefix(comp.name), comp.name });
            }
        }
        try emitter.writeLine("return exported");
    }

    fn emitImport(self: *LuaEmitter, imp: ir.ImportDecl, index: usize) EmitError!bool {
        if (imp.component_names.len == 0 and !imp.merges_defs) return false;
        try self.writeIndent();
        try self.writer.print("local mod_{d} = state.load_module(", .{index});
        try self.writeLuaString(imp.path);
        try self.writer.writeAll(")\n");
        if (imp.merges_defs) {
            try self.writeIndent();
            try self.writer.print(
                "for def_k, def_v in pairs(mod_{d}.__defs or {{}}) do MODULE_DEFS[def_k] = def_v end\n",
                .{index},
            );
        }
        for (imp.component_names) |name| {
            try self.writeIndent();
            try self.writer.print("local {s}{s} = mod_{d}", .{ ast.componentPrefix(name), name, index });
            try ast.writeAccess(self.writer, name);
            try self.writer.writeByte('\n');
        }
        return true;
    }

    fn emitTypeSchema(self: *LuaEmitter, t: ir.TypeRef) EmitError!void {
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

    fn emitManifest(self: *LuaEmitter, module: ir.Module) EmitError!void {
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

    fn emitComponent(self: *LuaEmitter, comp: ir.Component) !void {
        try self.writer.print("local {s}{s} = state.define({{\n", .{ ast.componentPrefix(comp.name), comp.name });
        self.indent += 1;

        try self.writeIndent();
        try self.writer.writeAll("name = ");
        try self.writeLuaString(comp.name);
        try self.writer.writeAll(",\n");

        try self.writeIndent();
        try self.writer.print("is_view = {s},\n", .{if (comp.is_view) "true" else "false"});

        try self.writeIndent();
        try self.writer.writeAll("manifest = MANIFEST,\n");

        try self.writeIndent();
        try self.writer.writeAll("ports = { ");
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
        try self.writer.writeAll(" },\n");

        try self.writeIndent();
        try self.writer.writeAll("params = {");
        for (comp.params, 0..) |param, idx| {
            if (idx > 0) try self.writer.writeAll(", ");
            try self.writeLuaString(param.name);
        }
        try self.writer.writeAll("},\n");

        try self.writeIndent();
        try self.writer.writeAll("apply_defaults = function(props, host)\n");
        self.indent += 1;
        for (comp.params) |param| {
            if (param.default) |def_expr| {
                try self.writeIndent();
                try self.writeField("if props", param.name);
                try self.writeField(" == nil then props", param.name);
                try self.writer.writeAll(" = ");
                try self.emitExpr(def_expr);
                try self.writer.writeAll(" end\n");
            }
        }
        self.indent -= 1;
        try self.writeLine("end,");

        try self.writeLine("init_state = function(props, host)");
        self.indent += 1;
        try self.writeLine("return {");
        self.indent += 1;
        for (comp.states) |st| {
            try self.writeIndent();
            try ast.writeKey(self.writer, st.name);
            try self.writer.writeAll(" = ");
            try self.emitExpr(st.init);
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writeLine("}");
        self.indent -= 1;
        try self.writeLine("end,");

        try self.writeLine("compute_derives = function(props, st, host)");
        self.indent += 1;
        try self.writeLine("local dv = {}");
        for (comp.derives) |dv| {
            try self.writeIndent();
            try self.writeField("dv", dv.name);
            try self.writer.writeAll(" = ");
            try self.emitExpr(dv.value);
            try self.writer.writeByte('\n');
        }
        try self.writeLine("return dv");
        self.indent -= 1;
        try self.writeLine("end,");

        try self.writeLine("collect_defs = function(props, st, dv, host)");
        self.indent += 1;
        try self.writeLine("local defs = scene.copy_defs(MODULE_DEFS)");
        for (comp.defs) |def| {
            try self.writeIndent();
            try self.writer.writeAll("defs[");
            try self.writeLuaString(def.id);
            try self.writer.writeAll("] = ");
            try self.emitElement(def.element);
            try self.writer.writeByte('\n');
        }
        try self.writeLine("return defs");
        self.indent -= 1;
        try self.writeLine("end,");

        try self.writeLine("render = function(props, st, dv, host, instance)");
        self.indent += 1;
        try self.writeIndent();
        try self.writer.writeAll("return scene.build_fragment({\n");
        self.indent += 1;
        for (comp.body) |node| {
            try self.writeIndent();
            try self.emitNode(node);
            try self.writer.writeAll(",\n");
        }
        self.indent -= 1;
        try self.writeLine("})");
        self.indent -= 1;
        try self.writeLine("end,");

        self.indent -= 1;
        try self.writeLine("})");
    }

    fn emitNode(self: *LuaEmitter, node: ir.Node) EmitError!void {
        switch (node) {
            .element => |elem| try self.emitElement(elem),
            .text_literal => |txt| {
                try self.writer.writeAll("scene.build_text(");
                try self.writeLuaString(txt.value);
                try self.writer.writeByte(')');
            },
            .text_expr => |ex| {
                try self.writer.writeAll("scene.build_text(");
                try self.emitExpr(ex.expr);
                try self.writer.writeByte(')');
            },
            .repeat => |rep| {
                try self.writer.writeAll("scene.build_repeat(");
                try self.emitExpr(rep.iterable);
                try self.writer.print(", function(loop_{d}, _index_{d})\n", .{ rep.depth, rep.depth });
                self.indent += 1;
                try self.writeIndent();
                try self.writer.print("local key_{d} = ", .{rep.depth});
                try self.emitExpr(rep.key);
                try self.writer.writeByte('\n');
                try self.writeIndent();
                try self.writer.print("return scene.build_keyed(key_{d}, {{\n", .{rep.depth});
                self.indent += 1;
                for (rep.body) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("})");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end)");
            },
            .conditional => |cond| {
                try self.writer.writeAll("scene.build_branch(");
                try self.emitExpr(cond.condition);
                try self.writer.writeAll(", function()\n");
                self.indent += 1;
                try self.writeLine("return {");
                self.indent += 1;
                for (cond.then_body) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("}");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end, function()\n");
                self.indent += 1;
                try self.writeLine("return {");
                self.indent += 1;
                for (cond.else_body) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("}");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end)");
            },
            .when_let => |wl| {
                try self.writer.writeAll("(function()\n");
                self.indent += 1;
                try self.writeIndent();
                try self.writer.print("local loop_{d} = ", .{wl.depth});
                try self.emitExpr(wl.value);
                try self.writer.writeByte('\n');
                try self.writeIndent();
                try self.writer.print("return scene.build_branch(loop_{d} ~= nil, function()\n", .{wl.depth});
                self.indent += 1;
                try self.writeLine("return {");
                self.indent += 1;
                for (wl.then_body) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("}");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end, function()\n");
                self.indent += 1;
                try self.writeLine("return {");
                self.indent += 1;
                for (wl.else_body) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeLine("}");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end)\n");
                self.indent -= 1;
                try self.writeIndent();
                try self.writer.writeAll("end)()");
            },
        }
    }

    fn emitElement(self: *LuaEmitter, elem: ir.ElementNode) EmitError!void {
        if (elem.kind == .component) {
            try self.writer.print("scene.build_component({s}{s}, {{\n", .{ ast.componentPrefix(elem.tag), elem.tag });
            self.indent += 1;
            var key_attr: ?ir.Attribute = null;
            for (elem.attrs) |attr| {
                if (std.mem.eql(u8, attr.name, "key")) {
                    key_attr = attr;
                    continue;
                }
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(attr.name);
                try self.writer.writeAll("] = ");
                try self.emitAttrValue(attr.value);
                try self.writer.writeAll(",\n");
            }
            self.indent -= 1;
            try self.writeIndent();
            try self.writer.writeAll("}, {");
            if (elem.children.len > 0) {
                try self.writer.writeByte('\n');
                self.indent += 1;
                for (elem.children) |child| {
                    try self.writeIndent();
                    try self.emitNode(child);
                    try self.writer.writeAll(",\n");
                }
                self.indent -= 1;
                try self.writeIndent();
            }
            try self.writer.writeAll("}, ");
            if (key_attr) |ka| {
                try self.emitAttrValue(ka.value);
            } else {
                try self.writer.writeAll("nil");
            }
            try self.writer.writeByte(')');
            return;
        }

        try self.writer.writeAll("scene.build_element(");
        try self.writeLuaString(@tagName(elem.kind));
        try self.writer.writeAll(", {\n");
        self.indent += 1;

        try self.writeIndent();
        try self.writer.writeAll("tag = ");
        try self.writeLuaString(elem.tag);
        try self.writer.writeAll(",\n");

        if (elem.attrs.len > 0) {
            try self.writeLine("attrs = {");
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
            try self.writeLine("},");
        }

        if (elem.events.len > 0) {
            try self.writeLine("events = {");
            self.indent += 1;
            for (elem.events) |ev| {
                try self.writeIndent();
                try self.writer.writeByte('[');
                try self.writeLuaString(ev.event);
                try self.writer.writeAll("] = function(event, value)\n");
                self.indent += 1;
                try self.writeIndent();
                try self.writer.writeAll("return ");
                try self.emitExpr(ev.body);
                try self.writer.writeByte('\n');
                self.indent -= 1;
                try self.writeLine("end,");
            }
            self.indent -= 1;
            try self.writeLine("},");
        }

        if (elem.children.len > 0) {
            try self.writeLine("children = {");
            self.indent += 1;
            for (elem.children) |child| {
                try self.writeIndent();
                try self.emitNode(child);
                try self.writer.writeAll(",\n");
            }
            self.indent -= 1;
            try self.writeLine("},");
        }

        self.indent -= 1;
        try self.writeIndent();
        try self.writer.writeAll("})");
    }

    fn emitAttrValue(self: *LuaEmitter, value: ir.AttrValue) !void {
        switch (value) {
            .string => |s| try self.writeLuaString(s),
            .expr => |ex| try self.emitExpr(ex),
            .bare_true => try self.writer.writeAll("true"),
        }
    }

    fn emitExpr(self: *LuaEmitter, expr: *const ir.Expr) EmitError!void {
        switch (expr.kind) {
            .string => |s| try self.writeLuaString(s),
            .number => |n| try self.writer.writeAll(n),
            .boolean => |b| try self.writer.writeAll(if (b) "true" else "false"),
            .none => try self.writer.writeAll("nil"),
            .param_ref => |p| try self.writeField("props", p.name),
            .state_ref => |s| try self.writeField("st", s.name),
            .derive_ref => |d| try self.writeField("dv", d.name),
            .loop_ref => |l| try self.writer.print("loop_{d}", .{l.depth}),
            .host_ref => |name| {
                if (std.mem.eql(u8, name, "value") or std.mem.eql(u8, name, "event")) {
                    try self.writer.writeAll(name);
                } else if (std.mem.eql(u8, name, "theme") or std.mem.eql(u8, name, "capability")) {
                    try self.writer.print("host.{s}", .{name});
                } else if (pure_builtins.has(name)) {
                    try self.writeField("state.builtins", name);
                } else {
                    try self.writer.print("host.action({s})", .{name});
                }
            },
            .port_source => |ps| {
                try self.writeField("props", ps.param);
                try self.writer.writeAll(":read(");
                try self.writeLuaString(ps.source);
                try self.writer.writeByte(')');
            },
            .port_intent_call => |pi| {
                try self.writeField("props", pi.param);
                try self.writer.writeAll(":emit(");
                try self.writeLuaString(pi.intent);
                try self.writer.writeAll(", { ");
                for (pi.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg);
                }
                try self.writer.writeAll(" })");
            },
            .editor_action => |ea| {
                try self.writer.print("editor.{s}(", .{ea.action});
                for (ea.args, 0..) |arg, idx| {
                    if (idx > 0) try self.writer.writeAll(", ");
                    try self.emitExpr(arg);
                }
                try self.writer.writeByte(')');
            },
            .member => |m| {
                try self.emitExpr(m.object);
                try ast.writeAccess(self.writer, m.field);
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
                        try self.writeField("state.builtins", name);
                        try self.writer.writeByte('(');
                        for (c.args, 0..) |arg, idx| {
                            if (idx > 0) try self.writer.writeAll(", ");
                            try self.emitExpr(arg);
                        }
                        try self.writer.writeByte(')');
                        return;
                    }
                    try self.writer.writeAll("host.dispatch(");
                    try self.writeLuaString(name);
                    for (c.args) |arg| {
                        try self.writer.writeAll(", ");
                        try self.emitExpr(arg);
                    }
                    try self.writer.writeByte(')');
                    return;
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
                try self.writer.writeAll("instance:set_state(");
                try self.writeLuaString(a.name);
                try self.writer.writeAll(", ");
                try self.emitExpr(a.value);
                try self.writer.writeByte(')');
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
                    try ast.writeKey(self.writer, field.name);
                    try self.writer.writeAll(" = ");
                    try self.emitExpr(field.value);
                }
                try self.writer.writeAll(" }");
            },
        }
    }

    fn writeIndent(self: *LuaEmitter) !void {
        for (0..self.indent) |_| {
            try self.writer.writeAll("  ");
        }
    }

    fn writeLine(self: *LuaEmitter, line: []const u8) !void {
        try self.writeIndent();
        try self.writer.writeAll(line);
        try self.writer.writeByte('\n');
    }

    fn writeLuaString(self: *LuaEmitter, value: []const u8) !void {
        try ast.writeLuaString(self.writer, value);
    }

    fn writeField(self: *LuaEmitter, base: []const u8, key: []const u8) EmitError!void {
        try self.writer.writeAll(base);
        try ast.writeAccess(self.writer, key);
    }
};
