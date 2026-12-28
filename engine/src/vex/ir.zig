const std = @import("std");
const types_mod = @import("types.zig");

pub const TypeId = types_mod.TypeId;

pub const CompiledIr = struct {
    arena: std.heap.ArenaAllocator,
    module: Module,

    pub fn deinit(self: *CompiledIr) void {
        self.arena.deinit();
    }
};

pub const Module = struct {
    filename: []const u8,
    structs: []const types_mod.StructDef,
    enums: []const types_mod.EnumDef,
    consts: []const ConstInit,
    functions: []const Function,
    exports: []const ExportEntry,
};

pub const ConstInit = struct {
    name: []const u8,
    line: u32,
    value: *const Expr,
};

pub const ExportEntry = struct {
    name: []const u8,
    kind: enum { func, constant },
    func_id: u32,
};

pub const LocalInfo = struct {
    id: u32,
    name: []const u8,
    is_const: bool,
    is_captured: bool,
};

pub const UpvalueInfo = struct {
    is_local: bool,
    index: u32,
    is_immutable: bool,
    name: []const u8,
};

pub const Function = struct {
    id: u32,
    name: []const u8,
    line: u32,
    end_line: u32,
    param_count: u8,
    locals: []const LocalInfo,
    upvalues: []const UpvalueInfo,
    uses_module: bool,
    is_top_level: bool,
    ret_is_fallible: bool,
    ret_has_value: bool,
    body: []const Stmt,
};

pub const BuiltinKind = enum {
    format,
    div,
    len,
    byte_len,
    lower,
    upper,
    contains,
    make_error,
    list_pop,
    list_slice,
    tostring,
};

pub const UnaryOp = enum {
    neg,
    not,
};

pub const BinaryOp = enum {
    or_op,
    and_op,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    add,
    sub,
    mul,
    div,
    mod,
};

pub const FieldVal = struct {
    name: []const u8,
    value: *const Expr,
};

pub const MatchArm = struct {
    cond: ?*const Expr, // null => default / wildcard arm
    binds: []const Stmt,
    body: *const Expr,
};

pub const Stmt = struct {
    line: u32,
    kind: Kind,

    pub const Kind = union(enum) {
        let_local: struct {
            local_id: u32,
            value: *const Expr,
        },
        let_pair: struct {
            val_local: ?u32,
            err_local: ?u32,
            call: *const Expr,
        },
        set_local: struct {
            local_id: u32,
            value: *const Expr,
        },
        set_upval: struct {
            upval_idx: u32,
            value: *const Expr,
        },
        set_field: struct {
            object: *const Expr,
            field: []const u8,
            value: *const Expr,
        },
        set_list_idx: struct {
            list: *const Expr,
            index: *const Expr,
            value: *const Expr,
        },
        set_map_idx: struct {
            map: *const Expr,
            key: *const Expr,
            value: *const Expr,
            key_is_number: bool,
        },
        list_push: struct {
            list: *const Expr,
            value: *const Expr,
        },
        expr_stmt: *const Expr,
        return_void,
        return_one: *const Expr,
        return_pair: struct {
            first: *const Expr,
            second: *const Expr,
        },
        if_stmt: struct {
            cond: *const Expr,
            then_stmts: []const Stmt,
            else_stmts: []const Stmt,
        },
        while_stmt: struct {
            cond: *const Expr,
            body: []const Stmt,
        },
        for_range: struct {
            idx_local: u32,
            start: *const Expr,
            end_val: *const Expr,
            inclusive: bool,
            captures_loop_var: bool,
            body: []const Stmt,
        },
        for_list: struct {
            idx_local: ?u32,
            item_local: u32,
            list: *const Expr,
            captures_loop_var: bool,
            body: []const Stmt,
        },
        for_map: struct {
            key_local: u32,
            val_local: u32,
            map: *const Expr,
            captures_loop_var: bool,
            body: []const Stmt,
        },
        break_stmt: struct {
            close_from_local: ?u32,
        },
        continue_stmt: struct {
            close_from_local: ?u32,
        },
        block: struct {
            stmts: []const Stmt,
            close_from_local: ?u32,
        },
    };
};

pub const Expr = struct {
    line: u32,
    ty: TypeId,
    kind: Kind,

    pub const Kind = union(enum) {
        number: f64,
        string: []const u8,
        bool_lit: bool,
        none_lit,
        local: u32,
        upval: u32,
        module_get: []const u8,
        unary: struct {
            op: UnaryOp,
            operand: *const Expr,
        },
        binary: struct {
            op: BinaryOp,
            lhs: *const Expr,
            rhs: *const Expr,
        },
        struct_eq: struct {
            lhs: *const Expr,
            rhs: *const Expr,
            struct_idx: u32,
            negate: bool,
        },
        enum_eq: struct {
            lhs: *const Expr,
            rhs: *const Expr,
            enum_idx: u32,
            negate: bool,
        },
        coalesce: struct {
            lhs: *const Expr,
            rhs: *const Expr,
        },
        try_expr: struct {
            call: *const Expr,
            defers: []const Stmt,
            ret_has_value: bool,
        },
        call: struct {
            callee: *const Expr,
            args: []const *const Expr,
            ret_count: u8,
        },
        builtin_call: struct {
            builtin: BuiltinKind,
            args: []const *const Expr,
        },
        field_get: struct {
            object: *const Expr,
            field: []const u8,
        },
        list_get_checked: struct {
            list: *const Expr,
            index: *const Expr,
        },
        list_get_opt: struct {
            list: *const Expr,
            index: *const Expr,
        },
        list_len: *const Expr,
        map_get: struct {
            map: *const Expr,
            key: *const Expr,
        },
        list_lit: []const *const Expr,
        map_lit: struct {
            keys: []const *const Expr,
            vals: []const *const Expr,
            key_is_number: bool,
        },
        struct_lit: []const FieldVal,
        tagged_variant: struct {
            tag: i32,
            fields: []const FieldVal,
        },
        tagged_is: struct {
            value: *const Expr,
            tag: i32,
        },
        closure: u32, // func_id
        block_expr: struct {
            stmts: []const Stmt,
            result: *const Expr,
        },
        if_expr: struct {
            cond: *const Expr,
            then_stmts: []const Stmt,
            then_val: *const Expr,
            else_stmts: []const Stmt,
            else_val: *const Expr,
        },
        match_expr: struct {
            scrutinee_local: u32,
            scrutinee: *const Expr,
            arms: []const MatchArm,
        },
    };
};
