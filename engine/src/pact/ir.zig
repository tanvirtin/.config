const std = @import("std");
const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const TypeRef = union(enum) {
    id,
    text,
    number,
    bool,
    any,
    model: []const u8,
    port: []const u8,
    list: *const TypeRef,
    optional: *const TypeRef,
    string_union: []const []const u8,

    pub fn formatType(self: TypeRef, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .id => try writer.writeAll("Id"),
            .text => try writer.writeAll("Text"),
            .number => try writer.writeAll("Number"),
            .bool => try writer.writeAll("Bool"),
            .any => try writer.writeAll("Any"),
            .model => |name| try writer.writeAll(name),
            .port => |name| try writer.writeAll(name),
            .list => |inner| {
                try writer.writeAll("List<");
                try inner.formatType(writer);
                try writer.writeByte('>');
            },
            .optional => |inner| {
                try inner.formatType(writer);
                try writer.writeByte('?');
            },
            .string_union => |values| {
                for (values, 0..) |val, idx| {
                    if (idx > 0) try writer.writeAll(" | ");
                    try writer.print("\"{s}\"", .{val});
                }
            },
        }
    }
};

pub const ModelField = struct {
    name: []const u8,
    type_ref: TypeRef,
    span: Span,
};

pub const ModelDef = struct {
    name: []const u8,
    fields: []const ModelField,
    span: Span,
};

pub const PortSource = struct {
    name: []const u8,
    type_ref: TypeRef,
    span: Span,
};

pub const PortIntentParam = struct {
    name: []const u8,
    type_ref: TypeRef,
    span: Span,
};

pub const PortIntent = struct {
    name: []const u8,
    params: []const PortIntentParam,
    span: Span,
};

pub const PortDef = struct {
    name: []const u8,
    sources: []const PortSource,
    intents: []const PortIntent,
    span: Span,
};

pub const ElementKind = enum {
    svg,
    group,
    rect,
    text,
    tspan,
    circle,
    line,
    path,
    defs,
    symbol,
    use_ref,
    clip_path,
    foreign_object,
    window,
    pane,
    buffer,
    input,
    key,
    slot,
    component,

    pub fn fromTag(tag: []const u8) ?ElementKind {
        const map = std.StaticStringMap(ElementKind).initComptime(.{
            .{ "svg", .svg },
            .{ "g", .group },
            .{ "rect", .rect },
            .{ "text", .text },
            .{ "tspan", .tspan },
            .{ "circle", .circle },
            .{ "line", .line },
            .{ "path", .path },
            .{ "defs", .defs },
            .{ "symbol", .symbol },
            .{ "use", .use_ref },
            .{ "clipPath", .clip_path },
            .{ "foreignObject", .foreign_object },
            .{ "window", .window },
            .{ "pane", .pane },
            .{ "buffer", .buffer },
            .{ "input", .input },
            .{ "key", .key },
            .{ "slot", .slot },
        });
        return map.get(tag);
    }

    pub fn isVectorPrimitive(self: ElementKind) bool {
        return switch (self) {
            .svg, .circle, .line, .path, .clip_path => true,
            else => false,
        };
    }
};

pub const AttrCategory = enum {
    presentation,
    geometry,
    layout,
    identity,
    prop,

    pub fn classify(name: []const u8, is_component: bool) AttrCategory {
        if (is_component) {
            if (std.mem.eql(u8, name, "key")) return .identity;
            return .prop;
        }
        const map = std.StaticStringMap(AttrCategory).initComptime(.{
            .{ "fill", .presentation },
            .{ "stroke", .presentation },
            .{ "stroke-width", .presentation },
            .{ "opacity", .presentation },
            .{ "rx", .presentation },
            .{ "ry", .presentation },
            .{ "font-weight", .presentation },
            .{ "text-anchor", .presentation },
            .{ "style", .presentation },
            .{ "clip-path", .presentation },
            .{ "x", .geometry },
            .{ "y", .geometry },
            .{ "cx", .geometry },
            .{ "cy", .geometry },
            .{ "r", .geometry },
            .{ "x1", .geometry },
            .{ "y1", .geometry },
            .{ "x2", .geometry },
            .{ "y2", .geometry },
            .{ "width", .geometry },
            .{ "height", .geometry },
            .{ "d", .geometry },
            .{ "viewBox", .geometry },
            .{ "direction", .layout },
            .{ "gap", .layout },
            .{ "padding", .layout },
            .{ "flex", .layout },
            .{ "align", .layout },
            .{ "id", .identity },
            .{ "key", .identity },
            .{ "href", .identity },
            .{ "mode", .identity },
            .{ "target", .identity },
            .{ "fallback", .identity },
            .{ "placeholder", .identity },
            .{ "name", .identity },
        });
        return map.get(name) orelse .prop;
    }
};

pub const UnaryOp = enum {
    not,
    negate,
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    eq,
    neq,
    lt,
    lte,
    gt,
    gte,
    @"and",
    @"or",
};

pub const Expr = struct {
    span: Span,
    type_ref: TypeRef = .any,
    kind: Kind,

    pub const Kind = union(enum) {
        string: []const u8,
        number: []const u8,
        boolean: bool,
        none,
        param_ref: struct {
            index: u32,
            name: []const u8,
        },
        state_ref: struct {
            index: u32,
            name: []const u8,
        },
        derive_ref: struct {
            index: u32,
            name: []const u8,
        },
        loop_ref: struct {
            depth: u32,
            name: []const u8,
        },
        host_ref: []const u8,
        port_source: struct {
            param: []const u8,
            source: []const u8,
        },
        port_intent_call: struct {
            param: []const u8,
            port_name: []const u8,
            intent: []const u8,
            args: []const *const Expr,
        },
        editor_action: struct {
            action: []const u8,
            args: []const *const Expr,
        },
        member: struct {
            object: *const Expr,
            field: []const u8,
        },
        index: struct {
            object: *const Expr,
            key: *const Expr,
        },
        unary: struct {
            op: UnaryOp,
            operand: *const Expr,
        },
        binary: struct {
            op: BinaryOp,
            left: *const Expr,
            right: *const Expr,
        },
        conditional: struct {
            condition: *const Expr,
            then_expr: *const Expr,
            else_expr: *const Expr,
        },
        call: struct {
            callee: *const Expr,
            args: []const *const Expr,
        },
        assign_state: struct {
            index: u32,
            name: []const u8,
            value: *const Expr,
        },
        array: []const *const Expr,
        record: []const RecordField,
    };
};

pub const RecordField = struct {
    name: []const u8,
    value: *const Expr,
    span: Span,
};

pub const AttrValue = union(enum) {
    string: []const u8,
    expr: *const Expr,
    bare_true,
};

pub const Attribute = struct {
    name: []const u8,
    category: AttrCategory,
    value: AttrValue,
    span: Span,
};

pub const EventHandler = struct {
    event: []const u8,
    body: *const Expr,
    span: Span,
};

pub const ElementNode = struct {
    kind: ElementKind,
    tag: []const u8,
    attrs: []const Attribute,
    events: []const EventHandler,
    children: []const Node,
    span: Span,
};

pub const Node = union(enum) {
    element: ElementNode,
    text_literal: struct {
        value: []const u8,
        span: Span,
    },
    text_expr: struct {
        expr: *const Expr,
        span: Span,
    },
    repeat: struct {
        item: []const u8,
        depth: u32,
        iterable: *const Expr,
        key: *const Expr,
        body: []const Node,
        span: Span,
    },
    conditional: struct {
        condition: *const Expr,
        then_body: []const Node,
        else_body: []const Node,
        span: Span,
    },
    when_let: struct {
        binding: []const u8,
        depth: u32,
        value: *const Expr,
        then_body: []const Node,
        else_body: []const Node,
        span: Span,
    },
};

pub const ImportDecl = struct {
    names: []const []const u8,
    component_names: []const []const u8 = &.{},
    merges_defs: bool = false,
    has_svg: bool = false,
    path: []const u8,
    span: Span,
};

pub const Param = struct {
    index: u32,
    name: []const u8,
    type_name: []const u8,
    type_ref: TypeRef,
    is_port: bool,
    default: ?*const Expr,
    span: Span,
};

pub const StateSlot = struct {
    index: u32,
    name: []const u8,
    type_name: ?[]const u8,
    init: *const Expr,
    span: Span,
};

pub const DeriveSlot = struct {
    index: u32,
    name: []const u8,
    value: *const Expr,
    span: Span,
};

pub const DefEntry = struct {
    id: []const u8,
    element: ElementNode,
    span: Span,
};

pub const HostKind = enum {
    component,
    view,
    statusline,
    popup,
};

pub const HostOption = struct {
    name: []const u8,
    value: *const Expr,
    span: Span,
};

pub const EditorDeps = struct {
    buffer: bool = false,
    cursor: bool = false,
    diagnostics: bool = false,

    pub fn any(self: EditorDeps) bool {
        return self.buffer or self.cursor or self.diagnostics;
    }
};

pub const TimerMode = enum {
    every,
    after,
};

pub const TimerSpec = struct {
    name: []const u8,
    mode: TimerMode,
    delay_ms: *const Expr,
    condition: ?*const Expr,
    action: *const Expr,
    span: Span,
};

pub const Component = struct {
    exported: bool,
    is_view: bool,
    host_kind: HostKind = .component,
    host_options: []const HostOption = &.{},
    editor_deps: EditorDeps = .{},
    name: []const u8,
    params: []const Param,
    states: []const StateSlot,
    derives: []const DeriveSlot,
    timers: []const TimerSpec = &.{},
    defs: []const DefEntry,
    body: []const Node,
    span: Span,
};

pub const Module = struct {
    source_path: []const u8 = "<input>",
    source_text: []const u8 = "",
    imports: []const ImportDecl,
    models: []const ModelDef,
    ports: []const PortDef,
    defs: []const DefEntry,
    imported_defs: []const DefEntry = &.{},
    components: []const Component,

    pub fn hasSvg(self: *const Module) bool {
        for (self.imports) |imp| {
            if (imp.has_svg) return true;
        }
        for (self.components) |comp| {
            if (nodesHaveSvg(comp.body)) return true;
        }
        return false;
    }

    pub fn hasPane(self: *const Module) bool {
        for (self.components) |comp| {
            if (nodesHavePane(comp.body)) return true;
        }
        return false;
    }

    pub fn hasTimers(self: *const Module) bool {
        for (self.components) |comp| {
            if (comp.timers.len > 0) return true;
        }
        return false;
    }

    pub fn hasInput(self: *const Module) bool {
        for (self.components) |comp| {
            if (nodesHaveInput(comp.body)) return true;
        }
        return false;
    }

    pub fn dump(self: *const Module, writer: *std.Io.Writer) !void {
        for (self.imports) |imp| {
            try writer.print("import ", .{});
            for (imp.names, 0..) |name, idx| {
                if (idx > 0) try writer.writeAll(", ");
                try writer.writeAll(name);
            }
            try writer.print(" from \"{s}\"\n", .{imp.path});
        }
        for (self.models) |model| {
            try writer.print("model {s} {{\n", .{model.name});
            for (model.fields) |field| {
                try writer.print("  {s}: ", .{field.name});
                try field.type_ref.formatType(writer);
                try writer.writeByte('\n');
            }
            try writer.writeAll("}\n");
        }
        for (self.ports) |port| {
            try writer.print("port {s} {{\n", .{port.name});
            for (port.sources) |src| {
                try writer.print("  in {s}: ", .{src.name});
                try src.type_ref.formatType(writer);
                try writer.writeByte('\n');
            }
            for (port.intents) |intent| {
                try writer.print("  out {s}(", .{intent.name});
                for (intent.params, 0..) |p, idx| {
                    if (idx > 0) try writer.writeAll(", ");
                    try writer.print("{s}: ", .{p.name});
                    try p.type_ref.formatType(writer);
                }
                try writer.writeAll(")\n");
            }
            try writer.writeAll("}\n");
        }
        for (self.defs) |def| {
            try writer.print("def #{s} <{s}>\n", .{ def.id, def.element.tag });
        }
        for (self.components) |comp| {
            try writer.print("{s}{s} {s}(", .{
                if (comp.exported and comp.host_kind != .statusline and comp.host_kind != .popup) "export " else "",
                @tagName(comp.host_kind),
                comp.name,
            });
            for (comp.params, 0..) |param, idx| {
                if (idx > 0) try writer.writeAll(", ");
                try writer.print("{s}: {s}", .{ param.name, param.type_name });
            }
            try writer.writeAll(")\n");
            for (comp.states) |st| {
                try writer.print("  state[{d}] {s}\n", .{ st.index, st.name });
            }
            for (comp.derives) |dv| {
                try writer.print("  derive[{d}] {s}\n", .{ dv.index, dv.name });
            }
            for (comp.timers) |tm| {
                try writer.print("  timer {s} {s}\n", .{ tm.name, @tagName(tm.mode) });
            }
            for (comp.body) |node| {
                try dumpNode(writer, node, 2);
            }
        }
    }
};

fn dumpNode(writer: *std.Io.Writer, node: Node, indent: usize) !void {
    for (0..indent) |_| try writer.writeByte(' ');
    switch (node) {
        .element => |elem| {
            try writer.print("<{s} kind={s} attrs={d} events={d}>\n", .{
                elem.tag,
                @tagName(elem.kind),
                elem.attrs.len,
                elem.events.len,
            });
            for (elem.children) |child| {
                try dumpNode(writer, child, indent + 2);
            }
        },
        .text_literal => |txt| try writer.print("text \"{s}\"\n", .{txt.value}),
        .text_expr => try writer.writeAll("text {expr}\n"),
        .repeat => |rep| {
            try writer.print("repeat {s} depth={d}\n", .{ rep.item, rep.depth });
            for (rep.body) |child| {
                try dumpNode(writer, child, indent + 2);
            }
        },
        .conditional => |cond| {
            try writer.writeAll("when\n");
            for (cond.then_body) |child| {
                try dumpNode(writer, child, indent + 2);
            }
            if (cond.else_body.len > 0) {
                for (0..indent) |_| try writer.writeByte(' ');
                try writer.writeAll("else\n");
                for (cond.else_body) |child| {
                    try dumpNode(writer, child, indent + 2);
                }
            }
        },
        .when_let => |wl| {
            try writer.print("when let {s} depth={d}\n", .{ wl.binding, wl.depth });
            for (wl.then_body) |child| {
                try dumpNode(writer, child, indent + 2);
            }
            if (wl.else_body.len > 0) {
                for (0..indent) |_| try writer.writeByte(' ');
                try writer.writeAll("else\n");
                for (wl.else_body) |child| {
                    try dumpNode(writer, child, indent + 2);
                }
            }
        },
    }
}

fn isVectorSvgElement(elem: ElementNode) bool {
    if (elem.kind != .svg) return false;
    for (elem.attrs) |attr| {
        if (std.mem.eql(u8, attr.name, "viewBox") or
            std.mem.eql(u8, attr.name, "width") or
            std.mem.eql(u8, attr.name, "height"))
        {
            return true;
        }
    }
    return false;
}

fn nodesHaveSvg(nodes: []const Node) bool {
    for (nodes) |node| {
        switch (node) {
            .element => |elem| {
                if (isVectorSvgElement(elem)) return true;
                if (nodesHaveSvg(elem.children)) return true;
            },
            .repeat => |rep| {
                if (nodesHaveSvg(rep.body)) return true;
            },
            .conditional => |cond| {
                if (nodesHaveSvg(cond.then_body) or nodesHaveSvg(cond.else_body)) return true;
            },
            .when_let => |wl| {
                if (nodesHaveSvg(wl.then_body) or nodesHaveSvg(wl.else_body)) return true;
            },
            .text_literal, .text_expr => {},
        }
    }
    return false;
}

pub fn nodesHavePane(nodes: []const Node) bool {
    for (nodes) |node| {
        switch (node) {
            .element => |elem| {
                if (elem.kind == .pane) return true;
                if (nodesHavePane(elem.children)) return true;
            },
            .repeat => |rep| {
                if (nodesHavePane(rep.body)) return true;
            },
            .conditional => |cond| {
                if (nodesHavePane(cond.then_body) or nodesHavePane(cond.else_body)) return true;
            },
            .when_let => |wl| {
                if (nodesHavePane(wl.then_body) or nodesHavePane(wl.else_body)) return true;
            },
            .text_literal, .text_expr => {},
        }
    }
    return false;
}

pub fn nodesHaveInput(nodes: []const Node) bool {
    for (nodes) |node| {
        switch (node) {
            .element => |elem| {
                if (elem.kind == .input) return true;
                if (nodesHaveInput(elem.children)) return true;
            },
            .repeat => |rep| {
                if (nodesHaveInput(rep.body)) return true;
            },
            .conditional => |cond| {
                if (nodesHaveInput(cond.then_body) or nodesHaveInput(cond.else_body)) return true;
            },
            .when_let => |wl| {
                if (nodesHaveInput(wl.then_body) or nodesHaveInput(wl.else_body)) return true;
            },
            .text_literal, .text_expr => {},
        }
    }
    return false;
}
