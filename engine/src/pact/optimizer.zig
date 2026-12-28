const std = @import("std");
const ir = @import("ir.zig");

pub fn constantBool(expr: *const ir.Expr) ?bool {
    return switch (expr.kind) {
        .boolean => |value| value,
        .unary => |u| if (u.op == .not) !(constantBool(u.operand) orelse return null) else null,
        else => null,
    };
}

const Reachability = struct {
    alloc: std.mem.Allocator,
    private: std.StringHashMapUnmanaged(usize) = .empty,
    work: std.ArrayListUnmanaged(usize) = .empty,

    fn visitElement(self: *Reachability, elem: ir.ElementNode) std.mem.Allocator.Error!void {
        if (elem.kind == .component) {
            if (self.private.fetchRemove(elem.tag)) |entry| try self.work.append(self.alloc, entry.value);
        }
        try self.visitNodes(elem.children);
    }

    fn visitNodes(self: *Reachability, nodes: []const ir.Node) std.mem.Allocator.Error!void {
        for (nodes) |node| switch (node) {
            .element => |elem| try self.visitElement(elem),
            .repeat => |rep| try self.visitNodes(rep.body),
            .conditional => |branch| {
                if (constantBool(branch.condition)) |take_then| {
                    try self.visitNodes(if (take_then) branch.then_body else branch.else_body);
                } else {
                    try self.visitNodes(branch.then_body);
                    try self.visitNodes(branch.else_body);
                }
            },
            .when_let => |branch| {
                try self.visitNodes(branch.then_body);
                try self.visitNodes(branch.else_body);
            },
            .text_literal, .text_expr => {},
        };
    }
};

pub fn prunePrivate(alloc: std.mem.Allocator, module: ir.Module) !ir.Module {
    var graph = Reachability{ .alloc = alloc };
    defer graph.private.deinit(alloc);
    defer graph.work.deinit(alloc);
    for (module.components, 0..) |component, index| {
        if (!component.exported and !component.is_view and component.host_kind == .component)
            try graph.private.put(alloc, component.name, index);
    }
    if (graph.private.count() == 0 or graph.private.count() == module.components.len) return module;

    for (module.components, 0..) |component, index| {
        if (!graph.private.contains(component.name)) try graph.work.append(alloc, index);
    }
    for (module.defs) |def| try graph.visitElement(def.element);
    for (module.imported_defs) |def| try graph.visitElement(def.element);
    while (graph.work.pop()) |index| {
        const component = module.components[index];
        for (component.defs) |def| try graph.visitElement(def.element);
        try graph.visitNodes(component.body);
    }
    if (graph.private.count() == 0) return module;
    const retained = try alloc.alloc(ir.Component, module.components.len - graph.private.count());
    var count: usize = 0;
    for (module.components) |component| {
        if (graph.private.contains(component.name)) continue;
        retained[count] = component;
        count += 1;
    }
    var result = module;
    result.components = retained;
    return result;
}
