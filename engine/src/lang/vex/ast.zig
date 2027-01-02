const std = @import("std");
const span_mod = @import("span.zig");

pub const Span = span_mod.Span;

pub const ParsedAst = struct {
    arena: std.heap.ArenaAllocator,
    program: Program,
    tokens: []const @import("token.zig").Token,

    pub fn deinit(self: *ParsedAst) void {
        self.arena.deinit();
    }
};

pub const Program = struct {
    uses: []const UseDecl,
    decls: []const Decl,
};

pub const ImportItem = struct {
    span: Span,
    name: []const u8,
    alias: ?[]const u8,
};

pub const UseDecl = struct {
    span: Span,
    path: []const u8,
    items: []const ImportItem, // empty => import all exported symbols
    alias: ?[]const u8,
};

pub const Decl = struct {
    span: Span,
    is_exported: bool,
    kind: Kind,

    pub const Kind = union(enum) {
        const_decl: ConstDecl,
        struct_decl: StructDecl,
        enum_decl: EnumDecl,
        fn_decl: FnDecl,
        extern_decl: ExternDecl,
        store_decl: StoreDecl,
        view_decl: ViewDecl,
        test_decl: TestDecl,
        invalid,
    };
};

pub const TestDecl = struct {
    name: []const u8,
    is_async: bool = false,
    body: Block,
};

pub const HostKind = enum {
    view,
    statusline,
    popup,
    panel,
};

pub const HostConfig = struct {
    span: Span,
    name: []const u8,
    value: *Expr,
};

pub const TimerKind = enum {
    every,
    after,
};

pub const TimerDecl = struct {
    span: Span,
    name: []const u8,
    kind: TimerKind,
    delay: *Expr,
    when_cond: ?*Expr,
    body: Block,
};

pub const ViewMember = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        state_decl: struct {
            name: []const u8,
            type_expr: TypeExpr,
            init: *Expr,
        },
        derive_decl: struct {
            name: []const u8,
            type_ann: ?TypeExpr,
            value: *Expr,
        },
        timer_decl: TimerDecl,
        fn_decl: FnDecl,
        const_decl: ConstDecl,
    };
};

pub const ViewDecl = struct {
    name: []const u8,
    host_kind: HostKind,
    params: []const Param,
    host_configs: []const HostConfig,
    members: []const ViewMember,
    root: *Expr,
};

pub const ExternKind = enum {
    lua,
    c_ffi,
};

pub const ExternSubscribe = struct {
    func_name: []const u8,
    args: []const *Expr,
};

pub const ExternMember = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        opaque_type: []const u8,
        fn_decl: struct {
            receiver: ?[]const u8 = null,
            name: []const u8,
            is_async: bool = false,
            symbol: ?[]const u8,
            params: []const Param,
            ret: ReturnSig,
        },
        event_decl: struct {
            name: []const u8,
            params: []const Param,
            subscribe: ExternSubscribe,
        },
    };
};

pub const ExternDecl = struct {
    checked: bool,
    kind: ExternKind,
    target: []const u8,
    members: []const ExternMember,
};

pub const OnTrigger = union(enum) {
    mount,
    unmount,
    event_path: struct {
        qualifier: ?[]const u8,
        name: []const u8,
    },
};

pub const AsyncDerive = struct {
    param: Param,
    body: Block,
    debounce: u32 = 0,
    capacity: u32 = 1,
    keep_previous: bool = false,
};

pub const StoreMember = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        state_decl: struct {
            name: []const u8,
            type_expr: TypeExpr,
            init: *Expr,
        },
        derive_decl: struct {
            name: []const u8,
            type_ann: ?TypeExpr,
            value: *Expr,
            async_spec: ?AsyncDerive = null,
        },
        on_decl: struct {
            triggers: []const OnTrigger,
            body: Block,
        },
        invariant_decl: struct {
            label: []const u8,
            cond: *Expr,
        },
        fn_decl: FnDecl,
    };
};

pub const StoreDecl = struct {
    key: ?Param = null,
    name: []const u8,
    members: []const StoreMember,
};

pub const ConstDecl = struct {
    name: []const u8,
    type_ann: ?TypeExpr,
    value: *Expr,
};

pub const StructField = struct {
    span: Span,
    name: []const u8,
    type_expr: TypeExpr,
    default: ?*Expr,
};

pub const StructDecl = struct {
    name: []const u8,
    fields: []const StructField,
};

pub const EnumBacking = enum {
    none,
    text,
    number,
};

pub const EnumVariant = struct {
    span: Span,
    name: []const u8,
    params: []const Param,
    explicit_value: ?*Expr,
};

pub const EnumDecl = struct {
    name: []const u8,
    backing: EnumBacking,
    variants: []const EnumVariant,
};

pub const Param = struct {
    span: Span,
    name: []const u8,
    type_expr: TypeExpr,
    default: ?*Expr,
};

pub const ReturnSig = union(enum) {
    void_ret,
    single: TypeExpr,
    fallible: ?TypeExpr, // `-> T, Error?` (non-null) or `-> Error?` (null)
};

pub const ActionMode = enum { drop, queue, latest };

pub const FnDecl = struct {
    action_mode: ActionMode = .drop,
    receiver: ?[]const u8 = null,
    is_async: bool = false,
    name: []const u8,
    params: []const Param,
    ret: ReturnSig,
    body: Block,
};

pub const TypeExpr = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        named: []const u8,
        optional: *const TypeExpr,
        list: *const TypeExpr,
        map: struct {
            key: *const TypeExpr,
            val: *const TypeExpr,
        },
        fn_type: struct {
            params: []const TypeExpr,
            ret: *const ReturnSig,
        },
    };
};

pub const Block = struct {
    span: Span,
    stmts: []const Stmt,
    tail: ?*Expr,
};

pub const Pattern = struct {
    span: Span,
    name: ?[]const u8, // null for `_`
    type_ann: ?TypeExpr,
};

pub const AssignOp = enum {
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
};

pub const IfCond = union(enum) {
    expr: *Expr,
    let_bind: struct {
        name: []const u8,
        value: *Expr,
    },
};

pub const Stmt = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        binding: struct {
            is_const: bool,
            first: Pattern,
            second: ?Pattern,
            value: *Expr,
        },
        assign: struct {
            target: *Expr,
            op: AssignOp,
            value: *Expr,
        },
        defer_stmt: *Stmt,
        defer_cancel: Block,
        return_stmt: struct {
            first: ?*Expr,
            second: ?*Expr,
        },
        break_stmt,
        continue_stmt,
        if_stmt: struct {
            cond: IfCond,
            then_block: Block,
            else_branch: ?ElseBranch,
        },
        while_stmt: struct {
            cond: *Expr,
            body: Block,
        },
        for_stmt: struct {
            var_a: []const u8,
            var_b: ?[]const u8,
            iter: *Expr,
            body: Block,
        },
        block_stmt: Block,
        expr_stmt: *Expr,
        invalid,
    };
};

pub const ElseBranch = union(enum) {
    block: Block,
    else_if: *Stmt,
};

pub const UnaryOp = enum {
    neg,
    not,
    try_op,
    await_op,
};

pub const BinaryOp = enum {
    or_op,
    and_op,
    coalesce,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    range_excl,
    range_incl,
    add,
    sub,
    mul,
    div,
    mod,
};

pub const Arg = struct {
    span: Span,
    label: ?[]const u8,
    value: *Expr,
};

pub const MapEntry = struct {
    key: *Expr,
    value: *Expr,
};

pub const StructFieldInit = struct {
    span: Span,
    name: []const u8,
    value: *Expr,
};

pub const MatchPat = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        wildcard,
        number: f64,
        string: []const u8,
        bool_lit: bool,
        none_lit,
        some_bind: []const u8,
        enum_variant: struct {
            type_name: ?[]const u8,
            variant: []const u8,
            bindings: []const []const u8,
        },
    };
};

pub const MatchArm = struct {
    span: Span,
    pattern: MatchPat,
    alternatives: []const MatchPat = &.{},
    guard: ?*Expr = null,
    body: *Expr,
};

pub const SvgAttrVal = union(enum) {
    string: []const u8,
    expr: *Expr,
    handler: Block,
    bool_true,
};

pub const SvgAttr = struct {
    span: Span,
    name: []const u8,
    value: SvgAttrVal,
};

pub const SvgMatchArm = struct {
    span: Span,
    pattern: MatchPat,
    children: []const SvgChild,
};

pub const SvgChild = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        node: *Expr,
        text: []const u8,
        expr: *Expr,
        svg_if: struct {
            cond: IfCond,
            then_children: []const SvgChild,
            else_children: []const SvgChild,
        },
        svg_for: struct {
            var_a: []const u8,
            var_b: ?[]const u8,
            iter: *Expr,
            key_expr: ?*Expr,
            children: []const SvgChild,
        },
        svg_match: struct {
            scrutinee: *Expr,
            arms: []const SvgMatchArm,
        },
    };
};

pub const SvgElement = struct {
    tag: []const u8,
    attrs: []const SvgAttr,
    children: []const SvgChild,
};

pub const Expr = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        number: f64,
        string: []const u8,
        bool_lit: bool,
        none_lit,
        ident: []const u8,
        enum_shorthand: struct {
            variant: []const u8,
            args: []const Arg,
        },
        unary: struct {
            op: UnaryOp,
            operand: *Expr,
        },
        try_catch: struct {
            try_expr: *Expr,
            err_name: ?[]const u8,
            catch_block: Block,
        },
        binary: struct {
            op: BinaryOp,
            lhs: *Expr,
            rhs: *Expr,
        },
        call: struct {
            callee: *Expr,
            args: []const Arg,
        },
        field: struct {
            object: *Expr,
            name: []const u8,
        },
        index: struct {
            object: *Expr,
            idx: *Expr,
        },
        block: Block,
        if_expr: struct {
            cond: IfCond,
            then_block: Block,
            else_expr: *Expr,
        },
        match_expr: struct {
            scrutinee: *Expr,
            arms: []const MatchArm,
        },
        closure: struct {
            params: []const Param,
            ret: ReturnSig,
            body: Block,
        },
        list_lit: []const *Expr,
        map_lit: []const MapEntry,
        struct_lit: struct {
            type_name: []const u8,
            fields: []const StructFieldInit,
        },
        svg_elem: SvgElement,
        invalid,
    };
};
