const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const Module = struct {
    imports: []const ImportDecl,
    models: []const ModelDecl,
    ports: []const PortDecl,
    defs: []const ElementNode,
    components: []const ComponentDecl,
};

pub const TypeExpr = union(enum) {
    named: []const u8,
    optional: *const TypeExpr,
    list: *const TypeExpr,
    string_union: []const []const u8,
};

pub const ModelField = struct {
    name: []const u8,
    type_expr: TypeExpr,
    span: Span,
};

pub const ModelDecl = struct {
    name: []const u8,
    fields: []const ModelField,
    span: Span,
};

pub const PortSource = struct {
    name: []const u8,
    type_expr: TypeExpr,
    span: Span,
};

pub const PortIntentParam = struct {
    name: []const u8,
    type_expr: TypeExpr,
    span: Span,
};

pub const PortIntent = struct {
    name: []const u8,
    params: []const PortIntentParam,
    span: Span,
};

pub const PortDecl = struct {
    name: []const u8,
    sources: []const PortSource,
    intents: []const PortIntent,
    span: Span,
};

pub const ImportDecl = struct {
    names: []const []const u8,
    path: []const u8,
    span: Span,
};

pub const Param = struct {
    name: []const u8,
    type_name: []const u8,
    default: ?*const Expr,
    span: Span,
};

pub const StateDecl = struct {
    name: []const u8,
    type_name: ?[]const u8,
    init: *const Expr,
    span: Span,
};

pub const DeriveDecl = struct {
    name: []const u8,
    value: *const Expr,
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

pub const TimerMode = enum {
    every,
    after,
};

pub const TimerDecl = struct {
    name: []const u8,
    mode: TimerMode,
    delay_ms: *const Expr,
    condition: ?*const Expr,
    action: *const Expr,
    span: Span,
};

pub const ComponentDecl = struct {
    exported: bool,
    is_view: bool,
    host_kind: HostKind = .component,
    host_options: []const HostOption = &.{},
    name: []const u8,
    params: []const Param,
    states: []const StateDecl,
    derives: []const DeriveDecl,
    timers: []const TimerDecl = &.{},
    body: []const TemplateNode,
    span: Span,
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
    kind: Kind,

    pub const Kind = union(enum) {
        string: []const u8,
        number: []const u8,
        boolean: bool,
        none,
        ident: []const u8,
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
        assign: struct {
            target: []const u8,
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
    value: AttrValue,
    span: Span,
};

pub const EventBinding = struct {
    event: []const u8,
    handler: *const Expr,
    span: Span,
};

pub const ElementNode = struct {
    tag: []const u8,
    is_component: bool,
    attrs: []const Attribute,
    events: []const EventBinding,
    children: []const TemplateNode,
    span: Span,
};

pub const TemplateNode = union(enum) {
    element: ElementNode,
    text: struct {
        value: []const u8,
        span: Span,
    },
    expr: struct {
        expr: *const Expr,
        span: Span,
    },
    for_loop: struct {
        item: []const u8,
        iterable: *const Expr,
        key: *const Expr,
        body: []const TemplateNode,
        span: Span,
    },
    when_branch: struct {
        condition: *const Expr,
        then_body: []const TemplateNode,
        else_body: []const TemplateNode,
        span: Span,
    },
    when_let: struct {
        binding: []const u8,
        value: *const Expr,
        then_body: []const TemplateNode,
        else_body: []const TemplateNode,
        span: Span,
    },
};
